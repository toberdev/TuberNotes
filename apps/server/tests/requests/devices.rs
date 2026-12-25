use loco_rs::testing::prelude::*;
use serde_json::{Value, json};
use serial_test::serial;
use tubernotes_server::app::App;

use super::{PASSWORD, bearer, ipad, key, person};

#[tokio::test]
#[serial]
async fn ipads_of_one_person_find_each_other() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        person(&ctx, "ben@example.com").await;
        let one = ipad(&request, "ana@example.com", 1).await;
        let two = ipad(&request, "ana@example.com", 2).await;
        ipad(&request, "ben@example.com", 3).await;

        let (name, value) = bearer(&one);
        let hello = json!({ "name": "Kitchen", "address": "{\"id\":\"x\"}" });
        assert_eq!(request.put("/api/device").add_header(name, value).json(&hello).await.status_code(), 200);

        let (name, value) = bearer(&two);
        let account: Value = request.get("/api/account").add_header(name, value).await.json();
        let devices = account["devices"].as_array().unwrap();
        assert_eq!(devices.len(), 2, "and none of Ben's");
        assert_eq!(devices[0]["key"], key(1));
        assert_eq!(devices[0]["name"], "Kitchen");
        assert_eq!(devices[0]["address"], "{\"id\":\"x\"}");
        assert_eq!(account["relay"], "http://localhost:3340");
        assert!(!account.to_string().contains("token"));
    })
    .await;
}

#[tokio::test]
#[serial]
async fn an_ipad_signs_in_again_as_itself() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        let old = ipad(&request, "ana@example.com", 1).await;
        let new = ipad(&request, "ana@example.com", 1).await;
        let (name, value) = bearer(&old);
        assert_eq!(request.get("/api/account").add_header(name, value).await.status_code(), 401);
        let (name, value) = bearer(&new);
        let account: Value = request.get("/api/account").add_header(name, value).await.json();
        assert_eq!(account["devices"].as_array().unwrap().len(), 1);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn an_ipad_is_removed_by_its_owner_alone() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        person(&ctx, "ben@example.com").await;
        let ana = ipad(&request, "ana@example.com", 1).await;
        let lost = ipad(&request, "ana@example.com", 2).await;
        let ben = ipad(&request, "ben@example.com", 3).await;
        let path = format!("/api/devices/{}", key(2));

        let (name, value) = bearer(&ben);
        request.delete(&path).add_header(name, value).await;
        let (name, value) = bearer(&lost);
        assert_eq!(request.get("/api/account").add_header(name, value).await.status_code(), 200);

        let (name, value) = bearer(&ana);
        request.delete(&path).add_header(name, value).await;
        let (name, value) = bearer(&lost);
        assert_eq!(request.get("/api/account").add_header(name, value).await.status_code(), 401);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn an_account_has_ten_ipads_at_most() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        for n in 1..=10 {
            ipad(&request, "ana@example.com", n).await;
        }
        let body =
            |key: String| json!({ "email": "ana@example.com", "password": PASSWORD, "key": key, "name": "iPad" });
        assert_eq!(request.post("/api/devices").json(&body(key(11))).await.status_code(), 409);
        assert_eq!(request.post("/api/devices").json(&body("nonsense".into())).await.status_code(), 400);
        assert_eq!(request.post("/api/devices").json(&body(key(1))).await.status_code(), 200);
    })
    .await;
}
