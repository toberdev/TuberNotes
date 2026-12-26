//! The space: one SQLite database per library, holding every patch and the
//! merge of them (Docs/Format.md, *The space on disk*).

use super::codec::*;
use super::pack::{self, WriterKey};
use super::patch::*;
use rusqlite::types::ValueRef;
use rusqlite::{Connection, OptionalExtension, Row, TransactionBehavior, params};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::Path;

pub const SCHEMA_VERSION: i64 = 10;
/// The kind the space root reads as in its own tree.
pub const ROOT_KIND: &str = "space";

/// The deepest a tree is read: a cycle a concurrent move made is cut here,
/// and nothing the app makes is near it.
pub const MAX_DEPTH: u32 = 64;

const SCHEMA: &str = "
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS writers(writer BLOB PRIMARY KEY, public BLOB NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS patches(
    scope BLOB NOT NULL, writer BLOB NOT NULL, number INTEGER NOT NULL,
    clock INTEGER NOT NULL, time INTEGER NOT NULL, body BLOB NOT NULL,
    PRIMARY KEY(scope, writer, number)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS packs(
    scope BLOB NOT NULL, writer BLOB NOT NULL, first INTEGER NOT NULL,
    count INTEGER NOT NULL, signature BLOB NOT NULL,
    PRIMARY KEY(scope, writer, first)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS fields(
    object BLOB NOT NULL, field TEXT NOT NULL,
    clock INTEGER NOT NULL, writer BLOB NOT NULL, idx INTEGER NOT NULL,
    scope BLOB NOT NULL, number INTEGER NOT NULL,
    present INTEGER NOT NULL, start INTEGER NOT NULL, length INTEGER NOT NULL,
    PRIMARY KEY(object, field)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS objects(
    object BLOB PRIMARY KEY, scope BLOB NOT NULL,
    kind TEXT, parent BLOB, position BLOB NOT NULL DEFAULT x'', alive INTEGER NOT NULL DEFAULT 1,
    birth_clock INTEGER NOT NULL, birth_writer BLOB NOT NULL, birth_index INTEGER NOT NULL) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS objects_by_parent ON objects(parent, position, birth_clock, birth_writer, birth_index, object);
CREATE TABLE IF NOT EXISTS blobs(id BLOB PRIMARY KEY, bytes BLOB NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS local(key TEXT PRIMARY KEY, value BLOB NOT NULL) WITHOUT ROWID;
";

/// An object as the merge leaves it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Node {
    pub id: Id,
    pub scope: Id,
    pub kind: String,
    pub parent: Option<Id>,
    pub position: Vec<u8>,
    pub alive: bool,
    pub birth: Stamp,
}

impl Node {
    fn order(&self) -> (&[u8], Stamp, Id) {
        (&self.position, self.birth, self.id)
    }
}

/// A node of a tree read, with its own fields: every present field but the
/// core's, by name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TreeNode {
    pub node: Node,
    pub depth: u32,
    pub fields: Vec<(String, Vec<u8>)>,
}

impl TreeNode {
    pub fn field(&self, name: &str) -> Option<&[u8]> {
        self.fields.iter().find(|(n, _)| n == name).map(|(_, v)| v.as_slice())
    }
}

/// A tree's two reads, `depth` levels deep: its nodes, and where each of
/// their fields lies. Both start from the walk: `CROSS JOIN` keeps SQLite
/// from reading every object and field the library holds, in key order, to
/// spare itself a sort, a read that grew with the library.
fn tree_queries(depth: u32) -> (String, String) {
    let depth = depth.min(MAX_DEPTH);
    let walk = format!(
        "WITH RECURSIVE t(object, depth) AS (
            SELECT ?1, 0
            UNION ALL
            SELECT o.object, t.depth + 1 FROM objects o JOIN t ON o.parent = t.object
            WHERE o.kind IS NOT NULL AND (?2 OR o.alive = 1) AND t.depth < {depth})"
    );
    (
        format!("{walk} SELECT DISTINCT {NODE_COLUMNS} FROM t CROSS JOIN objects o ON o.object = t.object WHERE o.kind IS NOT NULL"),
        format!(
            "{walk} SELECT DISTINCT f.object, f.field, f.scope, f.writer, f.number, f.start, f.length FROM t
             CROSS JOIN fields f ON f.object = t.object
             WHERE f.present = 1 AND f.field NOT IN ('kind', 'place', 'alive')
             ORDER BY f.object, f.field"
        ),
    )
}

/// The same two reads for what has a place among its siblings two levels below
/// a root. A stroke has none, being read by when it was made, so a page's
/// strokes are stepped over in the index and never read.
fn placed_queries() -> (String, String) {
    let placed = "FROM objects p CROSS JOIN objects o ON o.parent = p.object AND o.position > x''";
    let living = "p.parent = ?1 AND p.alive = 1 AND o.kind = ?2 AND o.alive = 1";
    (
        format!("SELECT {NODE_COLUMNS} {placed} WHERE {living}"),
        format!(
            "SELECT f.object, f.field, f.scope, f.writer, f.number, f.start, f.length {placed}
             CROSS JOIN fields f ON f.object = o.object
             WHERE {living} AND f.present = 1 AND f.field NOT IN ('kind', 'place', 'alive')
             ORDER BY f.object, f.field"
        ),
    )
}

/// A patch's key: its scope, its writer and its number.
type PatchKey = (Vec<u8>, Vec<u8>, i64);

/// Where a field's value lies: in which patch, and where in its body.
struct Span {
    object: Vec<u8>,
    field: String,
    patch: PatchKey,
    start: i64,
    length: i64,
}

fn span_of(row: &Row) -> rusqlite::Result<Span> {
    Ok(Span {
        object: bytes_at(row, 0)?,
        field: row.get(1)?,
        patch: (bytes_at(row, 2)?, bytes_at(row, 3)?, row.get(4)?),
        start: row.get(5)?,
        length: row.get(6)?,
    })
}

impl Span {
    /// The value, from its patch's body: a span the body does not hold is
    /// a space that is not as it was written.
    fn value_in<'a>(&self, body: &'a [u8]) -> Result<&'a [u8], LogFault> {
        let start = usize::try_from(self.start).map_err(|_| LogFault::Storage)?;
        let end = usize::try_from(self.length).map_err(|_| LogFault::Storage)?.checked_add(start).ok_or(LogFault::Storage)?;
        body.get(start..end).ok_or(LogFault::Storage)
    }
}

pub struct Space {
    db: Connection,
    key: WriterKey,
    root: Id,
}

fn id_of(bytes: Vec<u8>) -> Result<Id, LogFault> {
    bytes.try_into().map_err(|_| LogFault::Storage)
}

/// A value read back from SQLite: a blob, or the empty text or null that
/// `substr` of no bytes may give.
fn bytes_at(row: &Row, index: usize) -> rusqlite::Result<Vec<u8>> {
    Ok(match row.get_ref(index)? {
        ValueRef::Blob(bytes) | ValueRef::Text(bytes) => bytes.to_vec(),
        ValueRef::Null => Vec::new(),
        _ => return Err(rusqlite::Error::InvalidColumnType(index, "value".into(), rusqlite::types::Type::Integer)),
    })
}

fn meta_int(db: &Connection, key: &str) -> Result<Option<i64>, LogFault> {
    Ok(db.query_row("SELECT value FROM meta WHERE key = ?1", [key], |row| row.get(0)).optional()?)
}

fn meta_bytes(db: &Connection, key: &str) -> Result<Option<Vec<u8>>, LogFault> {
    Ok(db.query_row("SELECT value FROM meta WHERE key = ?1", [key], |row| bytes_at(row, 0)).optional()?)
}

impl Space {
    /// The space at `path`, made if there is none; `None` is a space held in
    /// memory, for tests.
    pub fn open(path: Option<&Path>) -> Result<Space, LogFault> {
        let mut db = match path {
            Some(path) => Connection::open(path)?,
            None => Connection::open_in_memory()?,
        };
        if path.is_some() {
            let mode: String = db.query_row("PRAGMA journal_mode = WAL", [], |row| row.get(0))?;
            if !mode.eq_ignore_ascii_case("wal") {
                return Err(LogFault::Storage);
            }
        }
        db.execute_batch("PRAGMA synchronous = FULL;")?;
        // Two connections to one file, a test's or a second process's, wait
        // for each other's writes instead of failing.
        db.busy_timeout(std::time::Duration::from_secs(5))?;
        // Every transaction here writes, after a read. One that began as a
        // reader is refused at its first write, without the wait, when
        // another connection has written since.
        db.set_transaction_behavior(TransactionBehavior::Immediate);
        db.set_prepared_statement_cache_capacity(64);
        db.execute_batch(SCHEMA)?;
        let tx = db.transaction()?;
        match meta_int(&tx, "schema")? {
            None => {
                let held: i64 = tx.query_row("SELECT count(*) FROM patches", [], |row| row.get(0))?;
                if held != 0 {
                    return Err(LogFault::Storage);
                }
                let key = WriterKey::generate();
                tx.execute("INSERT INTO meta VALUES ('schema', ?1)", [SCHEMA_VERSION])?;
                tx.execute("INSERT INTO meta VALUES ('root', ?1)", [mint().to_vec()])?;
                tx.execute("INSERT INTO meta VALUES ('secret', ?1)", [key.secret().to_vec()])?;
                tx.execute("INSERT INTO meta VALUES ('clock', 0)", [])?;
                tx.execute("INSERT INTO writers VALUES (?1, ?2)", params![key.id().to_vec(), key.public().to_vec()])?;
            }
            Some(SCHEMA_VERSION) => {}
            // 3 added a whiteboard's kinds, 4 the saved template's, the
            // settings' and a drawn paper's new keys, 5 the recording's kind,
            // 6 the fill's among the strokes, 7 the tape's, the sticky note's,
            // the shape's, the arrow's and the page's among the layers, a drawn
            // paper's date, the element's, a flashcard's, the side tab's and the
            // tag's kinds, a page's fields for its tasks and a notebook's lock,
            // 8 the table's among the layers, with its rows, columns and
            // cells, a page's plies, and the aside's, what is written beside a
            // page for whoever presents it, 9 where a board's marks are, and 10
            // the dashed and the dotted line among a stroke's brushes. A space
            // at an earlier number holds none, so the step is the number and
            // nothing the space holds.
            Some(2..=9) => {
                tx.execute("UPDATE meta SET value = ?1 WHERE key = 'schema'", [SCHEMA_VERSION])?;
            }
            Some(_) => return Err(LogFault::Version),
        }
        tx.commit()?;
        let secret: [u8; 32] = meta_bytes(&db, "secret")?.ok_or(LogFault::Storage)?.try_into().map_err(|_| LogFault::Storage)?;
        let root = id_of(meta_bytes(&db, "root")?.ok_or(LogFault::Storage)?)?;
        Ok(Space { db, key: WriterKey::from_secret(secret), root })
    }

    /// The space root: the parent of the library's top folders and entries,
    /// and the scope of the library's own patches.
    pub fn root(&self) -> Id {
        self.root
    }

    /// This device's writer.
    pub fn writer(&self) -> Id {
        self.key.id()
    }

    /// One save: `sets` as the next patch of this writer in `scope`, and
    /// what they win, in one transaction. Nothing to set is no patch, and
    /// answers `None`.
    pub fn commit(&mut self, scope: Id, sets: Vec<Set>, time_ms: u64) -> Result<Option<u64>, LogFault> {
        if sets.is_empty() {
            return Ok(None);
        }
        let writer = self.key.id();
        let tx = self.db.transaction()?;
        let number = commit(&tx, writer, scope, sets, time_ms)?;
        tx.commit()?;
        Ok(Some(number))
    }

    /// Another writer's patch, as its bytes. Answers whether it was new: one
    /// already held is skipped, and one held with other bytes refused.
    pub fn ingest_patch(&mut self, body: &[u8]) -> Result<bool, LogFault> {
        let tx = self.db.transaction()?;
        let new = ingest(&tx, body)?;
        tx.commit()?;
        Ok(new)
    }

    /// A pack, every patch in it or none. Answers how many were new.
    pub fn ingest_pack(&mut self, bytes: &[u8]) -> Result<usize, LogFault> {
        self.ingest_packs(&[bytes])
    }

    /// Several packs, every patch in them or none, so a document that comes
    /// in as many packs is never half here.
    pub fn ingest_packs(&mut self, packs: &[&[u8]]) -> Result<usize, LogFault> {
        let tx = self.db.transaction()?;
        let mut new = 0;
        for bytes in packs {
            let opened = pack::open(bytes)?;
            tx.execute(
                "INSERT OR IGNORE INTO writers VALUES (?1, ?2)",
                params![opened.writer.to_vec(), opened.public.to_vec()],
            )?;
            for patch in &opened.patches {
                if ingest(&tx, patch)? {
                    new += 1;
                }
            }
            keep_pack(&tx, &opened.scope, &opened.writer, opened.first, opened.patches.len() as u64, &opened.signature)?;
        }
        tx.commit()?;
        Ok(new)
    }

    /// The packs that carry every patch of `scope` this space can vouch
    /// for, by writer and then number: whose, its first patch and how many.
    pub fn packs(&self, scope: Id) -> Result<Vec<(Id, u64, u64)>, LogFault> {
        let mut statement = self.db.prepare_cached("SELECT writer, first, count FROM packs WHERE scope = ?1 ORDER BY writer, first")?;
        let rows = statement
            .query_map([scope.to_vec()], |row| Ok((bytes_at(row, 0)?, row.get::<_, i64>(1)?, row.get::<_, i64>(2)?)))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        rows.into_iter().map(|(writer, first, count)| Ok((id_of(writer)?, first as u64, count as u64))).collect()
    }

    /// Seals what this writer has written in `scope` and never sealed, in
    /// packs of about `limit` bytes. A sealed patch is settled: it may have
    /// left the device, so it is never written under another number or name.
    pub fn seal_pending(&mut self, scope: Id, limit: usize) -> Result<(), LogFault> {
        let writer = self.key.id();
        let mut first = sealed(&self.db, &scope, &writer)? + 1;
        let sizes = self.sizes(&scope, &writer, first)?;
        let tx = self.db.transaction()?;
        for count in runs(&sizes, limit) {
            seal_run(&tx, &self.key, scope, first, count)?;
            first += count;
        }
        tx.commit()?;
        Ok(())
    }

    /// Many small packs of this writer's as few: every run of at least
    /// `least` packs in a row, each under `limit` bytes, sealed again in
    /// packs of about `limit`. Nothing in them changes. Answers whether any
    /// were.
    pub fn repack(&mut self, scope: Id, least: usize, limit: usize) -> Result<bool, LogFault> {
        let writer = self.key.id();
        let held: Vec<(u64, u64)> = self.packs(scope)?.into_iter().filter(|p| p.0 == writer).map(|p| (p.1, p.2)).collect();
        let sizes = self.sizes(&scope, &writer, 1)?;
        let size = |&(first, count): &(u64, u64)| sizes[first as usize - 1..(first + count) as usize - 1].iter().sum::<usize>();
        let small: Vec<(u64, u64)> = held.iter().rev().take_while(|pack| size(pack) < limit).copied().collect();
        if small.len() < least.max(2) {
            return Ok(false);
        }
        let start = small[small.len() - 1].0;
        let end = small[0].0 + small[0].1;
        let tx = self.db.transaction()?;
        let mut first = start;
        for count in runs(&sizes[start as usize - 1..end as usize - 1], limit) {
            seal_run(&tx, &self.key, scope, first, count)?;
            first += count;
        }
        tx.commit()?;
        Ok(true)
    }

    /// The live objects of the library's own scope that nothing in its tree
    /// leads to, by identity: what two moves made at once cut loose, each
    /// folder put inside the other. Reads every object, so it is asked only
    /// after another device's patches came in.
    pub fn strays(&self) -> Result<Vec<Id>, LogFault> {
        let mut statement = self.db.prepare_cached(
            "WITH RECURSIVE reached(id) AS (
                 SELECT ?1 UNION SELECT o.object FROM objects o JOIN reached ON o.parent = reached.id)
             SELECT object FROM objects
             WHERE scope = ?1 AND alive = 1 AND parent IS NOT NULL AND object NOT IN reached
             ORDER BY object",
        )?;
        let rows = statement.query_map([self.root.to_vec()], |row| bytes_at(row, 0))?.collect::<rusqlite::Result<Vec<_>>>()?;
        rows.into_iter().map(id_of).collect()
    }

    fn sizes(&self, scope: &Id, writer: &Id, first: u64) -> Result<Vec<usize>, LogFault> {
        let mut statement = self
            .db
            .prepare_cached("SELECT length(body) FROM patches WHERE scope = ?1 AND writer = ?2 AND number >= ?3 ORDER BY number")?;
        let sizes = statement
            .query_map(params![scope.to_vec(), writer.to_vec(), first as i64], |row| row.get::<_, i64>(0))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(sizes.into_iter().map(|size| size as usize).collect())
    }

    /// Gives this device a writer of its own, and answers it. Two devices
    /// that opened copies of one library file, as an iPad restored from
    /// another's backup does, are one writer that will say two things under
    /// one number. What the old writer sealed is the same in both copies and
    /// stays its own; what it never sealed becomes the new writer's, with
    /// its clock and time, so nothing it won changes hands. Both copies may
    /// do that to the same edits, and the merge puts them on each other.
    pub fn renew_writer(&mut self) -> Result<Id, LogFault> {
        let old = self.key.id();
        let key = WriterKey::generate();
        let new = key.id();
        let tx = self.db.transaction()?;
        tx.execute("INSERT INTO writers VALUES (?1, ?2)", params![new.to_vec(), key.public().to_vec()])?;
        let scopes: Vec<Vec<u8>> = {
            let mut statement = tx.prepare("SELECT DISTINCT scope FROM patches WHERE writer = ?1")?;
            statement.query_map([old.to_vec()], |row| bytes_at(row, 0))?.collect::<rusqlite::Result<_>>()?
        };
        let mut moved = false;
        for scope in scopes {
            let scope = id_of(scope)?;
            let settled = sealed(&tx, &scope, &old)?;
            let mut number = 0;
            loop {
                let body = tx
                    .query_row(
                        "SELECT body FROM patches WHERE scope = ?1 AND writer = ?2 AND number = ?3",
                        params![scope.to_vec(), old.to_vec(), (settled + number + 1) as i64],
                        |row| bytes_at(row, 0),
                    )
                    .optional()?;
                let Some(body) = body else { break };
                number += 1;
                let mut patch = Patch::decode(&body)?;
                patch.writer = new;
                patch.number = number;
                let body = patch.encode();
                insert(&tx, &decode_spans(&body)?, &body)?;
            }
            moved |= number > 0;
            tx.execute(
                "DELETE FROM patches WHERE scope = ?1 AND writer = ?2 AND number > ?3",
                params![scope.to_vec(), old.to_vec(), settled as i64],
            )?;
        }
        if moved {
            merge_again(&tx)?;
        }
        tx.execute("UPDATE meta SET value = ?1 WHERE key = 'secret'", [key.secret().to_vec()])?;
        tx.commit()?;
        self.key = key;
        Ok(new)
    }

    /// Makes this library part of the one whose root is `root`: what it
    /// holds, trash and all, is set down there as one patch, and its own
    /// root scope goes. The documents are scopes of their own and are not
    /// touched. Joining the library it is already part of changes nothing.
    pub fn join(&mut self, root: Id, time_ms: u64) -> Result<(), LogFault> {
        let old = self.root;
        if root == old {
            return Ok(());
        }
        let mut sets = Vec::new();
        for held in self.tree(old, false)?.into_iter().skip(1) {
            let parent = held.node.parent.map_or(root, |parent| if parent == old { root } else { parent });
            sets.push(Set::kind(held.node.id, &held.node.kind));
            sets.push(Set::place(held.node.id, parent, &held.node.position));
            sets.extend(held.fields.into_iter().map(|(name, value)| Set::new(held.node.id, &name, Some(value))));
        }
        let writer = self.key.id();
        let tx = self.db.transaction()?;
        drop_from(&tx, &[old])?;
        tx.execute("UPDATE meta SET value = ?1 WHERE key = 'root'", [root.to_vec()])?;
        if !sets.is_empty() {
            commit(&tx, writer, root, sets, time_ms)?;
        }
        tx.commit()?;
        self.root = root;
        Ok(())
    }

    fn bodies(&self, scope: &Id, writer: &Id, first: u64, count: u64) -> Result<Vec<Vec<u8>>, LogFault> {
        let mut statement = self.db.prepare_cached(
            "SELECT body FROM patches WHERE scope = ?1 AND writer = ?2 AND number >= ?3 AND number < ?4 ORDER BY number",
        )?;
        let bodies = statement
            .query_map(params![scope.to_vec(), writer.to_vec(), first as i64, (first + count) as i64], |row| bytes_at(row, 0))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        if bodies.len() as u64 != count {
            return Err(LogFault::Missing);
        }
        Ok(bodies)
    }

    /// This writer's patches `first ..< first + count` in `scope`, as a
    /// pack.
    pub fn seal(&self, scope: Id, first: u64, count: u64) -> Result<Vec<u8>, LogFault> {
        let bodies = self.bodies(&scope, &self.key.id(), first, count)?;
        let refs: Vec<&[u8]> = bodies.iter().map(Vec::as_slice).collect();
        pack::seal(&self.key, scope, first, &refs)
    }

    /// A pack another writer sent, put back together byte for byte.
    pub fn relay(&self, scope: Id, writer: Id, first: u64) -> Result<Vec<u8>, LogFault> {
        let (count, signature): (i64, Vec<u8>) = self
            .db
            .query_row(
                "SELECT count, signature FROM packs WHERE scope = ?1 AND writer = ?2 AND first = ?3",
                params![scope.to_vec(), writer.to_vec(), first as i64],
                |row| Ok((row.get(0)?, bytes_at(row, 1)?)),
            )
            .optional()?
            .ok_or(LogFault::Missing)?;
        let public: Vec<u8> = self.db.query_row("SELECT public FROM writers WHERE writer = ?1", [writer.to_vec()], |row| bytes_at(row, 0))?;
        let bodies = self.bodies(&scope, &writer, first, count as u64)?;
        let refs: Vec<&[u8]> = bodies.iter().map(Vec::as_slice).collect();
        Ok(pack::assemble(
            scope,
            public.try_into().map_err(|_| LogFault::Storage)?,
            first,
            &refs,
            signature.try_into().map_err(|_| LogFault::Storage)?,
        ))
    }

    /// For each writer with patches in `scope`, its last number: what this
    /// space holds there.
    pub fn version(&self, scope: Id) -> Result<Vec<(Id, u64)>, LogFault> {
        let mut statement =
            self.db.prepare_cached("SELECT writer, max(number) FROM patches WHERE scope = ?1 GROUP BY writer ORDER BY writer")?;
        let rows = statement
            .query_map([scope.to_vec()], |row| Ok((bytes_at(row, 0)?, row.get::<_, i64>(1)?)))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        rows.into_iter().map(|(writer, number)| Ok((id_of(writer)?, number as u64))).collect()
    }

    /// One field's value, or `None` if it is absent or was never set.
    pub fn field(&self, object: Id, name: &str) -> Result<Option<Vec<u8>>, LogFault> {
        let mut statement = self.db.prepare_cached(
            "SELECT substr(p.body, f.start + 1, f.length) FROM fields f
             JOIN patches p ON p.scope = f.scope AND p.writer = f.writer AND p.number = f.number
             WHERE f.object = ?1 AND f.field = ?2 AND f.present = 1",
        )?;
        Ok(statement.query_row(params![object.to_vec(), name], |row| bytes_at(row, 0)).optional()?)
    }

    /// The object, if it exists: an object with no kind does not.
    pub fn node(&self, object: Id) -> Result<Option<Node>, LogFault> {
        let mut statement = self.db.prepare_cached(&format!("SELECT {NODE_COLUMNS} FROM objects o WHERE o.object = ?1 AND o.kind IS NOT NULL"))?;
        let node = statement.query_row([object.to_vec()], node_of).optional()?;
        node.transpose()
    }

    /// `root` and everything under it, depth first, siblings by position
    /// then birth. Without `dead`, a dead object and all under it are left
    /// out. Two queries, whatever the tree's size.
    pub fn tree(&self, root: Id, dead: bool) -> Result<Vec<TreeNode>, LogFault> {
        self.tree_to(root, dead, MAX_DEPTH)
    }

    /// Every field `spans_sql` finds, by the object it is of.
    fn fields_read(&self, spans_sql: &str, params: impl rusqlite::Params) -> Result<HashMap<Id, Vec<(String, Vec<u8>)>>, LogFault> {
        let mut statement = self.db.prepare_cached(spans_sql)?;
        let spans = statement.query_map(params, span_of)?.collect::<rusqlite::Result<Vec<_>>>()?;
        self.values_of(spans)
    }

    fn values_of(&self, spans: Vec<Span>) -> Result<HashMap<Id, Vec<(String, Vec<u8>)>>, LogFault> {
        // Where each field's value lies, and then each patch's body read
        // once. A patch is found by its key, and `patches` holds its body
        // in the key's row: a lookup reads every body it passes whole, so
        // joining the patch to each field read a page's patch once per
        // stroke, ten seconds for a dense page.
        let mut by_patch: BTreeMap<&PatchKey, Vec<usize>> = BTreeMap::new();
        for (index, span) in spans.iter().enumerate() {
            by_patch.entry(&span.patch).or_default().push(index);
        }
        let mut values: Vec<Vec<u8>> = vec![Vec::new(); spans.len()];
        let mut body_of = self.db.prepare_cached("SELECT body FROM patches WHERE scope = ?1 AND writer = ?2 AND number = ?3")?;
        for ((scope, writer, number), indices) in by_patch {
            let body = body_of.query_row(params![scope, writer, number], |row| bytes_at(row, 0)).optional()?.ok_or(LogFault::Storage)?;
            for index in indices {
                values[index] = spans[index].value_in(&body)?.to_vec();
            }
        }
        let mut fields: HashMap<Id, Vec<(String, Vec<u8>)>> = HashMap::new();
        for (span, value) in spans.into_iter().zip(values) {
            fields.entry(id_of(span.object)?).or_default().push((span.field, value));
        }
        Ok(fields)
    }

    /// Every living object of `kind` that has a place among those under a
    /// living child of `root`, with its fields: all of a notebook's layers, at
    /// the cost of its layers and not of its ink.
    pub fn placed_below(&self, root: Id, kind: &str) -> Result<Vec<TreeNode>, LogFault> {
        let (nodes_sql, spans_sql) = placed_queries();
        let mut statement = self.db.prepare_cached(&nodes_sql)?;
        let mut nodes = statement
            .query_map(params![root.to_vec(), kind], node_of)?
            .collect::<rusqlite::Result<Vec<_>>>()?
            .into_iter()
            .collect::<Result<Vec<_>, _>>()?;
        nodes.sort_by(|a, b| (a.parent, a.order()).cmp(&(b.parent, b.order())));
        let mut fields = self.fields_read(&spans_sql, params![root.to_vec(), kind])?;
        Ok(nodes
            .into_iter()
            .map(|node| {
                let own = fields.remove(&node.id).unwrap_or_default();
                TreeNode { node, depth: 2, fields: own }
            })
            .collect())
    }

    /// Those of `objects` that are living, each with `field` alone where it has
    /// it: strokes asked about by name, for no more than is asked.
    pub fn living(&self, objects: &[Id], field: &str) -> Result<Vec<TreeNode>, LogFault> {
        let mut found = self.db.prepare_cached(&format!("SELECT {NODE_COLUMNS} FROM objects o WHERE o.object = ?1 AND o.kind IS NOT NULL AND o.alive = 1"))?;
        let mut value = self.db.prepare_cached(
            "SELECT f.object, f.field, f.scope, f.writer, f.number, f.start, f.length FROM fields f WHERE f.object = ?1 AND f.field = ?2 AND f.present = 1",
        )?;
        let (mut nodes, mut spans) = (Vec::new(), Vec::new());
        for object in objects {
            let Some(node) = found.query_row([object.to_vec()], node_of).optional()? else { continue };
            nodes.push(node?);
            spans.extend(value.query_row(params![object.to_vec(), field], span_of).optional()?);
        }
        let mut fields = self.values_of(spans)?;
        Ok(nodes
            .into_iter()
            .map(|node| {
                let own = fields.remove(&node.id).unwrap_or_default();
                TreeNode { node, depth: 0, fields: own }
            })
            .collect())
    }

    /// `tree`, `depth` levels below `root` at most: one level is its
    /// children.
    pub fn tree_to(&self, root: Id, dead: bool, depth: u32) -> Result<Vec<TreeNode>, LogFault> {
        let (nodes_sql, spans_sql) = tree_queries(depth);
        let mut statement = self.db.prepare_cached(&nodes_sql)?;
        let nodes = statement
            .query_map(params![root.to_vec(), dead], node_of)?
            .collect::<rusqlite::Result<Vec<_>>>()?
            .into_iter()
            .collect::<Result<Vec<_>, _>>()?;
        let mut fields = self.fields_read(&spans_sql, params![root.to_vec(), dead])?;

        // The space root is no object of its own: no patch makes it. Its
        // tree is the library's, so it stands as a node of kind "space".
        let top = match nodes.iter().find(|n| n.id == root).cloned() {
            Some(top) => top,
            None if root == self.root => Node {
                id: root,
                scope: root,
                kind: ROOT_KIND.to_owned(),
                parent: None,
                position: Vec::new(),
                alive: true,
                birth: Stamp { clock: 0, writer: [0; 16], index: 0 },
            },
            None => return Ok(Vec::new()),
        };
        if !dead && !top.alive {
            return Ok(Vec::new());
        }
        let mut children: HashMap<Id, Vec<Node>> = HashMap::new();
        for node in nodes {
            if let Some(parent) = node.parent
                && node.id != root {
                    children.entry(parent).or_default().push(node);
                }
        }
        for list in children.values_mut() {
            list.sort_by(|a, b| a.order().cmp(&b.order()));
        }
        let mut out = Vec::new();
        let mut seen = HashSet::new();
        let mut stack = vec![(top, 0u32)];
        while let Some((node, depth)) = stack.pop() {
            if !seen.insert(node.id) {
                continue;
            }
            if let Some(list) = children.get(&node.id) {
                for child in list.iter().rev() {
                    stack.push((child.clone(), depth + 1));
                }
            }
            let own = fields.remove(&node.id).unwrap_or_default();
            out.push(TreeNode { node, depth, fields: own });
        }
        Ok(out)
    }

    /// The children of `parent` with their positions, as `reorder` wants
    /// them.
    pub fn positions(&self, parent: Id) -> Result<Vec<(Id, Vec<u8>)>, LogFault> {
        let mut statement = self.db.prepare_cached(&format!(
            "SELECT {NODE_COLUMNS} FROM objects o WHERE o.parent = ?1 AND o.kind IS NOT NULL AND o.alive = 1"
        ))?;
        let mut nodes = statement
            .query_map([parent.to_vec()], node_of)?
            .collect::<rusqlite::Result<Vec<_>>>()?
            .into_iter()
            .collect::<Result<Vec<_>, _>>()?;
        nodes.sort_by(|a, b| a.order().cmp(&b.order()));
        Ok(nodes.into_iter().map(|n| (n.id, n.position)).collect())
    }

    /// When the last patch in `scope` was written, in milliseconds since
    /// 1970, or `None` if there is none.
    pub fn modified(&self, scope: Id) -> Result<Option<u64>, LogFault> {
        Ok(self.last_save(scope)?.map(|(time, _)| time))
    }

    /// The same, and a mark that is another one whenever `scope` is not as it
    /// was: the time alone stays when a patch comes in from a device that
    /// wrote it earlier. A patch that says the time of the one before it, as
    /// a card's review does, is no change and leaves the mark. Of two marks,
    /// the later time's is the greater.
    pub fn last_save(&self, scope: Id) -> Result<Option<(u64, u64)>, LogFault> {
        let (time, times): (Option<i64>, i64) = self
            .db
            .prepare_cached("SELECT max(time), count(DISTINCT time) FROM patches WHERE scope = ?1")?
            .query_row([scope.to_vec()], |row| Ok((row.get(0)?, row.get(1)?)))?;
        Ok(time.map(|time| (time as u64, (time as u64) << 20 | times as u64 & 0xF_FFFF)))
    }

    /// Every patch in each of `scopes` and all they won, gone from this space:
    /// notebooks deleted for good. Their objects are the scope's own, so
    /// nothing outside them is touched. Another device that still holds the
    /// scope keeps it (Docs/Format.md, *Remove permanently*).
    ///
    /// Several go in one transaction and one reading of the merge: it is kept
    /// by object, so finding what a scope won reads all of it.
    pub fn drop_scopes(&mut self, scopes: &[Id]) -> Result<(), LogFault> {
        let tx = self.db.transaction()?;
        drop_from(&tx, scopes)?;
        tx.commit()?;
        Ok(())
    }

    pub fn local(&self, key: &str) -> Result<Option<Vec<u8>>, LogFault> {
        Ok(self.db.query_row("SELECT value FROM local WHERE key = ?1", [key], |row| bytes_at(row, 0)).optional()?)
    }

    pub fn set_local(&mut self, key: &str, value: &[u8]) -> Result<(), LogFault> {
        self.db.execute("INSERT OR REPLACE INTO local VALUES (?1, ?2)", params![key, value])?;
        Ok(())
    }

    /// An asset's bytes, written once: a second write of an identity held
    /// changes nothing.
    pub fn put_blob(&mut self, id: Id, bytes: &[u8]) -> Result<(), LogFault> {
        self.db.execute("INSERT OR IGNORE INTO blobs VALUES (?1, ?2)", params![id.to_vec(), bytes])?;
        Ok(())
    }

    pub fn blob(&self, id: Id) -> Result<Option<Vec<u8>>, LogFault> {
        Ok(self.db.query_row("SELECT bytes FROM blobs WHERE id = ?1", [id.to_vec()], |row| bytes_at(row, 0)).optional()?)
    }

    /// Drops the merge and makes it again from the patches alone, applied
    /// newest first: what it gives must be what applying them in order gave.
    pub fn rebuild(&mut self) -> Result<(), LogFault> {
        let tx = self.db.transaction()?;
        merge_again(&tx)?;
        tx.commit()?;
        Ok(())
    }

    /// The merge's two tables, every row, for tests to compare.
    #[cfg(test)]
    pub fn merged(&self) -> Vec<String> {
        let mut out = Vec::new();
        for sql in [
            "SELECT hex(object) || field || clock || hex(writer) || idx || hex(scope) || number || present || start || length FROM fields ORDER BY object, field",
            "SELECT hex(object) || hex(scope) || coalesce(kind, '-') || coalesce(hex(parent), '-') || hex(position) || alive || birth_clock || hex(birth_writer) || birth_index FROM objects ORDER BY object",
        ] {
            let mut statement = self.db.prepare(sql).unwrap();
            out.extend(statement.query_map([], |row| row.get::<_, String>(0)).unwrap().map(Result::unwrap));
        }
        out
    }
}

const NODE_COLUMNS: &str = "o.object, o.scope, o.kind, o.parent, o.position, o.alive, o.birth_clock, o.birth_writer, o.birth_index";

fn node_of(row: &Row) -> rusqlite::Result<Result<Node, LogFault>> {
    let id = bytes_at(row, 0)?;
    let scope = bytes_at(row, 1)?;
    let kind: String = row.get(2)?;
    let parent: Option<Vec<u8>> = match row.get_ref(3)? {
        ValueRef::Null => None,
        _ => Some(bytes_at(row, 3)?),
    };
    let position = bytes_at(row, 4)?;
    let alive: i64 = row.get(5)?;
    let clock: i64 = row.get(6)?;
    let writer = bytes_at(row, 7)?;
    let index: i64 = row.get(8)?;
    Ok((|| {
        Ok(Node {
            id: id_of(id)?,
            scope: id_of(scope)?,
            kind,
            parent: parent.map(id_of).transpose()?,
            position,
            alive: alive != 0,
            birth: Stamp { clock: clock as u64, writer: id_of(writer)?, index: index as u32 },
        })
    })())
}

/// `sets` as `writer`'s next patch in `scope`, and what they win.
fn commit(db: &Connection, writer: Id, scope: Id, sets: Vec<Set>, time_ms: u64) -> Result<u64, LogFault> {
    let number: i64 = db.query_row(
        "SELECT coalesce(max(number), 0) + 1 FROM patches WHERE scope = ?1 AND writer = ?2",
        params![scope.to_vec(), writer.to_vec()],
        |row| row.get(0),
    )?;
    let clock = meta_int(db, "clock")?.ok_or(LogFault::Storage)? + 1;
    let patch = Patch { scope, writer, number: number as u64, clock: clock as u64, time_ms: time_ms.min(LIMIT), sets };
    let body = patch.encode();
    let spans = decode_spans(&body)?;
    insert(db, &spans, &body)?;
    apply(db, &spans, &body)?;
    db.execute("UPDATE meta SET value = ?1 WHERE key = 'clock'", [clock])?;
    Ok(number as u64)
}

fn drop_from(db: &Connection, scopes: &[Id]) -> Result<(), LogFault> {
    // As many as one statement takes, and far more than are ever asked for.
    for some in scopes.chunks(1000) {
        let marks = vec!["?"; some.len()].join(",");
        for table in ["fields", "objects", "packs", "patches"] {
            db.execute(&format!("DELETE FROM {table} WHERE scope IN ({marks})"), rusqlite::params_from_iter(some.iter().map(|scope| scope.to_vec())))?;
        }
    }
    Ok(())
}

/// The merge from the patches alone, newest first, one body in memory at a
/// time: a library's log may be larger than an iPad would hold.
fn merge_again(db: &Connection) -> Result<(), LogFault> {
    db.execute_batch("DELETE FROM fields; DELETE FROM objects;")?;
    let keys: Vec<PatchKey> = {
        let mut statement = db.prepare("SELECT scope, writer, number FROM patches ORDER BY clock DESC, writer DESC")?;
        statement.query_map([], |row| Ok((bytes_at(row, 0)?, bytes_at(row, 1)?, row.get(2)?)))?.collect::<rusqlite::Result<_>>()?
    };
    let mut body_of = db.prepare_cached("SELECT body FROM patches WHERE scope = ?1 AND writer = ?2 AND number = ?3")?;
    for (scope, writer, number) in keys {
        let body = body_of.query_row(params![scope, writer, number], |row| bytes_at(row, 0))?;
        apply(db, &decode_spans(&body)?, &body)?;
    }
    Ok(())
}

/// The last of `writer`'s patches in `scope` that a pack carries, or 0.
fn sealed(db: &Connection, scope: &Id, writer: &Id) -> Result<u64, LogFault> {
    let last: i64 = db.query_row(
        "SELECT coalesce(max(first + count - 1), 0) FROM packs WHERE scope = ?1 AND writer = ?2",
        params![scope.to_vec(), writer.to_vec()],
        |row| row.get(0),
    )?;
    Ok(last as u64)
}

/// How many patches go in each pack: as many as fit in `limit`, and one at
/// least.
fn runs(sizes: &[usize], limit: usize) -> Vec<u64> {
    let mut runs = Vec::new();
    let mut held = 0;
    for &size in sizes {
        match runs.last_mut() {
            Some(count) if held + size <= limit => {
                *count += 1;
                held += size;
            }
            _ => {
                runs.push(1);
                held = size;
            }
        }
    }
    runs
}

fn seal_run(db: &Connection, key: &WriterKey, scope: Id, first: u64, count: u64) -> Result<(), LogFault> {
    let mut statement = db.prepare_cached(
        "SELECT body FROM patches WHERE scope = ?1 AND writer = ?2 AND number >= ?3 AND number < ?4 ORDER BY number",
    )?;
    let bodies = statement
        .query_map(params![scope.to_vec(), key.id().to_vec(), first as i64, (first + count) as i64], |row| bytes_at(row, 0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    let refs: Vec<&[u8]> = bodies.iter().map(Vec::as_slice).collect();
    let pack = pack::seal(key, scope, first, &refs)?;
    let signature = pack[pack.len() - 64..].try_into().expect("a pack ends in its signature");
    keep_pack(db, &scope, &key.id(), first, count, &signature)
}

/// Keeps a pack's signature, so it can be put together again. One pack
/// takes the place of the ones inside it; one inside another held adds
/// nothing.
fn keep_pack(db: &Connection, scope: &Id, writer: &Id, first: u64, count: u64, signature: &[u8; 64]) -> Result<(), LogFault> {
    let end = (first + count) as i64;
    let covered: bool = db.query_row(
        "SELECT EXISTS(SELECT 1 FROM packs WHERE scope = ?1 AND writer = ?2 AND first <= ?3 AND first + count >= ?4)",
        params![scope.to_vec(), writer.to_vec(), first as i64, end],
        |row| row.get(0),
    )?;
    if covered {
        return Ok(());
    }
    db.execute(
        "DELETE FROM packs WHERE scope = ?1 AND writer = ?2 AND first >= ?3 AND first + count <= ?4",
        params![scope.to_vec(), writer.to_vec(), first as i64, end],
    )?;
    db.execute(
        "INSERT INTO packs VALUES (?1, ?2, ?3, ?4, ?5)",
        params![scope.to_vec(), writer.to_vec(), first as i64, count as i64, signature.to_vec()],
    )?;
    Ok(())
}

fn ingest(db: &Connection, body: &[u8]) -> Result<bool, LogFault> {
    let spans = decode_spans(body)?;
    let held: i64 = db.query_row(
        "SELECT coalesce(max(number), 0) FROM patches WHERE scope = ?1 AND writer = ?2",
        params![spans.scope.to_vec(), spans.writer.to_vec()],
        |row| row.get(0),
    )?;
    if spans.number <= held as u64 {
        let same: Vec<u8> = db.query_row(
            "SELECT body FROM patches WHERE scope = ?1 AND writer = ?2 AND number = ?3",
            params![spans.scope.to_vec(), spans.writer.to_vec(), spans.number as i64],
            |row| bytes_at(row, 0),
        )?;
        return if same == body { Ok(false) } else { Err(LogFault::Changed) };
    }
    if spans.number != held as u64 + 1 {
        return Err(LogFault::Numbering);
    }
    insert(db, &spans, body)?;
    apply(db, &spans, body)?;
    db.execute("UPDATE meta SET value = max(value, ?1) WHERE key = 'clock'", [spans.clock as i64])?;
    Ok(true)
}

fn insert(db: &Connection, spans: &Spans, body: &[u8]) -> Result<(), LogFault> {
    db.prepare_cached("INSERT INTO patches VALUES (?1, ?2, ?3, ?4, ?5, ?6)")?.execute(params![
        spans.scope.to_vec(),
        spans.writer.to_vec(),
        spans.number as i64,
        spans.clock as i64,
        spans.time_ms as i64,
        body
    ])?;
    Ok(())
}

/// What each set of a patch wins. The order patches are applied in does
/// not matter: a field takes the greatest stamp, and an object's birth is
/// the least.
fn apply(db: &Connection, spans: &Spans, body: &[u8]) -> Result<(), LogFault> {
    let mut birth = db.prepare_cached("SELECT birth_clock, birth_writer, birth_index FROM objects WHERE object = ?1")?;
    let mut born = db.prepare_cached(
        "INSERT INTO objects(object, scope, birth_clock, birth_writer, birth_index) VALUES (?1, ?2, ?3, ?4, ?5)",
    )?;
    let mut reborn =
        db.prepare_cached("UPDATE objects SET scope = ?2, birth_clock = ?3, birth_writer = ?4, birth_index = ?5 WHERE object = ?1")?;
    let mut held = db.prepare_cached(
        "SELECT f.clock, f.writer, f.idx, f.present, substr(p.body, f.start + 1, f.length) FROM fields f
         JOIN patches p ON p.scope = f.scope AND p.writer = f.writer AND p.number = f.number
         WHERE f.object = ?1 AND f.field = ?2",
    )?;
    let mut take = db.prepare_cached("INSERT OR REPLACE INTO fields VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)")?;
    let mut kind = db.prepare_cached("UPDATE objects SET kind = ?2 WHERE object = ?1")?;
    let mut place = db.prepare_cached("UPDATE objects SET parent = ?2, position = ?3 WHERE object = ?1")?;
    let mut alive = db.prepare_cached("UPDATE objects SET alive = ?2 WHERE object = ?1")?;

    for (index, set) in spans.sets.iter().enumerate() {
        let stamp = spans.stamp(index);
        let object = set.object.to_vec();
        let writer = stamp.writer.to_vec();
        let first = birth
            .query_row([&object], |row| Ok((row.get::<_, i64>(0)?, bytes_at(row, 1)?, row.get::<_, i64>(2)?)))
            .optional()?;
        match first {
            None => {
                born.execute(params![object, spans.scope.to_vec(), stamp.clock as i64, writer, stamp.index as i64])?;
            }
            Some((clock, by, at)) => {
                let earlier = Stamp { clock: clock as u64, writer: id_of(by)?, index: at as u32 };
                if stamp < earlier {
                    reborn.execute(params![object, spans.scope.to_vec(), stamp.clock as i64, writer, stamp.index as i64])?;
                }
            }
        }

        let value = set.value.as_ref().map(|range| &body[range.clone()]);
        let current = held
            .query_row(params![object, set.field], |row| {
                Ok((row.get::<_, i64>(0)?, bytes_at(row, 1)?, row.get::<_, i64>(2)?, row.get::<_, i64>(3)?, bytes_at(row, 4)?))
            })
            .optional()?;
        let wins_field = match current {
            None => true,
            Some((clock, by, at, present, old)) => {
                let old_stamp = Stamp { clock: clock as u64, writer: id_of(by)?, index: at as u32 };
                wins(stamp, value, old_stamp, (present != 0).then_some(old.as_slice()))
            }
        };
        if !wins_field {
            continue;
        }
        let (start, length) = set.value.as_ref().map_or((0, 0), |r| (r.start as i64, r.len() as i64));
        take.execute(params![
            object,
            set.field,
            stamp.clock as i64,
            writer,
            stamp.index as i64,
            spans.scope.to_vec(),
            spans.number as i64,
            set.value.is_some(),
            start,
            length
        ])?;
        match set.field.as_str() {
            KIND => {
                kind.execute(params![object, value.map(|v| String::from_utf8_lossy(v).into_owned())])?;
            }
            PLACE => {
                let (parent, position) = match value {
                    Some(v) => (Some(v[..16].to_vec()), v[16..].to_vec()),
                    None => (None, Vec::new()),
                };
                place.execute(params![object, parent, position])?;
            }
            ALIVE => {
                alive.execute(params![object, value != Some(&[0u8][..])])?;
            }
            _ => {}
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn space() -> Space {
        Space::open(None).unwrap()
    }

    #[test]
    fn a_commit_is_one_numbered_patch_and_wins_its_fields() {
        let mut space = space();
        let (notebook, page) = (mint(), mint());
        let n = space
            .commit(
                notebook,
                vec![
                    Set::kind(notebook, "notebook"),
                    Set::new(notebook, "title", Some(b"Physics".to_vec())),
                    Set::kind(page, "page"),
                    Set::place(page, notebook, &[0x80]),
                ],
                1,
            )
            .unwrap();
        assert_eq!(n, Some(1));
        assert_eq!(space.field(notebook, "title").unwrap(), Some(b"Physics".to_vec()));
        let n = space.commit(notebook, vec![Set::new(notebook, "title", Some(b"Maths".to_vec()))], 2).unwrap();
        assert_eq!(n, Some(2));
        assert_eq!(space.field(notebook, "title").unwrap(), Some(b"Maths".to_vec()));
        assert_eq!(space.commit(notebook, vec![], 3).unwrap(), None);
        assert_eq!(space.version(notebook).unwrap(), vec![(space.writer(), 2)]);
        let tree = space.tree(notebook, false).unwrap();
        assert_eq!(tree.iter().map(|t| (t.node.id, t.depth)).collect::<Vec<_>>(), [(notebook, 0), (page, 1)]);
        assert_eq!(tree[0].field("title"), Some(&b"Maths"[..]));
    }

    #[test]
    fn a_space_on_disk_opens_again_as_it_was_left() {
        let dir = std::env::temp_dir().join(format!("tubercore-{}", hex(&mint())));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("Library.tnspace");
        let (writer, root, object) = {
            let mut space = Space::open(Some(&path)).unwrap();
            let object = mint();
            space.commit(space.root(), vec![Set::kind(object, "folder"), Set::place(object, space.root(), &[0x80])], 1).unwrap();
            space.set_local("current", b"page").unwrap();
            (space.writer(), space.root(), object)
        };
        let space = Space::open(Some(&path)).unwrap();
        assert_eq!((space.writer(), space.root()), (writer, root));
        assert_eq!(space.node(object).unwrap().map(|n| n.kind), Some("folder".to_owned()));
        assert_eq!(space.local("current").unwrap(), Some(b"page".to_vec()));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn two_connections_to_one_file_wait_for_each_others_saves() {
        let disk = OnDisk::golden(3);
        drop(Space::open(Some(&disk.path)).unwrap());
        let saves = |path: std::path::PathBuf| {
            std::thread::spawn(move || {
                let mut space = Space::open(Some(&path)).unwrap();
                let root = space.root();
                (0..150).filter(|_| space.commit(root, vec![Set::kind(mint(), "folder")], 1).is_err()).count()
            })
        };
        let both = [saves(disk.path.clone()), saves(disk.path.clone())];
        assert_eq!(both.map(|thread| thread.join().unwrap()), [0, 0]);
    }

    #[test]
    fn the_space_root_reads_as_a_node_over_the_library() {
        let mut space = space();
        let root = space.root();
        assert_eq!(space.tree(root, false).unwrap().iter().map(|t| (t.node.id, t.node.kind.as_str())).collect::<Vec<_>>(), [(root, ROOT_KIND)]);
        let folder = mint();
        space.commit(root, vec![Set::kind(folder, "folder"), Set::place(folder, root, &[])], 1).unwrap();
        let tree = space.tree(root, false).unwrap();
        assert_eq!(tree.iter().map(|t| (t.node.id, t.depth)).collect::<Vec<_>>(), [(root, 0), (folder, 1)]);
        assert!(space.tree(mint(), false).unwrap().is_empty(), "only the root stands without an object");
    }

    /// A space's file in a directory of its own, gone with it.
    struct OnDisk {
        dir: std::path::PathBuf,
        path: std::path::PathBuf,
    }

    impl OnDisk {
        fn new() -> OnDisk {
            let dir = std::env::temp_dir().join(format!("tubercore-{}", hex(&mint())));
            std::fs::create_dir_all(&dir).unwrap();
            OnDisk { path: dir.join("Library.tnspace"), dir }
        }

        /// A copy of the golden corpus a build at schema `version` wrote.
        fn golden(version: i64) -> OnDisk {
            let disk = OnDisk::new();
            let golden = Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("../../apps/ipad/Fixtures/Golden/v{version}/Library.tnspace"));
            std::fs::copy(golden, &disk.path).unwrap();
            disk
        }

        /// Every row of every table and what made the tables, as SQLite
        /// holds them, but the schema's own row, which is answered apart.
        fn held(&self) -> (i64, Vec<String>) {
            let db = Connection::open(&self.path).unwrap();
            let schema = meta_int(&db, "schema").unwrap().unwrap();
            let mut rows = Vec::new();
            let mut tables = vec!["sqlite_schema".to_string()];
            let mut named = db.prepare("SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY name").unwrap();
            tables.extend(named.query_map([], |row| row.get::<_, String>(0)).unwrap().map(Result::unwrap));
            for table in tables {
                let only = if table == "meta" { "WHERE key <> 'schema'" } else { "" };
                let mut all = db.prepare(&format!("SELECT * FROM {table} {only}")).unwrap();
                let columns = all.column_count();
                let mut found = all.query([]).unwrap();
                while let Some(row) = found.next().unwrap() {
                    let values: Vec<_> = (0..columns).map(|n| row.get_ref(n).unwrap()).collect();
                    rows.push(format!("{table} {values:?}"));
                }
            }
            (schema, rows)
        }
    }

    impl Drop for OnDisk {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.dir);
        }
    }

    #[test]
    fn a_space_an_earlier_build_wrote_opens_and_is_stamped_10_and_nothing_else() {
        for version in [2, 3, 4, 5, 6, 7, 8, 9] {
            let disk = OnDisk::golden(version);
            let (was, before) = disk.held();
            assert_eq!(was, version, "the corpus is a version {version} space");
            assert!(before.iter().filter(|row| row.starts_with("patches ")).count() > 5, "and one with a library in it");
            let space = Space::open(Some(&disk.path)).unwrap();
            assert!(!space.tree(space.root(), false).unwrap().is_empty());
            drop(space);
            let (is, after) = disk.held();
            assert_eq!(is, 10);
            assert_eq!(before.len(), after.len());
            for (was, is) in before.iter().zip(&after) {
                assert!(was == is, "a row beside the schema's changed in the step from {version}: {was} is now {is}");
            }
            // Opened again, it is a version 10 space like any other.
            drop(Space::open(Some(&disk.path)).unwrap());
            assert!(disk.held() == (10, before));
        }
    }

    #[test]
    fn a_space_at_a_version_no_step_reaches_is_refused_and_left_as_it_was() {
        for version in [1, SCHEMA_VERSION + 1] {
            let disk = OnDisk::golden(3);
            Connection::open(&disk.path).unwrap().execute("UPDATE meta SET value = ?1 WHERE key = 'schema'", [version]).unwrap();
            let before = disk.held();
            assert!(matches!(Space::open(Some(&disk.path)), Err(LogFault::Version)));
            assert!(disk.held() == before && before.0 == version);
        }
    }

    fn hex(id: &Id) -> String {
        id.iter().map(|b| format!("{b:02x}")).collect()
    }

    #[test]
    fn two_spaces_that_trade_packs_converge_whatever_the_order() {
        let mut a = space();
        let mut b = space();
        let notebook = mint();
        let page = mint();
        a.commit(notebook, vec![Set::kind(notebook, "notebook"), Set::kind(page, "page"), Set::place(page, notebook, &[0x80])], 1).unwrap();
        b.ingest_pack(&a.seal(notebook, 1, 1).unwrap()).unwrap();
        // Concurrent: both retitle, b deletes the page, a moves it.
        a.commit(notebook, vec![Set::new(notebook, "title", Some(b"from a".to_vec())), Set::place(page, notebook, &[0x40])], 2).unwrap();
        b.commit(notebook, vec![Set::new(notebook, "title", Some(b"from b".to_vec())), Set::alive(page, false)], 2).unwrap();
        let from_a = a.seal(notebook, 2, 1).unwrap();
        let from_b = b.seal(notebook, 1, 1).unwrap();
        a.ingest_pack(&from_b).unwrap();
        b.ingest_pack(&from_a).unwrap();
        assert_eq!(a.field(notebook, "title").unwrap(), b.field(notebook, "title").unwrap());
        assert_eq!(a.tree(notebook, true).unwrap(), b.tree(notebook, true).unwrap());
        assert_eq!(a.tree(notebook, false).unwrap(), b.tree(notebook, false).unwrap());
        // A pack held twice changes nothing, and a relay is the same bytes.
        assert_eq!(a.ingest_pack(&from_b).unwrap(), 0);
        assert_eq!(a.relay(notebook, b.writer(), 1).unwrap(), from_b);
    }

    #[test]
    fn the_merge_made_again_from_the_patches_alone_is_the_same() {
        let mut a = space();
        let mut b = space();
        let notebook = mint();
        let objects: Vec<Id> = (0..20).map(|_| mint()).collect();
        for round in 0..6u8 {
            for (k, space) in [&mut a, &mut b].into_iter().enumerate() {
                let sets = objects
                    .iter()
                    .enumerate()
                    .filter(|(i, _)| (i + round as usize + k).is_multiple_of(3))
                    .flat_map(|(i, o)| {
                        [
                            Set::kind(*o, "layer"),
                            Set::place(*o, notebook, &[0x10 + round, i as u8 + 1]),
                            Set::new(*o, "layer", Some(vec![round, k as u8])),
                            Set::alive(*o, !(i + round as usize).is_multiple_of(4)),
                        ]
                    })
                    .collect();
                space.commit(notebook, sets, u64::from(round)).unwrap();
            }
            let va = a.version(notebook).unwrap();
            let vb = b.version(notebook).unwrap();
            let sent_a = a.seal(notebook, vb.iter().find(|v| v.0 == a.writer()).map_or(1, |v| v.1 + 1), 1).unwrap();
            let sent_b = b.seal(notebook, va.iter().find(|v| v.0 == b.writer()).map_or(1, |v| v.1 + 1), 1).unwrap();
            if round % 2 == 0 {
                a.ingest_pack(&sent_b).unwrap();
                b.ingest_pack(&sent_a).unwrap();
            } else {
                b.ingest_pack(&sent_a).unwrap();
                a.ingest_pack(&sent_b).unwrap();
            }
        }
        assert_eq!(a.merged(), b.merged());
        let before = a.merged();
        a.rebuild().unwrap();
        assert_eq!(a.merged(), before);
    }

    #[test]
    fn a_gap_or_a_second_story_under_one_number_is_refused() {
        let mut a = space();
        let mut b = space();
        let scope = mint();
        let object = mint();
        a.commit(scope, vec![Set::kind(object, "page")], 1).unwrap();
        a.commit(scope, vec![Set::new(object, "page", Some(vec![1]))], 2).unwrap();
        let second = a.bodies(&scope, &a.writer(), 2, 1).unwrap().remove(0);
        assert_eq!(b.ingest_patch(&second), Err(LogFault::Numbering));
        let first = a.bodies(&scope, &a.writer(), 1, 1).unwrap().remove(0);
        assert_eq!(b.ingest_patch(&first), Ok(true));
        assert_eq!(b.ingest_patch(&first), Ok(false));
        let mut other = Patch::decode(&first).unwrap();
        other.time_ms = 99;
        assert_eq!(b.ingest_patch(&other.encode()), Err(LogFault::Changed));
    }

    fn titled(object: Id, title: u8) -> Vec<Set> {
        vec![Set::kind(object, "notebook"), Set::new(object, "title", Some(vec![title]))]
    }

    /// Every pack `from` holds of `scope`, as `to` would fetch them.
    fn send(from: &Space, to: &mut Space, scope: Id) -> Result<usize, LogFault> {
        let packs: Vec<Vec<u8>> = from.packs(scope)?.into_iter().map(|(w, first, _)| from.relay(scope, w, first).unwrap()).collect();
        to.ingest_packs(&packs.iter().map(Vec::as_slice).collect::<Vec<_>>())
    }

    #[test]
    fn two_copies_of_one_library_file_become_two_writers_and_lose_nothing() {
        let disk = OnDisk::new();
        let copied = OnDisk::new();
        let (scope, early, late) = (mint(), mint(), mint());
        let mut a = Space::open(Some(&disk.path)).unwrap();
        a.commit(scope, titled(early, 1), 1).unwrap();
        a.seal_pending(scope, 1 << 20).unwrap();
        a.commit(scope, titled(late, 2), 2).unwrap();
        a.db.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);").unwrap();
        std::fs::copy(&disk.path, &copied.path).unwrap();
        let mut b = Space::open(Some(&copied.path)).unwrap();
        assert_eq!(a.writer(), b.writer(), "a copied library is one writer twice");

        let before = b.tree(scope, true).unwrap();
        let old = b.writer();
        let renewed = b.renew_writer().unwrap();
        assert_ne!(renewed, old);
        assert_eq!(b.tree(scope, true).unwrap(), before);
        // The sealed patch stays the old writer's; the other is the new one's.
        let mut version = vec![(old, 1), (renewed, 1)];
        version.sort();
        assert_eq!(b.version(scope).unwrap(), version);

        // Each goes on alone, and says different things.
        let (from_a, from_b) = (mint(), mint());
        a.commit(scope, titled(from_a, 3), 3).unwrap();
        b.commit(scope, titled(from_b, 4), 3).unwrap();
        a.seal_pending(scope, 1 << 20).unwrap();
        b.seal_pending(scope, 1 << 20).unwrap();
        send(&a, &mut b, scope).unwrap();
        send(&b, &mut a, scope).unwrap();
        for space in [&a, &b] {
            for (object, title) in [(early, 1), (late, 2), (from_a, 3), (from_b, 4)] {
                assert_eq!(space.field(object, "title").unwrap(), Some(vec![title]));
            }
        }
        assert_eq!(a.merged(), b.merged());
        // The new writer is the one the file opens with.
        drop(b);
        assert_eq!(Space::open(Some(&copied.path)).unwrap().writer(), renewed);
    }

    #[test]
    fn sealing_takes_what_was_never_sealed_and_repacking_changes_no_patch() {
        let mut a = space();
        let scope = mint();
        for n in 0..10u8 {
            a.commit(scope, titled(mint(), n), 1).unwrap();
            a.seal_pending(scope, 1 << 20).unwrap();
        }
        let writer = a.writer();
        assert_eq!(a.packs(scope).unwrap(), (1..=10).map(|n| (writer, n, 1)).collect::<Vec<_>>());
        a.seal_pending(scope, 1 << 20).unwrap();
        assert_eq!(a.packs(scope).unwrap().len(), 10, "nothing new is no pack");

        // One that fetched some of the small packs, and then the large one.
        let mut b = space();
        for n in 1..=4 {
            b.ingest_pack(&a.relay(scope, writer, n).unwrap()).unwrap();
        }
        assert!(!a.repack(scope, 11, 1 << 20).unwrap());
        assert!(a.repack(scope, 10, 1 << 20).unwrap());
        assert_eq!(a.packs(scope).unwrap(), [(writer, 1, 10)]);
        assert_eq!(send(&a, &mut b, scope).unwrap(), 6);
        assert_eq!(b.packs(scope).unwrap(), [(writer, 1, 10)]);
        assert_eq!(a.merged(), b.merged());
        assert_eq!(b.relay(scope, writer, 1).unwrap(), a.relay(scope, writer, 1).unwrap());
        // A pack inside one held adds none.
        b.ingest_pack(&a.seal(scope, 3, 2).unwrap()).unwrap();
        assert_eq!(b.packs(scope).unwrap(), [(writer, 1, 10)]);

        // Packs keep to the limit, and one patch over it goes alone.
        for n in [10, 5_000, 10, 10] {
            a.commit(scope, vec![Set::new(mint(), "title", Some(vec![7; n]))], 1).unwrap();
        }
        a.seal_pending(scope, 1_000).unwrap();
        assert_eq!(a.packs(scope).unwrap()[1..], [(writer, 11, 1), (writer, 12, 1), (writer, 13, 2)]);
    }

    #[test]
    fn packs_that_do_not_run_on_leave_the_space_as_it_was() {
        let mut a = space();
        let mut b = space();
        let scope = mint();
        for n in 0..3u8 {
            a.commit(scope, titled(mint(), n), 1).unwrap();
        }
        let (first, third) = (a.seal(scope, 1, 1).unwrap(), a.seal(scope, 3, 1).unwrap());
        assert_eq!(b.ingest_packs(&[&first, &third]), Err(LogFault::Numbering));
        assert!(b.version(scope).unwrap().is_empty() && b.packs(scope).unwrap().is_empty() && b.merged().is_empty());
    }

    #[test]
    fn a_folder_two_moves_cut_loose_is_found() {
        let mut space = space();
        let root = space.root();
        let (a, b, under, elsewhere) = (mint(), mint(), mint(), mint());
        for (id, parent) in [(a, root), (b, root), (under, a)] {
            space.commit(root, vec![Set::kind(id, "folder"), Set::place(id, parent, &[])], 1).unwrap();
        }
        space.commit(elsewhere, titled(elsewhere, 1), 1).unwrap();
        assert!(space.strays().unwrap().is_empty());
        space.commit(root, vec![Set::place(a, b, &[]), Set::place(b, a, &[])], 2).unwrap();
        let mut expected = vec![a, b, under];
        expected.sort();
        assert_eq!(space.strays().unwrap(), expected);
        space.commit(root, vec![Set::place(a, root, &[])], 3).unwrap();
        assert!(space.strays().unwrap().is_empty());
        space.commit(root, vec![Set::alive(a, false)], 4).unwrap();
        assert!(space.strays().unwrap().is_empty(), "what is under a dead folder is still in the tree");
    }

    #[test]
    fn a_library_that_joins_another_brings_what_it_holds_and_keeps_none_of_its_own_scope() {
        let (mut a, mut b) = (space(), space());
        let named = |id: Id, parent: Id, name: &str| {
            vec![Set::kind(id, "folder"), Set::place(id, parent, &[]), Set::new(id, "name", Some(name.as_bytes().to_vec()))]
        };
        let (theirs, folder, inside, gone, notebook) = (mint(), mint(), mint(), mint(), mint());
        let root = a.root();
        a.commit(root, named(theirs, root, "Theirs"), 1).unwrap();
        let old = b.root();
        for sets in [named(folder, old, "Mine"), named(inside, folder, "Inside"), named(gone, old, "Gone"), vec![Set::alive(gone, false)]] {
            b.commit(old, sets, 1).unwrap();
        }
        b.commit(notebook, titled(notebook, 9), 1).unwrap();

        b.join(root, 5).unwrap();
        a.seal_pending(root, 1 << 20).unwrap();
        b.seal_pending(root, 1 << 20).unwrap();
        send(&a, &mut b, root).unwrap();
        send(&b, &mut a, root).unwrap();
        assert_eq!(b.root(), a.root());
        assert_eq!(a.tree(a.root(), true).unwrap(), b.tree(a.root(), true).unwrap());
        let mut names: Vec<(Vec<u8>, u32)> =
            a.tree(a.root(), false).unwrap().iter().skip(1).map(|n| (n.field("name").unwrap().to_vec(), n.depth)).collect();
        names.sort();
        assert_eq!(names, [(b"Inside".to_vec(), 2), (b"Mine".to_vec(), 1), (b"Theirs".to_vec(), 1)]);
        assert!(b.version(old).unwrap().is_empty() && b.tree(old, true).unwrap().is_empty());
        assert_eq!(b.field(notebook, "title").unwrap(), Some(vec![9]), "a document is a scope of its own");
        let merged = b.merged();
        b.rebuild().unwrap();
        assert_eq!(b.merged(), merged);
        b.join(root, 6).unwrap();
        assert_eq!(b.merged(), merged, "joining again changes nothing");
    }

    #[test]
    fn a_dead_object_hides_what_is_under_it_and_undoing_brings_all_back() {
        let mut space = space();
        let (notebook, page, layer) = (mint(), mint(), mint());
        space
            .commit(
                notebook,
                vec![
                    Set::kind(notebook, "notebook"),
                    Set::kind(page, "page"),
                    Set::place(page, notebook, &[0x80]),
                    Set::kind(layer, "layer"),
                    Set::place(layer, page, &[0x80]),
                ],
                1,
            )
            .unwrap();
        space.commit(notebook, vec![Set::alive(page, false)], 2).unwrap();
        assert_eq!(space.tree(notebook, false).unwrap().len(), 1);
        assert_eq!(space.tree(notebook, true).unwrap().len(), 3);
        space.commit(notebook, vec![Set::alive(page, true)], 3).unwrap();
        assert_eq!(space.tree(notebook, false).unwrap().len(), 3);
    }

    #[test]
    fn a_cycle_two_moves_made_is_read_without_looping() {
        let mut space = space();
        let (notebook, a, b) = (mint(), mint(), mint());
        space
            .commit(
                notebook,
                vec![
                    Set::kind(notebook, "notebook"),
                    Set::kind(a, "folder"),
                    Set::place(a, notebook, &[0x80]),
                    Set::kind(b, "folder"),
                    Set::place(b, a, &[0x80]),
                ],
                1,
            )
            .unwrap();
        space.commit(notebook, vec![Set::place(notebook, b, &[0x80])], 2).unwrap();
        let tree = space.tree(notebook, false).unwrap();
        assert_eq!(tree.iter().map(|t| t.node.id).collect::<Vec<_>>(), [notebook, a, b]);
    }

    #[test]
    fn siblings_list_by_position_then_birth() {
        let mut space = space();
        let parent = mint();
        let (first, second, third) = (mint(), mint(), mint());
        space
            .commit(
                parent,
                vec![
                    Set::kind(parent, "page"),
                    Set::kind(second, "stroke"),
                    Set::place(second, parent, &[]),
                    Set::kind(third, "stroke"),
                    Set::place(third, parent, &[]),
                    Set::kind(first, "layer"),
                    Set::place(first, parent, &[]),
                ],
                1,
            )
            .unwrap();
        let tree = space.tree(parent, false).unwrap();
        assert_eq!(tree.iter().skip(1).map(|t| t.node.id).collect::<Vec<_>>(), [second, third, first]);
    }

    #[test]
    fn a_patch_from_earlier_moves_the_mark_and_not_the_time() {
        let mut here = space();
        let mut there = space();
        let scope = mint();
        let set = |value| vec![Set::new(scope, "title", Some(vec![value]))];
        there.commit(scope, set(1), 5).unwrap();
        here.commit(scope, set(2), 9).unwrap();
        let (time, mark) = here.last_save(scope).unwrap().unwrap();
        assert_eq!(here.ingest_pack(&there.seal(scope, 1, 1).unwrap()).unwrap(), 1);
        let (time_after, mark_after) = here.last_save(scope).unwrap().unwrap();
        assert_eq!((time, time_after), (9, 9));
        assert!(mark_after != mark);
        // At the time of the last one: nothing that was read is another.
        here.commit(scope, set(3), 9).unwrap();
        assert_eq!(here.last_save(scope).unwrap(), Some((9, mark_after)));
        here.commit(scope, set(4), 10).unwrap();
        assert!(here.last_save(scope).unwrap().unwrap().1 > mark_after);
    }

    #[test]
    fn a_dropped_scope_leaves_nothing_and_touches_no_other() {
        let mut space = space();
        let (kept, dropped) = (mint(), mint());
        for scope in [kept, dropped] {
            space.commit(scope, vec![Set::kind(scope, "notebook"), Set::new(scope, "title", Some(vec![1]))], 7).unwrap();
        }
        assert_eq!(space.modified(dropped).unwrap(), Some(7));
        space.drop_scopes(&[dropped]).unwrap();
        assert!(space.tree(dropped, true).unwrap().is_empty());
        assert!(space.version(dropped).unwrap().is_empty());
        assert_eq!(space.modified(dropped).unwrap(), None);
        assert_eq!(space.tree(kept, false).unwrap().len(), 1);
        let before = space.merged();
        space.rebuild().unwrap();
        assert_eq!(space.merged(), before);
    }

    #[test]
    fn several_dropped_at_once_leave_nothing_and_touch_no_other() {
        let mut space = space();
        let scopes: Vec<Id> = (0..1203).map(|_| mint()).collect();
        for (n, scope) in scopes.iter().enumerate() {
            space.commit(*scope, vec![Set::kind(*scope, "notebook"), Set::new(*scope, "title", Some(vec![n as u8]))], 7).unwrap();
        }
        space.drop_scopes(&[]).unwrap();
        let (kept, dropped) = (scopes[600], [&scopes[..600], &scopes[601..]].concat());
        space.drop_scopes(&dropped).unwrap();
        for scope in dropped {
            assert!(space.tree(scope, true).unwrap().is_empty());
            assert!(space.version(scope).unwrap().is_empty());
        }
        assert_eq!(space.tree(kept, false).unwrap()[0].field("title"), Some(&[600u16 as u8][..]));
        let before = space.merged();
        assert_eq!(before.len(), 3);
        space.rebuild().unwrap();
        assert_eq!(space.merged(), before);
    }

    #[test]
    fn a_shallow_tree_stops_at_its_depth() {
        let mut space = space();
        let (a, b, c) = (mint(), mint(), mint());
        space
            .commit(a, vec![Set::kind(a, "notebook"), Set::kind(b, "page"), Set::place(b, a, &[0x80]), Set::kind(c, "stroke"), Set::place(c, b, &[])], 0)
            .unwrap();
        assert_eq!(space.tree_to(a, false, 1).unwrap().len(), 2);
        assert_eq!(space.tree_to(a, false, 0).unwrap().len(), 1);
        assert_eq!(space.tree(a, false).unwrap().len(), 3);
    }

    #[test]
    fn a_tree_reads_each_field_from_the_patch_that_last_set_it() {
        let mut space = space();
        let (notebook, page) = (mint(), mint());
        let strokes: Vec<Id> = (0..40).map(|_| mint()).collect();
        let mut sets = vec![Set::kind(notebook, "notebook"), Set::kind(page, "page"), Set::place(page, notebook, &[0x80])];
        for (i, s) in strokes.iter().enumerate() {
            sets.extend([Set::kind(*s, "stroke"), Set::place(*s, page, &[]), Set::new(*s, "stroke", Some(vec![i as u8; 300 + i]))]);
        }
        space.commit(notebook, sets, 0).unwrap();
        space
            .commit(
                notebook,
                vec![Set::new(strokes[3], "transform", Some(b"moved".to_vec())), Set::new(strokes[5], "stroke", Some(Vec::new())), Set::new(page, "title", Some(b"Week 1".to_vec()))],
                1,
            )
            .unwrap();
        let tree = space.tree(page, false).unwrap();
        assert_eq!(tree.len(), 41);
        assert_eq!(tree[0].field("title"), Some(&b"Week 1"[..]));
        for node in &tree[1..] {
            let i = strokes.iter().position(|s| *s == node.node.id).unwrap();
            let expected = if i == 5 { Vec::new() } else { vec![i as u8; 300 + i] };
            assert_eq!(node.field("stroke"), Some(expected.as_slice()), "stroke {i}");
            assert_eq!(node.field("transform"), (i == 3).then_some(&b"moved"[..]));
        }
    }

    #[test]
    fn a_tree_reads_only_what_is_under_its_root() {
        let space = space();
        for sql in <[String; 2]>::from(tree_queries(MAX_DEPTH)) {
            let mut plan = space.db.prepare(&format!("EXPLAIN QUERY PLAN {sql}")).unwrap();
            let steps: Vec<String> = plan.query_map(params![mint().to_vec(), true], |row| row.get(3)).unwrap().map(Result::unwrap).collect();
            assert!(steps.iter().all(|step| !step.starts_with("SCAN o") && !step.starts_with("SCAN f")), "{steps:?}");
        }
    }

    #[test]
    fn what_has_a_place_two_levels_down_is_read_without_the_strokes_beside_it() {
        let mut space = space();
        let (notebook, page, gone, other) = (mint(), mint(), mint(), mint());
        let (first, second, dead, note) = (mint(), mint(), mint(), mint());
        let layer = |id: Id, under: Id, at: u8| vec![Set::kind(id, "layer"), Set::place(id, under, &[at]), Set::new(id, "layer", Some(id.to_vec()))];
        let mut sets = vec![Set::kind(notebook, "notebook")];
        for (n, id) in [page, gone].into_iter().enumerate() {
            sets.extend([Set::kind(id, "page"), Set::place(id, notebook, &[0x80 + n as u8])]);
        }
        sets.extend(layer(second, page, 0x90));
        sets.extend(layer(first, page, 0x80));
        sets.extend(layer(dead, page, 0xA0));
        sets.extend(layer(mint(), gone, 0x80));
        sets.extend([Set::kind(note, "note"), Set::place(note, page, &[0x81]), Set::alive(dead, false), Set::alive(gone, false)]);
        for _ in 0..50 {
            let stroke = mint();
            sets.extend([Set::kind(stroke, "stroke"), Set::place(stroke, page, &[]), Set::new(stroke, "stroke", Some(vec![1; 40]))]);
        }
        space.commit(notebook, sets, 1).unwrap();
        space.commit(other, layer(mint(), page, 0x99).into_iter().take(1).collect(), 1).unwrap();
        let found = space.placed_below(notebook, "layer").unwrap();
        assert_eq!(found.iter().map(|n| n.node.id).collect::<Vec<_>>(), [first, second]);
        assert_eq!(found[0].field("layer"), Some(&first[..]));
        assert_eq!((found[0].node.parent, found[0].fields.len()), (Some(page), 1));
        for sql in <[String; 2]>::from(placed_queries()) {
            let mut plan = space.db.prepare(&format!("EXPLAIN QUERY PLAN {sql}")).unwrap();
            let steps: Vec<String> = plan.query_map(params![mint().to_vec(), "layer"], |row| row.get(3)).unwrap().map(Result::unwrap).collect();
            assert!(steps[0].starts_with("SEARCH p USING INDEX objects_by_parent (parent=?)"), "{steps:?}");
            assert!(steps[1].starts_with("SEARCH o USING INDEX objects_by_parent (parent=? AND position>?)"), "{steps:?}");
            assert!(steps.iter().all(|step| !step.starts_with("SCAN")), "{steps:?}");
        }
    }

    #[test]
    fn the_living_among_some_named_have_the_one_field_asked_for() {
        let mut space = space();
        let (notebook, page, moved, still, dead) = (mint(), mint(), mint(), mint(), mint());
        let mut sets = vec![Set::kind(notebook, "notebook"), Set::kind(page, "page"), Set::place(page, notebook, &[0x80])];
        for id in [moved, still, dead] {
            sets.extend([Set::kind(id, "stroke"), Set::place(id, page, &[]), Set::new(id, "stroke", Some(vec![1; 40]))]);
        }
        sets.push(Set::alive(dead, false));
        space.commit(notebook, sets, 1).unwrap();
        space.commit(notebook, vec![Set::new(moved, "transform", Some(vec![7; 6]))], 2).unwrap();
        let found = space.living(&[still, dead, mint(), moved], "transform").unwrap();
        assert_eq!(found.iter().map(|n| n.node.id).collect::<Vec<_>>(), [still, moved]);
        assert_eq!((found[0].fields.len(), found[1].fields.len()), (0, 1));
        assert_eq!((found[1].field("transform"), found[1].node.parent), (Some(&[7u8; 6][..]), Some(page)));
        assert!(space.living(&[], "transform").unwrap().is_empty());
    }

    #[test]
    fn blobs_are_written_once_and_local_values_stay_local() {
        let mut space = space();
        let id = mint();
        space.put_blob(id, b"first").unwrap();
        space.put_blob(id, b"second").unwrap();
        assert_eq!(space.blob(id).unwrap(), Some(b"first".to_vec()));
        space.set_local("k", b"v").unwrap();
        assert_eq!(space.local("k").unwrap(), Some(b"v".to_vec()));
        assert_eq!(space.local("other").unwrap(), None);
    }
}
