//! Four requests, the four `CloudStorage` makes in the app: list a folder,
//! read a file, replace one, delete one.

use axum::{
    body::Bytes,
    http::{StatusCode, header},
};
use loco_rs::prelude::*;
use serde::{Deserialize, Serialize};

use super::caller::Caller;
use crate::models::letters::{self, Place, Put};

#[derive(Debug, Deserialize)]
struct Folder {
    folder: String,
}

#[derive(Debug, Serialize)]
struct File {
    name: String,
    tag: String,
}

fn place(path: &str) -> Result<Place> {
    Place::parse(path).ok_or_else(|| Error::BadRequest("not a path of the app's".to_owned()))
}

#[debug_handler]
async fn list(Caller(device): Caller, State(ctx): State<AppContext>, Query(params): Query<Folder>) -> Result<Response> {
    if !letters::is_folder(&params.folder) {
        return bad_request("not a folder of the app's");
    }
    let files = letters::Model::list(&ctx.db, device.user_id, &params.folder).await?;
    format::json(files.into_iter().map(|f| File { name: f.name, tag: f.tag }).collect::<Vec<_>>())
}

#[debug_handler]
async fn read(Caller(device): Caller, State(ctx): State<AppContext>, Path(path): Path<String>) -> Result<Response> {
    match letters::Model::find(&ctx.db, device.user_id, &place(&path)?).await? {
        Some(letter) => Ok(([(header::CONTENT_TYPE, "application/octet-stream")], letter.bytes).into_response()),
        None => not_found(),
    }
}

#[debug_handler]
async fn write(
    Caller(device): Caller,
    State(ctx): State<AppContext>,
    Path(path): Path<String>,
    bytes: Bytes,
) -> Result<Response> {
    let place = place(&path)?;
    if bytes.is_empty() {
        return bad_request("nothing in it");
    }
    if bytes.len() > letters::MOST_BYTES {
        return Ok(StatusCode::PAYLOAD_TOO_LARGE.into_response());
    }
    Ok(match letters::Model::put(&ctx.db, device.user_id, device.id, &place, bytes.into()).await? {
        Put::Kept => StatusCode::NO_CONTENT,
        Put::Refused => StatusCode::INSUFFICIENT_STORAGE,
    }
    .into_response())
}

#[debug_handler]
async fn take_away(
    Caller(device): Caller,
    State(ctx): State<AppContext>,
    Path(path): Path<String>,
) -> Result<Response> {
    letters::Model::take_away(&ctx.db, device.id, &place(&path)?).await?;
    Ok(StatusCode::NO_CONTENT.into_response())
}

pub fn routes() -> Routes {
    Routes::new()
        .prefix("/api/mailbox")
        .add("/", get(list))
        .add("/{*path}", get(read))
        .add("/{*path}", put(write))
        .add("/{*path}", delete(take_away))
}
