use axum::{extract::FromRequestParts, http::request::Parts};
use loco_rs::prelude::*;

use crate::models::devices;

/// The iPad a request is from, by the token it was given as it signed in.
pub struct Caller(pub devices::Model);

impl FromRequestParts<AppContext> for Caller {
    type Rejection = Error;

    async fn from_request_parts(parts: &mut Parts, ctx: &AppContext) -> Result<Self, Error> {
        let token = parts
            .headers
            .get(axum::http::header::AUTHORIZATION)
            .and_then(|value| value.to_str().ok())
            .and_then(|value| value.strip_prefix("Bearer "));
        let Some(token) = token else { return unauthorized("sign in") };
        match devices::Model::find_by_token(&ctx.db, token).await? {
            Some(device) => Ok(Self(device)),
            None => unauthorized("sign in"),
        }
    }
}
