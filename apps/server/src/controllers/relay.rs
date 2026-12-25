use axum::http::HeaderMap;
use loco_rs::prelude::*;

use crate::{
    data::{secret, settings::Settings},
    models::devices,
};

/// iroh's relay asks, of every key that connects, whether it may
/// (`access.http` in the relay's own configuration). `true` is yes, and
/// anything else is no.
#[debug_handler]
async fn may_connect(State(ctx): State<AppContext>, headers: HeaderMap) -> Result<Response> {
    let said = |name: &str| headers.get(name).and_then(|value| value.to_str().ok());
    let relay = Settings::of(&ctx)?.relay_secret;
    let is_relay = said("authorization")
        .and_then(|value| value.strip_prefix("Bearer "))
        // Hashed, so how long the comparison takes says nothing of the secret.
        .is_some_and(|given| secret::hash(given) == secret::hash(&relay));
    if !is_relay {
        return unauthorized("not the relay");
    }
    let is_known = match said("x-iroh-endpoint-id") {
        Some(key) if devices::is_key(key) => devices::Model::is_known(&ctx.db, key).await?,
        _ => false,
    };
    format::text(if is_known { "true" } else { "false" })
}

pub fn routes() -> Routes {
    Routes::new().add("/relay/may-connect", post(may_connect))
}
