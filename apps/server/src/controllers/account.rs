//! The account, in a browser.

use axum::http::StatusCode;
use chrono::Utc;
use loco_rs::{
    auth::session_store::sign_out_everywhere, controller::views::helpers::distance_of_time_in_words, prelude::*,
};
use serde::{Deserialize, Serialize};

use super::devices::who;
use crate::{
    data::attempts::Attempts,
    mailers::account::AccountMailer,
    models::{
        devices, letters,
        users::{self, Refusal},
    },
};

const WAIT: &str = "Too many tries. Wait 15 minutes and try again.";

#[derive(Debug, Deserialize)]
struct SignInForm {
    email: String,
    password: String,
}

#[derive(Debug, Deserialize)]
struct SignUpForm {
    email: String,
    password: String,
    invite: String,
}

#[derive(Debug, Default, Deserialize)]
struct Invited {
    #[serde(default)]
    invite: String,
}

#[derive(Debug, Deserialize)]
struct EmailForm {
    email: String,
}

#[derive(Debug, Deserialize)]
struct PasswordForm {
    password: String,
}

#[derive(Debug, Deserialize)]
struct ChangeForm {
    current: String,
    password: String,
}

#[derive(Debug, Serialize)]
struct Row {
    key: String,
    name: String,
    seen: String,
}

fn attempts(ctx: &AppContext) -> Attempts {
    ctx.shared_store.get::<Attempts>().unwrap_or_default()
}

/// The page again, with what was wrong and what was typed but for a password.
fn again(v: &TeraView, page: &str, problem: &str, email: &str, invite: &str) -> Result<Response> {
    format::render().status(StatusCode::UNPROCESSABLE_ENTITY).view(
        v,
        page,
        data!({ "problem": problem, "email": email, "invite": invite }),
    )
}

#[debug_handler]
async fn sign_in_page(ViewEngine(v): ViewEngine<TeraView>) -> Result<Response> {
    format::render().view(&v, "sign-in.html", data!({}))
}

#[debug_handler]
async fn sign_in(
    ip: RemoteIP,
    session: Session,
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    Form(form): Form<SignInForm>,
) -> Result<Response> {
    let who = who(&ip, &form.email);
    if !attempts(&ctx).allow(&who) {
        return again(&v, "sign-in.html", WAIT, &form.email, "");
    }
    let Some(user) = users::Model::sign_in(&ctx.db, &form.email, &form.password).await? else {
        return again(&v, "sign-in.html", "That email address and password don't match an account.", &form.email, "");
    };
    attempts(&ctx).clear(&who);
    Ok((session.renew().set_user_id(&user.pid), format::redirect("/account")?).into_response())
}

#[debug_handler]
async fn sign_out(session: Session, State(_ctx): State<AppContext>) -> Result<Response> {
    Ok((session.clear(), format::redirect("/")?).into_response())
}

#[debug_handler]
async fn sign_up_page(ViewEngine(v): ViewEngine<TeraView>, Query(invited): Query<Invited>) -> Result<Response> {
    format::render().view(&v, "sign-up.html", data!({ "invite": invited.invite }))
}

#[debug_handler]
async fn sign_up(
    ip: RemoteIP,
    session: Session,
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    Form(form): Form<SignUpForm>,
) -> Result<Response> {
    if !attempts(&ctx).allow(&format!("{ip} sign-up")) {
        return again(&v, "sign-up.html", WAIT, &form.email, &form.invite);
    }
    match users::Model::sign_up(&ctx.db, &form.email, &form.password, &form.invite).await? {
        Ok(user) => Ok((session.renew().set_user_id(&user.pid), format::redirect("/account")?).into_response()),
        Err(refusal) => again(&v, "sign-up.html", refusal.words(), &form.email, &form.invite),
    }
}

async fn show(
    ctx: &AppContext,
    v: &TeraView,
    user: &users::Model,
    status: StatusCode,
    problem: &str,
) -> Result<Response> {
    let now = Utc::now();
    let rows: Vec<_> = devices::Model::all(&ctx.db, user.id)
        .await?
        .into_iter()
        .map(|d| Row {
            seen: distance_of_time_in_words(d.seen_at.with_timezone(&Utc), now, false),
            key: d.key,
            name: d.name,
        })
        .collect();
    let waiting = letters::Model::waiting(&ctx.db, user.id).await?;
    format::render().status(status).view(
        v,
        "account.html",
        data!({
            "signed_in": true,
            "email": user.email,
            "devices": rows,
            "waiting": waiting > 0,
            "problem": problem,
        }),
    )
}

#[debug_handler]
async fn account(
    CurrentUser(user): CurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
) -> Result<Response> {
    show(&ctx, &v, &user, StatusCode::OK, "").await
}

#[debug_handler]
async fn remove_device(
    CurrentUser(user): CurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    Path(key): Path<String>,
) -> Result<Response> {
    devices::Model::remove(&ctx.db, user.id, &key).await?;
    format::redirect("/account")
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
    ViewEngine(v): ViewEngine<TeraView>,
    Form(form): Form<ChangeForm>,
) -> Result<Response> {
    let no = StatusCode::UNPROCESSABLE_ENTITY;
    if !attempts(&ctx).allow(&who(&ip, &user.email)) {
        return show(&ctx, &v, &user, no, WAIT).await;
    }
    if !user.has_password(&form.current) {
        return show(&ctx, &v, &user, no, "That isn't your current password.").await;
    }
    if !users::is_password(&form.password) {
        return show(&ctx, &v, &user, no, Refusal::Password.words()).await;
    }
    change(&ctx, user, &form.password).await?;
    Ok((session.clear(), format::redirect("/sign-in")?).into_response())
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
    ViewEngine(v): ViewEngine<TeraView>,
    Form(form): Form<PasswordForm>,
) -> Result<Response> {
    let no = StatusCode::UNPROCESSABLE_ENTITY;
    if !attempts(&ctx).allow(&who(&ip, &user.email)) {
        return show(&ctx, &v, &user, no, WAIT).await;
    }
    if !user.has_password(&form.password) {
        return show(&ctx, &v, &user, no, "That isn't your password.").await;
    }
    forget(&ctx, user).await?;
    Ok((session.clear(), format::redirect("/")?).into_response())
}

#[debug_handler]
async fn forgot_page(ViewEngine(v): ViewEngine<TeraView>) -> Result<Response> {
    format::render().view(&v, "forgot.html", data!({}))
}

#[debug_handler]
async fn forgot(
    ip: RemoteIP,
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    Form(form): Form<EmailForm>,
) -> Result<Response> {
    if !attempts(&ctx).allow(&format!("{ip} forgot")) {
        return again(&v, "forgot.html", WAIT, &form.email, "");
    }
    // KNOWN DEFECT: the email is sent before the answer, so an address with an
    // account takes longer to answer than one without, which tells them apart.
    if let Some((user, token)) = users::Model::begin_reset(&ctx.db, &form.email).await? {
        AccountMailer::send_reset(&ctx, &user.email, &token).await?;
    }
    // The same whether or not there is an account.
    format::render().view(&v, "forgot.html", data!({ "sent": true }))
}

#[debug_handler]
async fn reset_page(ViewEngine(v): ViewEngine<TeraView>) -> Result<Response> {
    format::render().view(&v, "reset.html", data!({}))
}

#[debug_handler]
async fn reset(
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
    Path(token): Path<String>,
    Form(form): Form<PasswordForm>,
) -> Result<Response> {
    let problem = if !users::is_password(&form.password) {
        Refusal::Password.words()
    } else if let Some(user) = users::Model::find_by_reset(&ctx.db, &token).await? {
        change(&ctx, user, &form.password).await?;
        return format::redirect("/sign-in");
    } else {
        "That link has been used or is too old. Ask for another."
    };
    format::render().status(StatusCode::UNPROCESSABLE_ENTITY).view(&v, "reset.html", data!({ "problem": problem }))
}

pub fn routes() -> Routes {
    Routes::new()
        .add("/sign-in", get(sign_in_page))
        .add("/sign-in", post(sign_in))
        .add("/sign-out", post(sign_out))
        .add("/sign-up", get(sign_up_page))
        .add("/sign-up", post(sign_up))
        .add("/account", get(account))
        .add("/account/devices/{key}/remove", post(remove_device))
        .add("/account/password", post(change_password))
        .add("/account/delete", post(delete_account))
        .add("/forgot", get(forgot_page))
        .add("/forgot", post(forgot))
        .add("/reset/{token}", get(reset_page))
        .add("/reset/{token}", post(reset))
}
