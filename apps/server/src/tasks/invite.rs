use loco_rs::prelude::*;

use crate::{data::settings::Settings, models::invites};

pub struct Invite;

#[async_trait]
impl Task for Invite {
    fn task(&self) -> TaskInfo {
        TaskInfo {
            name: "invite".to_string(),
            detail: "Make an invitation and print the address to send. It is good for one account.".to_string(),
        }
    }

    async fn run(&self, ctx: &AppContext, _vars: &task::Vars) -> Result<()> {
        let code = invites::Model::make(&ctx.db).await?;
        println!("{}/sign-up?invite={code}", Settings::read(ctx)?.address);
        Ok(())
    }
}
