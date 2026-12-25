use loco_rs::prelude::*;
use serde::Deserialize;

/// What `settings:` in `config/<env>.yaml` holds.
#[derive(Debug, Clone, Deserialize)]
pub struct Settings {
    /// Where the site is, as a person's browser has it, with no slash at the
    /// end. The framework's own puts the port behind it, which is wrong with a
    /// proxy in front.
    pub address: String,
    /// The relay's address, given to every iPad.
    pub relay_url: String,
    /// What the relay proves itself with when it asks whose key it has.
    pub relay_secret: String,
    /// Where a person can write to whoever runs this.
    pub contact: String,
    /// The app's page on the App Store, or empty until it has one.
    pub app_store: String,
}

impl Settings {
    /// # Errors
    /// When a setting is missing or empty.
    pub fn read(ctx: &AppContext) -> Result<Self> {
        let settings: Self = ctx.config.settings()?;
        for (name, value) in [
            ("address", &settings.address),
            ("relay_url", &settings.relay_url),
            ("relay_secret", &settings.relay_secret),
            ("contact", &settings.contact),
        ] {
            if value.is_empty() {
                return Err(Error::string(&format!("settings.{name} is empty")));
            }
        }
        Ok(settings)
    }

    /// # Errors
    /// Never, once the app has booted.
    pub fn of(ctx: &AppContext) -> Result<Self> {
        ctx.shared_store.get::<Self>().ok_or_else(|| Error::string("the settings were not read"))
    }
}
