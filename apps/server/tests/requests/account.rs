use loco_rs::testing::prelude::*;
use serde_json::json;
use serial_test::serial;
use tubernotes_server::{
    app::App,
    models::{devices, invites, letters, users},
};

use super::{PASSWORD, bearer, ipad, key, person};
use loco_rs::prelude::*;

#[tokio::test]
#[serial]
async fn an_invitation_makes_one_account() {
    request::<App, _, _>(|request, ctx| async move {
        let invite = invites::Model::make(&ctx.db).await.unwrap();
        let form = |email: &str| json!({ "email": email, "password": PASSWORD, "invite": invite });

        let first = request.post("/api/site/account").json(&form("Ana@Example.com ")).await;
        assert_eq!(first.status_code(), 200, "{}", first.text());
        let second = request.post("/api/site/account").json(&form("ben@example.com")).await;
        assert_eq!(second.status_code(), 422);
        assert_eq!(second.json::<serde_json::Value>()["field"], "invite");
        assert_eq!(users::Entity::find().count(&ctx.db).await.unwrap(), 1);
        assert!(users::Model::sign_in(&ctx.db, "ana@example.com", PASSWORD).await.unwrap().is_some());
    })
    .await;
}

#[tokio::test]
#[serial]
async fn a_refused_sign_up_keeps_the_invitation() {
    request::<App, _, _>(|_request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        let invite = invites::Model::make(&ctx.db).await.unwrap();
        let up = |email: &'static str, password: &'static str| {
            let (db, invite) = (ctx.db.clone(), invite.clone());
            async move { users::Model::sign_up(&db, email, password, &invite).await.unwrap() }
        };
        assert_eq!(up("ANA@example.com", PASSWORD).await.unwrap_err(), users::Refusal::Taken);
        assert_eq!(up("not an address", PASSWORD).await.unwrap_err(), users::Refusal::Email);
        assert_eq!(up("ben@example.com", "short").await.unwrap_err(), users::Refusal::Password);
        assert!(up("ben@example.com", PASSWORD).await.is_ok());
    })
    .await;
}

#[tokio::test]
#[serial]
async fn the_account_needs_a_sign_in() {
    let browser = RequestConfigBuilder::new().save_cookies(true).build();
    request_with_config::<App, _, _>(browser, |request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        assert_eq!(request.get("/api/site/account").await.status_code(), 401);
        assert!(request.get("/api/site").await.json::<serde_json::Value>()["email"].is_null());

        let wrong =
            request.post("/api/site/session").json(&json!({ "email": "ana@example.com", "password": "wrong" })).await;
        assert_eq!(wrong.status_code(), 422);
        let right =
            request.post("/api/site/session").json(&json!({ "email": "ana@example.com", "password": PASSWORD })).await;
        assert_eq!(right.status_code(), 200);
        for path in ["/api/site", "/api/site/account"] {
            assert_eq!(request.get(path).await.json::<serde_json::Value>()["email"], "ana@example.com");
        }
        assert_eq!(request.delete("/api/site/session").await.status_code(), 200);
        assert_eq!(request.get("/api/site/account").await.status_code(), 401);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn guessing_is_slowed_down() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        let guess = json!({ "email": "ana@example.com", "password": "a guess", "key": key(1), "name": "iPad" });
        for _ in 0..10 {
            assert_eq!(request.post("/api/devices").json(&guess).await.status_code(), 401);
        }
        assert_eq!(request.post("/api/devices").json(&guess).await.status_code(), 429);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn another_sites_request_is_refused() {
    request::<App, _, _>(|request, ctx| async move {
        let ana = person(&ctx, "ana@example.com").await;
        let mut request = request;
        sign_in(&mut request, &ctx, ana.pid).await.unwrap();
        let answer = request
            .post("/api/site/account/delete")
            .add_header("sec-fetch-site", "cross-site")
            .json(&json!({ "password": PASSWORD }))
            .await;
        assert_eq!(answer.status_code(), 403);
        assert_eq!(users::Entity::find().count(&ctx.db).await.unwrap(), 1);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn a_new_password_signs_every_ipad_out() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        let token = ipad(&request, "ana@example.com", 1).await;

        assert_eq!(
            request.post("/api/site/forgot").json(&json!({ "email": "ana@example.com" })).await.status_code(),
            200
        );
        assert_eq!(
            request.post("/api/site/forgot").json(&json!({ "email": "nobody@example.com" })).await.status_code(),
            200
        );
        let sent = ctx.mailer.as_ref().unwrap().deliveries();
        assert_eq!(sent.count, 1);
        // The words are folded at 76 letters with an = at each fold.
        let mail = sent.messages[0].replace("=\r\n", "");
        let link =
            mail.split("/reset/").nth(1).unwrap().chars().take_while(char::is_ascii_alphanumeric).collect::<String>();
        assert_eq!(link.len(), 32, "{mail}");

        let path = format!("/api/site/reset/{link}");
        assert_eq!(request.post(&path).json(&json!({ "password": "short" })).await.status_code(), 422);
        assert_eq!(request.post(&path).json(&json!({ "password": "another long one" })).await.status_code(), 200);
        assert_eq!(request.post(&path).json(&json!({ "password": "a third long one" })).await.status_code(), 422);

        let (name, value) = bearer(&token);
        assert_eq!(request.get("/api/account").add_header(name, value).await.status_code(), 401);
        assert!(users::Model::sign_in(&ctx.db, "ana@example.com", PASSWORD).await.unwrap().is_none());
        assert!(users::Model::sign_in(&ctx.db, "ana@example.com", "another long one").await.unwrap().is_some());
    })
    .await;
}

#[tokio::test]
#[serial]
async fn a_deleted_account_leaves_nothing() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        person(&ctx, "ben@example.com").await;
        let token = ipad(&request, "ana@example.com", 1).await;
        ipad(&request, "ben@example.com", 2).await;
        let (name, value) = bearer(&token);
        let path = "/api/mailbox/Devices/4A1D2C6E-6E0F-4E53-9A3C-0D8C5B1E7F10";
        let put = request.put(path).add_header(name.clone(), value.clone()).bytes(vec![1u8, 2].into()).await;
        assert_eq!(put.status_code(), 204);

        let go = |password: &str| {
            request
                .post("/api/account/delete")
                .add_header(name.clone(), value.clone())
                .json(&json!({ "password": password }))
        };
        assert_eq!(go("wrong").await.status_code(), 403);
        assert_eq!(go(PASSWORD).await.status_code(), 200);

        assert_eq!(users::Entity::find().count(&ctx.db).await.unwrap(), 1);
        assert_eq!(devices::Entity::find().count(&ctx.db).await.unwrap(), 1);
        assert_eq!(letters::Entity::find().count(&ctx.db).await.unwrap(), 0);
    })
    .await;
}
