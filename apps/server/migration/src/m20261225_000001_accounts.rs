use sea_orm_migration::prelude::*;

#[derive(DeriveMigrationName)]
pub struct Migration;

/// Written as SQL because what matters here is what the schema helpers don't
/// say: what goes with an account when it is deleted, that one iPad can't be on
/// an account twice, and that letters are listed in the order of their bytes.
const UP: &[&str] = &[
    "CREATE TABLE users (
        id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        pid TEXT NOT NULL UNIQUE,
        email TEXT NOT NULL UNIQUE,
        password TEXT NOT NULL,
        reset_hash TEXT UNIQUE,
        reset_sent_at TIMESTAMPTZ,
        created_at TIMESTAMPTZ NOT NULL,
        updated_at TIMESTAMPTZ NOT NULL
    )",
    "CREATE TABLE invites (
        id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        code_hash TEXT NOT NULL UNIQUE,
        created_at TIMESTAMPTZ NOT NULL,
        updated_at TIMESTAMPTZ NOT NULL
    )",
    "CREATE TABLE devices (
        id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        key TEXT NOT NULL,
        name TEXT NOT NULL,
        address TEXT,
        token_hash TEXT NOT NULL UNIQUE,
        seen_at TIMESTAMPTZ NOT NULL,
        created_at TIMESTAMPTZ NOT NULL,
        updated_at TIMESTAMPTZ NOT NULL,
        UNIQUE (user_id, key)
    )",
    "CREATE INDEX devices_key ON devices(key)",
    "CREATE TABLE letters (
        id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        device_id BIGINT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
        folder TEXT NOT NULL,
        name TEXT COLLATE \"C\" NOT NULL,
        tag TEXT NOT NULL,
        size BIGINT NOT NULL,
        bytes BYTEA NOT NULL,
        put_at BIGINT NOT NULL,
        UNIQUE (user_id, folder, name)
    )",
    "CREATE INDEX letters_put_at ON letters(put_at)",
];

#[async_trait::async_trait]
impl MigrationTrait for Migration {
    async fn up(&self, m: &SchemaManager) -> Result<(), DbErr> {
        for statement in UP {
            m.get_connection().execute_unprepared(statement).await?;
        }
        Ok(())
    }

    async fn down(&self, m: &SchemaManager) -> Result<(), DbErr> {
        for table in ["letters", "devices", "invites", "users"] {
            m.get_connection().execute_unprepared(&format!("DROP TABLE {table}")).await?;
        }
        Ok(())
    }
}
