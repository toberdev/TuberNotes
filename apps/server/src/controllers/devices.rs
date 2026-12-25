//! What the app says to the server, in JSON.

use axum::http::StatusCode;
use chrono::Utc;
use loco_rs::prelude::*;
use serde::{Deserialize, Serialize};

use super::caller::Caller;
use crate::{
    data::{attempts::Attempts, secret, settings::Settings},
    models::{devices, letters, users},
};

#[derive(Debug, Deserialize)]
struct SignIn {
    email: String,
    password: String,
    key: String,
    name: String,
}

#[derive(Debug, Serialize)]
struct SignedIn {
    token: String,
}

#[derive(Debug, Deserialize)]
struct Greeting {
    name: String,
    address: String,
}

#[derive(Debug, Deserialize)]
struct Farewell {
    password: String,
}

#[derive(Debug, Serialize)]
struct Device {
    key: String,
    name: String,
    address: Option<String>,
    /// Seconds since it last said it was awake.
    since: i64,
}

#[derive(Debug, Serialize)]
struct Account {
    email: String,
    relay: String,
    devices: Vec<Device>,
    waiting: i64,
    room: i64,
}

fn busy() -> Result<Response> {
    format::render().status(StatusCode::TOO_MANY_REQUESTS).header("retry-after", "900").json(serde_json::json!({}))
}

#[debug_handler]
async fn sign_in(ip: RemoteIP, State(ctx): State<AppContext>, Json(params): Json<SignIn>) -> Result<Response> {
    let attempts = ctx.shared_store.get::<Attempts>().unwrap_or_default();
    let who = who(&ip, &params.email);
    if !attempts.allow(&who) {
        return busy();
    }
    let name = devices::tidy(&params.name);
    let (true, Some(name)) = (devices::is_key(&params.key), name) else { return bad_request("not an iPad") };
    let Some(user) = users::Model::sign_in(&ctx.db, &params.email, &params.password).await? else {
        return unauthorized("that email address and password don't match an account");
    };
    attempts.clear(&who);
    match devices::Model::sign_in(&ctx.db, user.id, &params.key, &name).await? {
        Some(token) => format::json(SignedIn { token }),
        None => format::render().status(StatusCode::CONFLICT).json(serde_json::json!({ "most": devices::MOST })),
    }
}

/// Who a try counts against: an address and an account together, so nobody
/// can keep another person out from somewhere else. The address is hashed,
/// because what is counted stays in memory and a person can send megabytes.
pub(super) fn who(ip: &RemoteIP, email: &str) -> String {
    format!("{ip} {}", secret::hash(&email.trim().to_lowercase()))
}

#[debug_handler]
async fn account(Caller(device): Caller, State(ctx): State<AppContext>) -> Result<Response> {
    let Some(user) = users::Entity::find_by_id(device.user_id).one(&ctx.db).await? else {
        return unauthorized("sign in");
    };
    let now = Utc::now();
    let devices = devices::Model::all(&ctx.db, user.id).await?;
    format::json(Account {
        email: user.email,
        relay: Settings::of(&ctx)?.relay_url,
        waiting: letters::Model::waiting(&ctx.db, user.id).await?,
        room: letters::MOST_WAITING,
        devices: devices
            .into_iter()
            .map(|d| Device {
                since: (now - d.seen_at.with_timezone(&Utc)).num_seconds().max(0),
                key: d.key,
                name: d.name,
                address: d.address,
            })
            .collect(),
    })
}

#[debug_handler]
async fn greet(
    Caller(device): Caller,
    State(ctx): State<AppContext>,
    Json(params): Json<Greeting>,
) -> Result<Response> {
    letters::Model::sweep(&ctx.db).await?;
    if device.greet(&ctx.db, &params.name, &params.address).await? {
        format::empty()
    } else {
        bad_request("not an iPad")
    }
}

#[debug_handler]
async fn remove(Caller(device): Caller, State(ctx): State<AppContext>, Path(key): Path<String>) -> Result<Response> {
    // One that isn't there is gone, which is what was asked.
    devices::Model::remove(&ctx.db, device.user_id, &key).await?;
    format::empty()
}

/// The password again: an iPad left lying open is signed in too.
#[debug_handler]
async fn delete_account(
    ip: RemoteIP,
    Caller(device): Caller,
    State(ctx): State<AppContext>,
    Json(params): Json<Farewell>,
) -> Result<Response> {
    let Some(user) = users::Entity::find_by_id(device.user_id).one(&ctx.db).await? else {
        return unauthorized("sign in");
    };
    let attempts = ctx.shared_store.get::<Attempts>().unwrap_or_default();
    if !attempts.allow(&who(&ip, &user.email)) {
        return busy();
    }
    if !user.has_password(&params.password) {
        return format::render().status(StatusCode::FORBIDDEN).json(serde_json::json!({}));
    }
    super::account::forget(&ctx, user).await?;
    format::empty()
}

pub fn routes() -> Routes {
    Routes::new()
        .prefix("/api")
        .add("/devices", post(sign_in))
        .add("/devices/{key}", delete(remove))
        .add("/device", put(greet))
        .add("/account", get(account))
        .add("/account/delete", post(delete_account))
}
