use chrono::Utc;
use loco_rs::prelude::*;

pub use super::_entities::invites::{self, ActiveModel, Column, Entity, Model};
use crate::data::secret;

impl ActiveModelBehavior for ActiveModel {}

impl Model {
    /// Answers the code, which is kept nowhere.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn make(db: &DatabaseConnection) -> ModelResult<String> {
        let code = secret::mint();
        let now = Utc::now().into();
        ActiveModel {
            code_hash: Set(secret::hash(&code)),
            created_at: Set(now),
            updated_at: Set(now),
            ..Default::default()
        }
        .insert(db)
        .await?;
        Ok(code)
    }

    /// Uses `code` up. Answers whether it was good.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn spend<C: ConnectionTrait>(db: &C, code: &str) -> ModelResult<bool> {
        let gone = Entity::delete_many().filter(Column::CodeHash.eq(secret::hash(code.trim()))).exec(db).await?;
        Ok(gone.rows_affected == 1)
    }
}
