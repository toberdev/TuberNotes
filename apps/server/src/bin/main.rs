use loco_rs::cli;
use migration::Migrator;
use tubernotes_server::app::App;

#[tokio::main]
async fn main() -> loco_rs::Result<()> {
    cli::main::<App, Migrator>().await
}
