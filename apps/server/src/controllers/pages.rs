use loco_rs::prelude::*;

use crate::{data::settings::Settings, models::users};

/// Draws a page that anybody can read, signed in or not.
fn draw(v: &TeraView, ctx: &AppContext, user: Option<&users::Model>, page: &str) -> Result<Response> {
    let settings = Settings::of(ctx)?;
    let data = data!({
        "signed_in": user.is_some(),
        "app_store": settings.app_store,
        "contact": settings.contact,
    });
    format::render().view(v, page, data)
}

#[debug_handler]
async fn home(
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
) -> Result<Response> {
    draw(&v, &ctx, user.as_ref(), "home.html")
}

#[debug_handler]
async fn move_from_goodnotes(
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
) -> Result<Response> {
    draw(&v, &ctx, user.as_ref(), "move-from-goodnotes.html")
}

#[debug_handler]
async fn privacy(
    MaybeCurrentUser(user): MaybeCurrentUser<users::Model>,
    State(ctx): State<AppContext>,
    ViewEngine(v): ViewEngine<TeraView>,
) -> Result<Response> {
    draw(&v, &ctx, user.as_ref(), "privacy.html")
}

pub fn routes() -> Routes {
    Routes::new()
        .add("/", get(home))
        .add("/move-from-goodnotes", get(move_from_goodnotes))
        .add("/privacy", get(privacy))
}
