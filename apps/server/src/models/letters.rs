//! The mailbox. A letter is a file an iPad left for the others, sealed with a
//! key the server doesn't have. It has the path the app's own sync engine
//! gives it (`Docs/Cloud.md`, *The folder*), and nothing else is taken, so an
//! account is not a place to keep files.

use chrono::Utc;
use loco_rs::prelude::*;
use sea_orm::{DbBackend, FromQueryResult, Statement};
use uuid::Uuid;

pub use super::_entities::letters::{self, ActiveModel, Column, Entity, Model};
use super::users;
use crate::data::secret;

/// What may wait for one account.
pub const MOST_WAITING: i64 = 50 * 1024 * 1024;
/// One letter: a pack is about 4 MB, and what goes past it is one large patch.
pub const MOST_BYTES: usize = 8 * 1024 * 1024;
pub const KEPT_SECONDS: i64 = 14 * 24 * 60 * 60;

impl ActiveModelBehavior for ActiveModel {}

/// A path in the mailbox, taken apart.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Place {
    pub folder: String,
    pub name: String,
}

fn is_id(text: &str) -> bool {
    Uuid::parse_str(text).is_ok_and(|id| id.hyphenated().to_string().eq_ignore_ascii_case(text))
        && !text.bytes().any(|b| b.is_ascii_lowercase())
}

fn is_number(text: &str) -> bool {
    !text.starts_with('0') && text.bytes().all(|b| b.is_ascii_digit()) && text.parse::<i64>().is_ok()
}

/// Whether `folder` is one the engine lists.
#[must_use]
pub fn is_folder(folder: &str) -> bool {
    folder == "Devices" || folder.strip_prefix("Notes/").is_some_and(is_id)
}

impl Place {
    /// `Devices/<id>` or `Notes/<id>/<scope>.<writer>.<first>.<count>`, or
    /// nothing.
    #[must_use]
    pub fn parse(path: &str) -> Option<Self> {
        let (folder, name) = path.rsplit_once('/')?;
        let is_name = if folder == "Devices" {
            is_id(name)
        } else {
            let parts: Vec<_> = name.split('.').collect();
            matches!(parts[..], [scope, writer, first, count]
                if is_id(scope) && is_id(writer) && is_number(first) && is_number(count))
        };
        (is_folder(folder) && is_name).then(|| Self { folder: folder.to_owned(), name: name.to_owned() })
    }
}

#[derive(Debug, FromQueryResult)]
pub struct Listed {
    pub name: String,
    pub tag: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Put {
    Kept,
    /// There is no room, or the place is another iPad's.
    Refused,
}

fn now() -> i64 {
    Utc::now().timestamp()
}

impl Model {
    /// # Errors
    /// When the database can't be asked.
    pub async fn list(db: &DatabaseConnection, user: i64, folder: &str) -> ModelResult<Vec<Listed>> {
        Ok(Entity::find()
            .select_only()
            .columns([Column::Name, Column::Tag])
            .filter(Column::UserId.eq(user))
            .filter(Column::Folder.eq(folder))
            .filter(Column::PutAt.gt(now() - KEPT_SECONDS))
            .order_by_asc(Column::Name)
            .into_model::<Listed>()
            .all(db)
            .await?)
    }

    /// # Errors
    /// When the database can't be asked.
    pub async fn find(db: &DatabaseConnection, user: i64, place: &Place) -> ModelResult<Option<Self>> {
        Ok(Entity::find()
            .filter(Column::UserId.eq(user))
            .filter(Column::Folder.eq(&place.folder))
            .filter(Column::Name.eq(&place.name))
            .filter(Column::PutAt.gt(now() - KEPT_SECONDS))
            .one(db)
            .await?)
    }

    /// Leaves a letter, or replaces one of this iPad's own. An account's
    /// letters are put one at a time, so two at once can't both have the last
    /// of the room.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn put(
        db: &DatabaseConnection,
        user: i64,
        device: i64,
        place: &Place,
        bytes: Vec<u8>,
    ) -> ModelResult<Put> {
        Self::sweep(db).await?;
        let size = i64::try_from(bytes.len()).map_err(|e| ModelError::Any(e.into()))?;
        let tag = tag(&bytes);
        let txn = db.begin().await?;
        users::Model::hold(&txn, user).await?;
        let done = txn
            .execute_raw(Statement::from_sql_and_values(
                DbBackend::Postgres,
                "INSERT INTO letters (user_id, device_id, folder, name, tag, size, bytes, put_at)
                 SELECT $1, $2, $3, $4, $5, $6, $7, $8
                 WHERE $6 + (SELECT COALESCE(SUM(size), 0) FROM letters
                             WHERE user_id = $1 AND NOT (folder = $3 AND name = $4)) <= $9
                 ON CONFLICT (user_id, folder, name) DO UPDATE
                 SET tag = excluded.tag, size = excluded.size, bytes = excluded.bytes, put_at = excluded.put_at
                 WHERE letters.device_id = excluded.device_id",
                [
                    user.into(),
                    device.into(),
                    place.folder.clone().into(),
                    place.name.clone().into(),
                    tag.into(),
                    size.into(),
                    bytes.into(),
                    now().into(),
                    MOST_WAITING.into(),
                ],
            ))
            .await?;
        txn.commit().await?;
        Ok(if done.rows_affected() == 1 { Put::Kept } else { Put::Refused })
    }

    /// Takes away one of this iPad's own.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn take_away(db: &DatabaseConnection, device: i64, place: &Place) -> ModelResult<()> {
        Entity::delete_many()
            .filter(Column::DeviceId.eq(device))
            .filter(Column::Folder.eq(&place.folder))
            .filter(Column::Name.eq(&place.name))
            .exec(db)
            .await?;
        Ok(())
    }

    /// How many bytes wait for an account.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn waiting(db: &DatabaseConnection, user: i64) -> ModelResult<i64> {
        let sum = Entity::find()
            .select_only()
            .column_as(Expr::cust("COALESCE(SUM(size), 0)::BIGINT"), "sum")
            .filter(Column::UserId.eq(user))
            .into_tuple::<i64>()
            .one(db)
            .await?;
        Ok(sum.unwrap_or(0))
    }

    /// Whatever has waited too long, anyone's.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn sweep(db: &DatabaseConnection) -> ModelResult<()> {
        Entity::delete_many().filter(Column::PutAt.lte(now() - KEPT_SECONDS)).exec(db).await?;
        Ok(())
    }
}

/// What changes whenever the bytes do.
fn tag(bytes: &[u8]) -> String {
    use sha2::{Digest, Sha256};
    secret::hex(&Sha256::digest(bytes)[..16])
}

#[cfg(test)]
mod tests {
    use super::*;

    const A: &str = "4A1D2C6E-6E0F-4E53-9A3C-0D8C5B1E7F10";

    #[test]
    fn only_the_engines_own_paths_are_places() {
        assert!(Place::parse(&format!("Devices/{A}")).is_some());
        assert!(Place::parse(&format!("Notes/{A}/{A}.{A}.1.12")).is_some());
        for path in [
            "Devices".to_owned(),
            "TuberNotes.json".to_owned(),
            "Devices/holiday.mov".to_owned(),
            format!("Devices/{}", A.to_lowercase()),
            format!("Devices/{}", A.replace('-', "")),
            format!("Devices/../{A}"),
            format!("Files/{A}/{A}.{A}.heic"),
            format!("Notes/{A}"),
            format!("Notes/{A}/{A}.{A}.0.12"),
            format!("Notes/{A}/{A}.{A}.01.12"),
            format!("Notes/{A}/{A}.{A}.1.99999999999999999999"),
            format!("Notes/{A}/{A}.{A}.1.12.exe"),
            format!("Notes/{A}/../{A}/{A}.{A}.1.12"),
        ] {
            assert_eq!(Place::parse(&path), None, "{path}");
        }
    }
}
