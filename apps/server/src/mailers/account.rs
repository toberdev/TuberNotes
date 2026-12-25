#![allow(non_upper_case_globals)]

use loco_rs::prelude::*;

use crate::data::settings::Settings;

static reset: Dir<'_> = include_dir!("src/mailers/account/reset");

pub struct AccountMailer;
impl Mailer for AccountMailer {}

impl AccountMailer {
    /// # Errors
    /// When the message can't be handed on.
    pub async fn send_reset(ctx: &AppContext, email: &str, token: &str) -> Result<()> {
        Self::mail_template(
            ctx,
            &reset,
            mailer::Args {
                to: email.to_owned(),
                locals: serde_json::json!({ "link": format!("{}/reset/{token}", Settings::of(ctx)?.address) }),
                ..Default::default()
            },
        )
        .await
    }
}
