mod account;
mod devices;
mod mailbox;
mod pages;
mod relay;

use axum::http::HeaderName;
use axum_test::TestServer;
use loco_rs::app::AppContext;
use tubernotes_server::models::{invites, users};

pub const PASSWORD: &str = "a long enough one";

/// An account, by the door everyone uses.
pub async fn person(ctx: &AppContext, email: &str) -> users::Model {
    let invite = invites::Model::make(&ctx.db).await.unwrap();
    users::Model::sign_up(&ctx.db, email, PASSWORD, &invite).await.unwrap().unwrap()
}

pub fn key(n: u8) -> String {
    format!("{n:02x}").repeat(32)
}

/// Signs iPad `n` in, and answers its token.
pub async fn ipad(request: &TestServer, email: &str, n: u8) -> String {
    let answer = request
        .post("/api/devices")
        .json(&serde_json::json!({ "email": email, "password": PASSWORD, "key": key(n), "name": format!("iPad {n}") }))
        .await;
    assert_eq!(answer.status_code(), 200, "{}", answer.text());
    answer.json::<serde_json::Value>()["token"].as_str().unwrap().to_owned()
}

pub fn bearer(token: &str) -> (HeaderName, String) {
    (axum::http::header::AUTHORIZATION, format!("Bearer {token}"))
}
