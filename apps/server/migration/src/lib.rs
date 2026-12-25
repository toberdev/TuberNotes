pub use sea_orm_migration::prelude::*;

mod m20261225_000001_accounts;

pub struct Migrator;

#[async_trait::async_trait]
impl MigratorTrait for Migrator {
    fn migrations() -> Vec<Box<dyn MigrationTrait>> {
        vec![
            Box::new(m20261225_000001_accounts::Migration),
            // inject-above (do not remove this comment)
        ]
    }
}
