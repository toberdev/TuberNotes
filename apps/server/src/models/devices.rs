use chrono::Utc;
use loco_rs::prelude::*;

pub use super::_entities::devices::{self, ActiveModel, Column, Entity, Model};
use super::users;
use crate::data::secret;

/// How many iPads one account may have.
pub const MOST: u64 = 10;
const MOST_NAME: usize = 100;
/// An iPad's addresses, as iroh writes them.
const MOST_ADDRESS: usize = 4096;

impl ActiveModelBehavior for ActiveModel {}

/// Whether `key` is written as iroh writes one: 32 bytes in lower case hex.
#[must_use]
pub fn is_key(key: &str) -> bool {
    key.len() == 64 && key.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// A name with nothing in it that could pass for another line or word.
#[must_use]
pub fn tidy(name: &str) -> Option<String> {
    let name: String = name.trim().chars().filter(|c| !c.is_control()).take(MOST_NAME).collect();
    (!name.is_empty()).then_some(name)
}

impl Model {
    /// Puts an iPad on an account, or signs one in again under a new token.
    /// `None` when the account has all it may.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn sign_in(db: &DatabaseConnection, user: i64, key: &str, name: &str) -> ModelResult<Option<String>> {
        let token = secret::mint();
        let now = Utc::now().into();
        let txn = db.begin().await?;
        users::Model::hold(&txn, user).await?;
        let held = Entity::find().filter(Column::UserId.eq(user)).filter(Column::Key.eq(key)).one(&txn).await?;
        if let Some(held) = held {
            let mut change = held.into_active_model();
            change.name = Set(name.to_owned());
            change.token_hash = Set(secret::hash(&token));
            change.seen_at = Set(now);
            change.update(&txn).await?;
        } else {
            if Entity::find().filter(Column::UserId.eq(user)).count(&txn).await? >= MOST {
                return Ok(None);
            }
            ActiveModel {
                user_id: Set(user),
                key: Set(key.to_owned()),
                name: Set(name.to_owned()),
                token_hash: Set(secret::hash(&token)),
                seen_at: Set(now),
                created_at: Set(now),
                updated_at: Set(now),
                ..Default::default()
            }
            .insert(&txn)
            .await?;
        }
        txn.commit().await?;
        Ok(Some(token))
    }

    /// # Errors
    /// When the database can't be asked.
    pub async fn find_by_token(db: &DatabaseConnection, token: &str) -> ModelResult<Option<Self>> {
        Ok(Entity::find().filter(Column::TokenHash.eq(secret::hash(token))).one(db).await?)
    }

    /// Whether any account has this key, which is all the relay asks.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn is_known(db: &DatabaseConnection, key: &str) -> ModelResult<bool> {
        Ok(Entity::find().filter(Column::Key.eq(key)).count(db).await? > 0)
    }

    /// # Errors
    /// When the database can't be asked.
    pub async fn all(db: &DatabaseConnection, user: i64) -> ModelResult<Vec<Self>> {
        Ok(Entity::find().filter(Column::UserId.eq(user)).order_by_asc(Column::Id).all(db).await?)
    }

    /// It is awake, and here is where. Answers `false` for a name or an
    /// address nobody should have sent.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn greet(self, db: &DatabaseConnection, name: &str, address: &str) -> ModelResult<bool> {
        let Some(name) = tidy(name) else { return Ok(false) };
        if address.len() > MOST_ADDRESS {
            return Ok(false);
        }
        let mut change = self.into_active_model();
        change.name = Set(name);
        change.address = Set(Some(address.to_owned()));
        change.seen_at = Set(Utc::now().into());
        change.update(db).await?;
        Ok(true)
    }

    /// Takes an iPad off an account, and what it left in the mailbox with it.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn remove(db: &DatabaseConnection, user: i64, key: &str) -> ModelResult<bool> {
        let gone = Entity::delete_many().filter(Column::UserId.eq(user)).filter(Column::Key.eq(key)).exec(db).await?;
        Ok(gone.rows_affected == 1)
    }

    /// Every iPad signs in again.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn remove_all(db: &DatabaseConnection, user: i64) -> ModelResult<()> {
        Entity::delete_many().filter(Column::UserId.eq(user)).exec(db).await?;
        Ok(())
    }
}
