//! What the site says to the server, in JSON. The app has its own way in,
//! `devices.rs`, with a token in place of a session.

use axum::http::StatusCode;
use chrono::Utc;
use loco_rs::{auth::session_store::sign_out_everywhere, prelude::*};
use serde::{Deserialize, Serialize};

use super::devices::who;
use crate::{
    data::{attempts::Attempts, settings::Settings},
    mailers::account::AccountMailer,
    models::{
        devices, letters,
        users::{self, Refusal},
    },
};

const WAIT: &str = "Too many tries. Wait 15 minutes and try again.";

#[derive(Debug, Deserialize)]
struct SignIn {
    email: String,
    password: String,
}

#[derive(Debug, Deserialize)]
struct SignUp {
    email: String,
    password: String,
    invite: String,
}

#[derive(Debug, Deserialize)]
struct Forgot {
    email: String,
}

#[derive(Debug, Deserialize)]
struct Password {
    password: String,
}

#[derive(Debug, Deserialize)]
struct Change {
    current: String,
    password: String,
}

/// What every page is drawn with.
#[derive(Debug, Serialize)]
struct Site {
    email: Option<String>,
    app_store: String,
    contact: String,
}

#[derive(Debug, Serialize)]
struct Account {
    email: String,
    devices: Vec<Device>,
    most: u64,
    /// Whether anything waits for an iPad that's closed.
    waiting: bool,
}

#[derive(Debug, Serialize)]
struct Device {
    key: String,
    name: String,
    /// Seconds since it last said it was awake.
    since: i64,
}

fn attempts(ctx: &AppContext) -> Attempts {
    ctx.shared_store.get::<Attempts>().unwrap_or_default()
}

/// What was wrong, in words for a person, and the field it was wrong in.
fn refuse(field: &str, message: &str) -> Result<Response> {
    let status = if message == WAIT { StatusCode::TOO_MANY_REQUESTS } else { StatusCode::UNPROCESSABLE_ENTITY };
    format::render().status(status).json(serde_json::json!({ "field": field, "message": message }))
}

#[debug_handler]
async fn site(
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    State(ctx): State<AppContext>,
) -> Result<Response> {
    let settings = Settings::of(&ctx)?;
    format::json(Site { email: user.map(|user| user.email), app_store: settings.app_store, contact: settings.contact })
}

#[debug_handler]
async fn sign_in(
    ip: RemoteIP,
    session: Session,
    State(ctx): State<AppContext>,
    Json(form): Json<SignIn>,
) -> Result<Response> {
    let who = who(&ip, &form.email);
    if !attempts(&ctx).allow(&who) {
        return refuse("password", WAIT);
    }
    let Some(user) = users::Model::sign_in(&ctx.db, &form.email, &form.password).await? else {
        return refuse("password", "That email address and password don’t match an account.");
    };
    attempts(&ctx).clear(&who);
    Ok((session.renew().set_user_id(&user.pid), format::empty()?).into_response())
}

#[debug_handler]
async fn sign_out(session: Session, State(_ctx): State<AppContext>) -> Result<Response> {
    Ok((session.clear(), format::empty()?).into_response())
}

#[debug_handler]
async fn sign_up(
    ip: RemoteIP,
    session: Session,
    State(ctx): State<AppContext>,
    Json(form): Json<SignUp>,
) -> Result<Response> {
    if !attempts(&ctx).allow(&format!("{ip} sign-up")) {
        return refuse("invite", WAIT);
    }
    match users::Model::sign_up(&ctx.db, &form.email, &form.password, &form.invite).await? {
        Ok(user) => Ok((session.renew().set_user_id(&user.pid), format::empty()?).into_response()),
        Err(refusal) => refuse(refusal.field(), refusal.words()),
    }
}

#[debug_handler]
async fn account(CurrentUser(user): CurrentUser<users::Model>, State(ctx): State<AppContext>) -> Result<Response> {
    let now = Utc::now();
    let devices = devices::Model::all(&ctx.db, user.id).await?;
    format::json(Account {
        waiting: letters::Model::waiting(&ctx.db, user.id).await? > 0,
        email: user.email,
        most: devices::MOST,
        devices: devices
            .into_iter()
            .map(|d| Device {
                since: (now - d.seen_at.with_timezone(&Utc)).num_seconds().max(0),
                key: d.key,
                name: d.name,
            })
            .collect(),
    })
}

#[debug_handler]
async fn remove_device(
    CurrentUser(user): CurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    Path(key): Path<String>,
) -> Result<Response> {
    devices::Model::remove(&ctx.db, user.id, &key).await?;
    format::empty()
}

/// A new password signs everyone out, iPads among them: whoever knew the old
/// one may have put one of theirs on the account.
async fn change(ctx: &AppContext, user: users::Model, password: &str) -> Result<()> {
    let user = user.set_password(&ctx.db, password).await?;
    devices::Model::remove_all(&ctx.db, user.id).await?;
    sign_out_everywhere(ctx, &user.pid).await?;
    Ok(())
}

#[debug_handler]
async fn change_password(
    ip: RemoteIP,
    session: Session,
    CurrentUser(user): CurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    Json(form): Json<Change>,
) -> Result<Response> {
    if !attempts(&ctx).allow(&who(&ip, &user.email)) {
        return refuse("current", WAIT);
    }
    if !user.has_password(&form.current) {
        return refuse("current", "That isn’t your current password.");
    }
    if !users::is_password(&form.password) {
        return refuse("password", Refusal::Password.words());
    }
    change(&ctx, user, &form.password).await?;
    Ok((session.clear(), format::empty()?).into_response())
}

/// The account and everything of it here, sessions too.
pub(super) async fn forget(ctx: &AppContext, user: users::Model) -> Result<()> {
    let pid = user.pid.clone();
    user.remove(&ctx.db).await?;
    sign_out_everywhere(ctx, &pid).await?;
    Ok(())
}

#[debug_handler]
async fn delete_account(
    ip: RemoteIP,
    session: Session,
    CurrentUser(user): CurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    Json(form): Json<Password>,
) -> Result<Response> {
    if !attempts(&ctx).allow(&who(&ip, &user.email)) {
        return refuse("password", WAIT);
    }
    if !user.has_password(&form.password) {
        return refuse("password", "That isn’t your password.");
    }
    forget(&ctx, user).await?;
    Ok((session.clear(), format::empty()?).into_response())
}

#[debug_handler]
async fn forgot(ip: RemoteIP, State(ctx): State<AppContext>, Json(form): Json<Forgot>) -> Result<Response> {
    if !attempts(&ctx).allow(&format!("{ip} forgot")) {
        return refuse("email", WAIT);
    }
    // KNOWN DEFECT: the email is sent before the answer, so an address with an
    // account takes longer to answer than one without, which tells them apart.
    if let Some((user, token)) = users::Model::begin_reset(&ctx.db, &form.email).await? {
        AccountMailer::send_reset(&ctx, &user.email, &token).await?;
    }
    // The same whether or not there is an account.
    format::empty()
}

#[debug_handler]
async fn reset(
    State(ctx): State<AppContext>,
    Path(token): Path<String>,
    Json(form): Json<Password>,
) -> Result<Response> {
    if !users::is_password(&form.password) {
        return refuse("password", Refusal::Password.words());
    }
    let Some(user) = users::Model::find_by_reset(&ctx.db, &token).await? else {
        return refuse("password", "That link has been used or is too old. Ask for another.");
    };
    change(&ctx, user, &form.password).await?;
    format::empty()
}

pub fn routes() -> Routes {
    Routes::new()
        .prefix("/api/site")
        .add("/", get(site))
        .add("/session", post(sign_in))
        .add("/session", delete(sign_out))
        .add("/account", post(sign_up))
        .add("/account", get(account))
        .add("/account/password", put(change_password))
        .add("/account/delete", post(delete_account))
        .add("/account/devices/{key}", delete(remove_device))
        .add("/forgot", post(forgot))
        .add("/reset/{token}", post(reset))
}
