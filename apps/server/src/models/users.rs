use chrono::{Duration, Utc};
use loco_rs::{hash, prelude::*};
use sea_orm::{DatabaseTransaction, QuerySelect, SqlErr};
use std::sync::OnceLock;

pub use super::_entities::users::{self, ActiveModel, Column, Entity, Model};
use super::invites;
use crate::data::secret;

pub const LEAST_PASSWORD: usize = 10;
/// Long enough for a sentence, short enough that hashing one costs nothing.
const MOST_PASSWORD: usize = 200;
const RESET_LASTS_MINUTES: i64 = 30;

#[async_trait]
impl ActiveModelBehavior for ActiveModel {
    async fn before_save<C: ConnectionTrait>(mut self, _db: &C, insert: bool) -> Result<Self, DbErr> {
        if insert {
            self.pid = Set(Uuid::new_v4().to_string());
        }
        Ok(self)
    }
}

#[async_trait]
impl SessionUser for Model {
    async fn find_by_session_id(ctx: &AppContext, id: &str) -> Result<Option<Self>> {
        Ok(Entity::find().filter(Column::Pid.eq(id)).one(&ctx.db).await?)
    }
}

/// Why somebody could not have an account, in words for them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Refusal {
    Email,
    Password,
    Invite,
    Taken,
}

impl Refusal {
    /// Where on the form it goes.
    #[must_use]
    pub const fn field(self) -> &'static str {
        match self {
            Self::Email | Self::Taken => "email",
            Self::Password => "password",
            Self::Invite => "invite",
        }
    }

    #[must_use]
    pub const fn words(self) -> &'static str {
        match self {
            Self::Email => "Enter an email address.",
            Self::Password => "Use a password of at least 10 characters.",
            Self::Invite => "That invitation has been used or isn’t one of ours. Ask for another.",
            Self::Taken => "That email address has an account already. Sign in instead.",
        }
    }
}

fn is_email(text: &str) -> bool {
    validator::ValidateEmail::validate_email(&text) && text.len() <= 254
}

/// Whether `password` may be one.
#[must_use]
pub fn is_password(password: &str) -> bool {
    password.chars().count() >= LEAST_PASSWORD && password.len() <= MOST_PASSWORD
}

impl Model {
    async fn find_by_email(db: &DatabaseConnection, email: &str) -> ModelResult<Option<Self>> {
        Ok(Entity::find().filter(Column::Email.eq(tidy(email))).one(db).await?)
    }

    /// The account these open. One that isn't there takes as long to refuse
    /// as a wrong password, so the wait tells nobody which it was.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn sign_in(db: &DatabaseConnection, email: &str, password: &str) -> ModelResult<Option<Self>> {
        static NOBODY: OnceLock<String> = OnceLock::new();
        if password.len() > MOST_PASSWORD {
            return Ok(None);
        }
        let found = Self::find_by_email(db, email).await?;
        let kept = found.as_ref().map_or_else(
            || NOBODY.get_or_init(|| hash::hash_password(&secret::mint()).unwrap_or_default()).as_str(),
            |user| user.password.as_str(),
        );
        let is_right = hash::verify_password(password, kept);
        Ok(found.filter(|_| is_right))
    }

    #[must_use]
    pub fn has_password(&self, password: &str) -> bool {
        password.len() <= MOST_PASSWORD && hash::verify_password(password, &self.password)
    }

    /// Makes an account and uses up the invitation, or does neither.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn sign_up(
        db: &DatabaseConnection,
        email: &str,
        password: &str,
        invite: &str,
    ) -> ModelResult<std::result::Result<Self, Refusal>> {
        let email = tidy(email);
        if !is_email(&email) {
            return Ok(Err(Refusal::Email));
        }
        if !is_password(password) {
            return Ok(Err(Refusal::Password));
        }
        let password = hash::hash_password(password).map_err(|e| ModelError::Any(e.into()))?;
        let txn = db.begin().await?;
        // The invitation first: without one, nobody is told whose address
        // has an account.
        if !invites::Model::spend(&txn, invite).await? {
            return Ok(Err(Refusal::Invite));
        }
        if Entity::find().filter(Column::Email.eq(&email)).one(&txn).await?.is_some() {
            return Ok(Err(Refusal::Taken));
        }
        let user = match (ActiveModel { email: Set(email), password: Set(password), ..stamped() }).insert(&txn).await {
            Ok(user) => user,
            // Somebody else was as quick with it.
            Err(e) if matches!(e.sql_err(), Some(SqlErr::UniqueConstraintViolation(_))) => {
                return Ok(Err(Refusal::Taken));
            }
            Err(e) => return Err(e.into()),
        };
        txn.commit().await?;
        Ok(Ok(user))
    }

    /// Makes whatever else holds this account wait until `txn` is over, so that
    /// what is counted in it stays true until it is written.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn hold(txn: &DatabaseTransaction, user: i64) -> ModelResult<()> {
        Entity::find_by_id(user).lock_exclusive().one(txn).await?;
        Ok(())
    }

    /// Readies a new password for the account at `email`, if there is one.
    /// Answers the token its email carries.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn begin_reset(db: &DatabaseConnection, email: &str) -> ModelResult<Option<(Self, String)>> {
        let Some(user) = Self::find_by_email(db, email).await? else { return Ok(None) };
        let token = secret::mint();
        let mut change = user.into_active_model();
        change.reset_hash = Set(Some(secret::hash(&token)));
        change.reset_sent_at = Set(Some(Utc::now().into()));
        Ok(Some((change.update(db).await?, token)))
    }

    /// The account `token` was sent to, while it is good.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn find_by_reset(db: &DatabaseConnection, token: &str) -> ModelResult<Option<Self>> {
        let found = Entity::find().filter(Column::ResetHash.eq(secret::hash(token))).one(db).await?;
        Ok(found.filter(|user| {
            user.reset_sent_at.is_some_and(|sent| sent + Duration::minutes(RESET_LASTS_MINUTES) >= Utc::now())
        }))
    }

    /// # Errors
    /// When the database can't be asked.
    pub async fn set_password(self, db: &DatabaseConnection, password: &str) -> ModelResult<Self> {
        let mut change = self.into_active_model();
        change.password = Set(hash::hash_password(password).map_err(|e| ModelError::Any(e.into()))?);
        change.reset_hash = Set(None);
        change.reset_sent_at = Set(None);
        Ok(change.update(db).await?)
    }

    /// The account, its iPads and all that waits for them.
    ///
    /// # Errors
    /// When the database can't be asked.
    pub async fn remove(self, db: &DatabaseConnection) -> ModelResult<()> {
        Entity::delete_by_id(self.id).exec(db).await?;
        Ok(())
    }
}

/// Addresses are compared without their case, which no mail service minds.
fn tidy(email: &str) -> String {
    email.trim().to_lowercase()
}

fn stamped() -> ActiveModel {
    let now = Utc::now().into();
    ActiveModel { created_at: Set(now), updated_at: Set(now), ..Default::default() }
}
