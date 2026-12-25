//! What one iPad asks another once each knows the other: the files of a
//! folder, and one file, whole.
//!
//! The first stream of a connection carries the two proofs, the opener's
//! first. Every stream after it is one question: a byte for what is wanted and
//! the path, answered by a byte, the answer's length and the answer.

use iroh::endpoint::{Connection, RecvStream, SendStream};
use serde::{Deserialize, Serialize};
use tokio::sync::oneshot;

use crate::{End, Fault, Key, Link, REACH, STALL, end, fault, hear, say, shared::Side};

pub(crate) const ALPN: &[u8] = b"tubernotes/files/1";

/// The engine's paths are three identities long at most, and two numbers.
const MOST_PATH: usize = 1024;
/// What one answer may be: a long PDF is the largest thing there is.
const MOST_ANSWER: u64 = 1024 * 1024 * 1024;
const STEP: usize = 256 * 1024;

/// A file in a folder, as `CloudFile` in the app: `tag` changes whenever its
/// bytes do.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct File {
    pub name: String,
    pub tag: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Want {
    List(String),
    Read(String),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Answer {
    Files(Vec<File>),
    Bytes(Vec<u8>),
    Missing,
}

/// Something another iPad wants, to answer once. Dropped, it tells that iPad
/// there is no answer.
pub struct Question {
    want: Want,
    answer: oneshot::Sender<Answer>,
}

impl Question {
    #[must_use]
    pub fn want(&self) -> &Want {
        &self.want
    }

    /// # Panics
    /// When a list is answered with bytes, or a file with a list.
    pub fn answer(self, answer: Answer) {
        match (&self.want, &answer) {
            (_, Answer::Missing) | (Want::List(_), Answer::Files(_)) | (Want::Read(_), Answer::Bytes(_)) => {}
            _ => panic!("{:?} was answered with something else", self.want),
        }
        // The one who asked may have gone.
        let _ = self.answer.send(answer);
    }
}

impl Link {
    /// The files directly in `folder` on another iPad.
    ///
    /// # Errors
    /// When it can't be reached, doesn't know this iPad, or has no answer.
    pub async fn list(&self, key: Key, folder: &str) -> Result<Vec<File>, Fault> {
        let bytes = self.ask(key, &Want::List(folder.to_owned())).await?;
        serde_json::from_slice(&bytes).map_err(|_| Fault::Refused)
    }

    /// One of its files.
    ///
    /// # Errors
    /// `Fault::Missing` when there is none, and as for [`Link::list`].
    pub async fn read(&self, key: Key, path: &str) -> Result<Vec<u8>, Fault> {
        self.ask(key, &Want::Read(path.to_owned())).await
    }

    async fn ask(&self, key: Key, want: &Want) -> Result<Vec<u8>, Fault> {
        let (connection, is_fresh) = self.connection(key).await?;
        match ask(&connection, want).await {
            // It slept since the last question, and may be awake again.
            Err(Fault::Offline) if !is_fresh => {
                end(&connection, End::Done);
                ask(&self.connection(key).await?.0, want).await
            }
            answer => answer,
        }
    }

    /// The connection to `key`, and whether it was only just made.
    async fn connection(&self, key: Key) -> Result<(Connection, bool), Fault> {
        let open = {
            let others = self.0.others.read().expect("nothing panics with it");
            others.get(&key).ok_or(Fault::Stranger)?.open.clone()
        };
        // Held while connecting, so four questions at once make one.
        let mut open = open.lock().await;
        if let Some(connection) = open.as_ref().filter(|c| c.close_reason().is_none()) {
            return Ok((connection.clone(), false));
        }
        let shared = self.shared().ok_or(Fault::Stranger)?;
        let connection = self.reach(key, ALPN).await?;
        let proven = async {
            let (mut to, mut from) = connection.open_bi().await.map_err(|_| Fault::Offline)?;
            say(&mut to, shared.proof(&connection, Side::Opened)?.as_bytes()).await?;
            let theirs = hear(&mut from, REACH).await?;
            // Compared as hashes, which takes as long whatever they are.
            if shared.proof(&connection, Side::Took)? == blake3::Hash::from_bytes(theirs) {
                Ok(())
            } else {
                Err(Fault::Stranger)
            }
        };
        if let Err(why) = proven.await {
            let why = if why == Fault::Offline { fault(&connection) } else { why };
            end(&connection, End::Stranger);
            return Err(why);
        }
        // Struck off while it was being reached.
        if !self.knows(key) {
            end(&connection, End::Stranger);
            return Err(Fault::Stranger);
        }
        *open = Some(connection.clone());
        Ok((connection, true))
    }

    /// Answers one of the person's iPads for as long as it stays.
    pub(crate) async fn answer(&self, connection: Connection) {
        if self.check(&connection).await.is_err() {
            end(&connection, End::Stranger);
            return;
        }
        while let Ok((to, from)) = connection.accept_bi().await {
            let link = self.clone();
            tokio::spawn(async move {
                // One that went wrong stops short of the length it gave, so
                // it can't pass for the whole.
                let _ = link.answer_one(to, from).await;
            });
        }
    }

    async fn check(&self, connection: &Connection) -> Result<(), Fault> {
        let shared = self.shared().ok_or(Fault::Stranger)?;
        let (mut to, mut from) = tokio::time::timeout(REACH, connection.accept_bi())
            .await
            .ok()
            .and_then(Result::ok)
            .ok_or(Fault::Offline)?;
        let theirs = hear(&mut from, REACH).await?;
        if shared.proof(connection, Side::Opened)? != blake3::Hash::from_bytes(theirs) {
            return Err(Fault::Stranger);
        }
        say(&mut to, shared.proof(connection, Side::Took)?.as_bytes()).await
    }

    async fn answer_one(&self, mut to: SendStream, mut from: RecvStream) -> Result<(), Fault> {
        let asked = tokio::time::timeout(REACH, from.read_to_end(MOST_PATH + 1)).await;
        let asked = asked.ok().and_then(Result::ok).ok_or(Fault::Offline)?;
        let want = match asked.split_first() {
            Some((kind, path)) => std::str::from_utf8(path).ok().and_then(|path| match kind {
                1 => Some(Want::List(path.to_owned())),
                2 => Some(Want::Read(path.to_owned())),
                _ => None,
            }),
            None => None,
        };
        let answer = match want {
            Some(want) => {
                let (sender, answer) = oneshot::channel();
                self.0.host.asked(Question { want, answer: sender });
                tokio::select! {
                    answer = answer => answer.ok(),
                    // It gave up, and what was being read is no use now.
                    _ = to.stopped() => return Ok(()),
                }
            }
            None => None,
        };
        let (fault, bytes) = match answer {
            Some(Answer::Files(files)) => (Fault::None, serde_json::to_vec(&files).expect("a list is plain data")),
            Some(Answer::Bytes(bytes)) => (Fault::None, bytes),
            Some(Answer::Missing) => (Fault::Missing, Vec::new()),
            None => (Fault::Refused, Vec::new()),
        };
        let mut head = [0; 9];
        head[0] = fault as u8;
        head[1..].copy_from_slice(&(bytes.len() as u64).to_le_bytes());
        say(&mut to, &head).await?;
        for step in bytes.chunks(STEP) {
            say(&mut to, step).await?;
        }
        let _ = to.finish();
        Ok(())
    }
}

async fn ask(connection: &Connection, want: &Want) -> Result<Vec<u8>, Fault> {
    let lost = |_| fault(connection);
    let (kind, path) = match want {
        Want::List(folder) => (1, folder),
        Want::Read(path) => (2, path),
    };
    assert!(path.len() <= MOST_PATH, "a path of {} bytes", path.len());
    let (mut to, mut from) = tokio::time::timeout(REACH, connection.open_bi())
        .await
        .map_err(|_| Fault::Offline)?
        .map_err(|_| fault(connection))?;
    say(&mut to, &[&[kind], path.as_bytes()].concat()).await.map_err(lost)?;
    let _ = to.finish();
    // The library is read before the first byte comes, which takes a while
    // for a large file.
    let head: [u8; 9] = hear(&mut from, STALL).await.map_err(lost)?;
    match head[0] {
        0 => {}
        3 => return Err(Fault::Missing),
        _ => return Err(Fault::Refused),
    }
    let length = u64::from_le_bytes(head[1..].try_into().expect("eight of nine"));
    if length > MOST_ANSWER {
        return Err(Fault::Refused);
    }
    let length = usize::try_from(length).map_err(|_| Fault::Refused)?;
    // Room is made as it comes, not on the other's word.
    let mut bytes = Vec::with_capacity(length.min(STEP));
    let mut step = vec![0; STEP];
    while bytes.len() < length {
        let most = STEP.min(length - bytes.len());
        match tokio::time::timeout(STALL, from.read(&mut step[..most])).await {
            Ok(Ok(Some(count))) => bytes.extend_from_slice(&step[..count]),
            _ => return Err(fault(connection)),
        }
    }
    Ok(bytes)
}
