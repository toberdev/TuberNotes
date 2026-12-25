//! The pages, which `web/` builds. The ones anybody may read are whole before
//! any script runs. The rest are one empty page that the script fills.

use axum::{http::header::CACHE_CONTROL, response::Html};
use loco_rs::prelude::*;

const BUILT: &str = "web/dist";

async fn page(name: &str) -> Result<Response> {
    let html = tokio::fs::read_to_string(format!("{BUILT}/{name}.html")).await.map_err(Error::wrap)?;
    // Each build names its scripts anew, so an old page asks for ones that are gone.
    Ok(([(CACHE_CONTROL, "no-cache")], Html(html)).into_response())
}

pub fn routes() -> Routes {
    let mut routes = Routes::new()
        .add("/", get(|| page("index")))
        .add("/move-from-goodnotes", get(|| page("move-from-goodnotes")))
        .add("/privacy", get(|| page("privacy")));
    for path in ["/sign-in", "/sign-up", "/forgot", "/reset/{token}", "/account", "/account/settings"] {
        routes = routes.add(path, get(|| page("app")));
    }
    routes
}
