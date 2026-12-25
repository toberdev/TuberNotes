//! Letting a new iPad in. It reaches one that has the shared key, both show
//! six digits, and the person says on each that they match.
//!
//! The digits are made of both iPads' keys and a number from each. The new
//! iPad sends its number hidden and shows it only once it has the other's, so
//! neither can look for a number that makes the digits come out as it likes.
//! A site that gave out a key of its own would have to stand between the two,
//! and the digits would differ.

use std::time::Duration;

use iroh::endpoint::{Connection, RecvStream, SendStream};
use tokio::sync::oneshot;

use crate::{
    End, Fault, Key, Link, REACH, Shared, end, fault, hear, say,
    shared::{code, hidden, random},
};

pub(crate) const ALPN: &[u8] = b"tubernotes/join/1";

/// How long a person has to look at both screens.
const LOOK: Duration = Duration::from_secs(5 * 60);
const YES: [u8; 1] = [1];

/// This iPad, on its way in: the digits are on both screens. Dropped, it is
/// called off.
pub struct Joining {
    code: u32,
    connection: Connection,
    to: SendStream,
    from: RecvStream,
    is_done: bool,
}

/// A new iPad that wants the shared key. Dropped, it is turned away.
pub struct Newcomer {
    key: Key,
    code: u32,
    answer: oneshot::Sender<Shared>,
}

impl Newcomer {
    #[must_use]
    pub fn key(&self) -> Key {
        self.key
    }

    #[must_use]
    pub fn code(&self) -> u32 {
        self.code
    }

    /// The person says the digits match.
    pub fn let_in(self, shared: Shared) {
        // It may have given up, which `Host::joined` tells.
        let _ = self.answer.send(shared);
    }
}

impl Joining {
    /// The six digits, as a number below a million.
    #[must_use]
    pub fn code(&self) -> u32 {
        self.code
    }

    /// The person says the digits match. Waits for the same on the other iPad,
    /// and brings back the key.
    ///
    /// # Errors
    /// `Fault::Declined` when the other iPad says no, `Fault::Offline` when it
    /// went away or nobody answered.
    pub async fn confirm(mut self) -> Result<Shared, Fault> {
        let lost = |_| fault(&self.connection);
        say(&mut self.to, &YES).await.map_err(lost)?;
        let shared = hear(&mut self.from, LOOK).await.map_err(lost)?;
        say(&mut self.to, &YES).await.map_err(lost)?;
        let _ = self.to.finish();
        // The other one hangs up once it has heard. Whether it did or not,
        // this iPad has the key.
        let _ = tokio::time::timeout(REACH, self.connection.closed()).await;
        self.is_done = true;
        Ok(Shared::new(shared))
    }
}

impl Drop for Joining {
    fn drop(&mut self) {
        end(&self.connection, if self.is_done { End::Done } else { End::Declined });
    }
}

impl Link {
    /// Asks another iPad on the account to let this one in, and brings back
    /// the digits to show.
    ///
    /// # Errors
    /// `Fault::Offline` when TuberNotes isn't open on it, `Fault::Busy` when
    /// it is letting another in.
    pub async fn join(&self, key: Key) -> Result<Joining, Fault> {
        let connection = self.reach(key, ALPN).await?;
        let lost = |_| fault(&connection);
        let (mut to, mut from) = connection.open_bi().await.map_err(|_| fault(&connection))?;
        let number = random();
        say(&mut to, hidden(self.key(), key, &number).as_bytes()).await.map_err(lost)?;
        let theirs = hear(&mut from, REACH).await.map_err(lost)?;
        say(&mut to, &number).await.map_err(lost)?;
        let code = code(self.key(), key, &number, &theirs);
        Ok(Joining { code, connection, to, from, is_done: false })
    }

    pub(crate) async fn let_in(&self, connection: Connection) {
        let Ok(_only) = self.0.pairing.clone().try_acquire_owned() else {
            end(&connection, End::Busy);
            return;
        };
        let Ok((code, mut to, mut from)) = self.meet(&connection).await else {
            end(&connection, End::Declined);
            return;
        };
        let key = connection.remote_id();
        let (answer, said) = oneshot::channel();
        self.0.host.joining(Newcomer { key, code, answer });
        let outcome = async {
            let said = tokio::time::timeout(LOOK, said);
            let shared = tokio::select! {
                said = said => said.map_err(|_| Fault::Offline)?.map_err(|_| Fault::Declined)?,
                _ = connection.closed() => return Err(fault(&connection)),
            };
            // Not before the person has said so on the new one too.
            let lost = |_| fault(&connection);
            if hear(&mut from, LOOK).await.map_err(lost)? != YES {
                return Err(Fault::Declined);
            }
            say(&mut to, shared.bytes()).await.map_err(lost)?;
            hear::<1>(&mut from, REACH).await.map_err(lost)?;
            Ok(())
        };
        let outcome = outcome.await;
        end(&connection, if outcome.is_ok() { End::Done } else { End::Declined });
        self.0.host.joined(key, outcome.err().unwrap_or(Fault::None));
    }

    async fn meet(&self, connection: &Connection) -> Result<(u32, SendStream, RecvStream), Fault> {
        let (mut to, mut from) = tokio::time::timeout(REACH, connection.accept_bi())
            .await
            .ok()
            .and_then(Result::ok)
            .ok_or(Fault::Offline)?;
        let promised = blake3::Hash::from_bytes(hear(&mut from, REACH).await?);
        let number = random();
        say(&mut to, &number).await?;
        let theirs = hear(&mut from, REACH).await?;
        let (new, old) = (connection.remote_id(), self.key());
        if hidden(new, old, &theirs) != promised {
            return Err(Fault::Declined);
        }
        Ok((code(new, old, &theirs, &number), to, from))
    }
}
