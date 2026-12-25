//! How a person's iPads reach each other: over iroh, directly when the network
//! allows it and through TuberNotes' own relay when it doesn't.
//!
//! An iPad is its key, an Ed25519 one it makes and keeps, and iroh connects to
//! the key and not to an address. Two things make another iPad one of ours:
//! the app says it is on the account ([`Link::set_others`]), and it proves it
//! has the key the iPads share ([`Shared`]). The site knows the first and
//! never the second, so a break-in there can't add an iPad. The shared key
//! goes to a new iPad from one that has it, once the person has seen the same
//! six digits on both ([`Link::join`]).
//!
//! What they ask each other is what the app's sync engine asks of a folder:
//! what is in it, and a file of it. The app answers, since the library is its
//! ([`Host`]). Nothing here writes to another iPad.
//!
//! Only our relay is used and no address lookup at all: iroh's public ones
//! never hear of an iPad. Where the others are comes from the site.

mod dns;
pub mod ffi;
mod files;
mod pair;
mod shared;

use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex, RwLock},
    time::Duration,
};

pub use iroh::EndpointId as Key;
use iroh::{
    Endpoint, EndpointAddr, RelayMode, RelayUrl, SecretKey, TransportAddr,
    endpoint::{Connection, ConnectionError, Incoming, QuicTransportConfig, RecvStream, SendStream, presets},
};
use tokio::sync::Semaphore;

pub use self::{
    files::{Answer, File, Question, Want},
    pair::{Joining, Newcomer},
    shared::Shared,
};

/// How long another iPad has to answer at all. One that is asleep never does.
const REACH: Duration = Duration::from_secs(10);
/// How long a transfer may stand still.
const STALL: Duration = Duration::from_secs(30);
/// Strangers' connections in hand at once, until each has said who it is.
const MOST_AT_THE_DOOR: usize = 16;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u32)]
pub enum Fault {
    None = 0,
    /// Never reached, or lost on the way.
    Offline = 1,
    /// One of the two doesn't take the other for one of the person's.
    Stranger = 2,
    Missing = 3,
    /// Reached, and it couldn't answer.
    Refused = 4,
    /// The digits didn't match, or somebody said no.
    Declined = 5,
    /// It is adding another iPad just now.
    Busy = 6,
}

/// Why a connection was ended, to the other side.
#[derive(Clone, Copy)]
#[repr(u32)]
enum End {
    Done = 0,
    Stranger = 1,
    Declined = 2,
    Busy = 3,
}

fn end(connection: &Connection, why: End) {
    connection.close((why as u32).into(), b"");
}

/// What a lost connection says of itself.
fn fault(connection: &Connection) -> Fault {
    let Some(ConnectionError::ApplicationClosed(closed)) = connection.close_reason() else { return Fault::Offline };
    match closed.error_code.into_inner() {
        1 => Fault::Stranger,
        2 => Fault::Declined,
        3 => Fault::Busy,
        _ => Fault::Offline,
    }
}

/// The app's side. Each is called from a thread of the link's own, and has to
/// come back at once.
pub trait Host: Send + Sync + 'static {
    /// Another of the person's iPads asks for something.
    fn asked(&self, question: Question);
    /// A new iPad is here with its digits. [`Host::joined`] follows, always.
    fn joining(&self, newcomer: Newcomer);
    /// How that ended: `Fault::None` when it has the shared key.
    fn joined(&self, key: Key, outcome: Fault);
    /// Somebody this iPad doesn't know tried, and was turned away. It may have
    /// joined the account since the app last asked who is on it.
    fn knocked(&self);
}

pub struct Settings {
    /// This iPad's own key.
    pub secret: [u8; 32],
    /// The relay, as `https://relay.example.com`.
    pub relay: String,
    /// `None` until an iPad has let this one in.
    pub shared: Option<Shared>,
    /// Goes through the relay and nowhere else, as on a network that lets no
    /// two iPads talk.
    pub relay_only: bool,
}

/// Another iPad on the account.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Other {
    pub key: Key,
    /// What its [`Link::address`] said, by way of the site.
    pub address: Option<String>,
}

/// A fresh key for an iPad.
#[must_use]
pub fn make_secret() -> [u8; 32] {
    shared::random()
}

/// The key others know an iPad by.
#[must_use]
pub fn key(secret: &[u8; 32]) -> Key {
    SecretKey::from_bytes(secret).public()
}

#[derive(Clone)]
pub struct Link(Arc<Inner>);

struct Inner {
    endpoint: Endpoint,
    relay: RelayUrl,
    host: Box<dyn Host>,
    shared: RwLock<Option<Shared>>,
    others: RwLock<BTreeMap<Key, Peer>>,
    /// Every connection from another iPad, to end the ones no longer wanted.
    taken: Mutex<Vec<Connection>>,
    door: Arc<Semaphore>,
    /// One new iPad at a time: two sets of digits on one screen is a mistake
    /// waiting to happen.
    pairing: Arc<Semaphore>,
}

#[derive(Default)]
struct Peer {
    address: Option<String>,
    /// The connection this iPad opened to it, kept for the next question.
    open: Arc<tokio::sync::Mutex<Option<Connection>>>,
}

impl Link {
    /// Starts listening. `Fault::Refused` when `relay` isn't an address, and
    /// `Fault::Offline` when the system gives no socket.
    ///
    /// # Errors
    /// As above.
    pub async fn open(settings: Settings, host: impl Host) -> Result<Self, Fault> {
        let relay: RelayUrl = settings.relay.parse().map_err(|_| Fault::Refused)?;
        // An iPad opens one stream a question, and the engine asks four at a
        // time.
        let transport = QuicTransportConfig::builder()
            .max_concurrent_bidi_streams(16u32.into())
            .max_concurrent_uni_streams(0u32.into())
            .build();
        let mut builder = Endpoint::builder(presets::Minimal)
            .secret_key(SecretKey::from_bytes(&settings.secret))
            .alpns(vec![files::ALPN.to_vec(), pair::ALPN.to_vec()])
            .relay_mode(RelayMode::custom([relay.clone()]))
            .transport_config(transport)
            .dns_resolver(dns::system());
        if settings.relay_only {
            builder = builder.clear_ip_transports();
        }
        let endpoint = builder.bind().await.map_err(|_| Fault::Offline)?;
        let link = Self(Arc::new(Inner {
            endpoint,
            relay,
            host: Box::new(host),
            shared: RwLock::new(settings.shared),
            others: RwLock::default(),
            taken: Mutex::default(),
            door: Arc::new(Semaphore::new(MOST_AT_THE_DOOR)),
            pairing: Arc::new(Semaphore::new(1)),
        }));
        tokio::spawn(link.clone().take());
        Ok(link)
    }

    #[must_use]
    pub fn key(&self) -> Key {
        self.0.endpoint.id()
    }

    /// Where this iPad is now, for the others: the site passes it on as it is.
    #[must_use]
    pub fn address(&self) -> String {
        serde_json::to_string(&self.0.endpoint.addr()).expect("an address is plain data")
    }

    /// Whether the relay has this iPad: until then, only one nearby finds it.
    pub async fn wait_until_reachable(&self) {
        self.0.endpoint.online().await;
    }

    /// The other iPads on the account. One that is no longer among them is cut
    /// off in the middle of whatever it was doing.
    pub fn set_others(&self, others: impl IntoIterator<Item = Other>) {
        let mut held = self.0.others.write().expect("nothing panics with it");
        let mut before = std::mem::take(&mut *held);
        for other in others {
            if other.key == self.key() {
                continue;
            }
            let open = before.remove(&other.key).map(|peer| peer.open).unwrap_or_default();
            held.insert(other.key, Peer { address: other.address, open });
        }
        drop(held);
        for gone in before.into_values() {
            tokio::spawn(async move {
                if let Some(connection) = gone.open.lock().await.take() {
                    end(&connection, End::Stranger);
                }
            });
        }
        self.drop_strangers();
    }

    /// The key the iPads share, once this one has it.
    pub fn set_shared(&self, shared: Option<Shared>) {
        *self.0.shared.write().expect("nothing panics with it") = shared;
    }

    /// The iPad was away and may be on another network.
    pub async fn woke(&self) {
        self.0.endpoint.network_change().await;
    }

    /// Ends everything, and takes no more.
    pub async fn close(&self) {
        // What is left of a goodbye isn't worth keeping the app awake for.
        let _ = tokio::time::timeout(Duration::from_secs(3), self.0.endpoint.close()).await;
    }

    fn shared(&self) -> Option<Shared> {
        self.0.shared.read().expect("nothing panics with it").clone()
    }

    fn knows(&self, key: Key) -> bool {
        self.0.others.read().expect("nothing panics with it").contains_key(&key)
    }

    fn drop_strangers(&self) {
        self.0.taken.lock().expect("nothing panics with it").retain(|connection| {
            let is_known = self.knows(connection.remote_id());
            if !is_known {
                end(connection, End::Stranger);
            }
            is_known && connection.close_reason().is_none()
        });
    }

    async fn take(self) {
        while let Some(incoming) = self.0.endpoint.accept().await {
            let Ok(place) = self.0.door.clone().try_acquire_owned() else {
                incoming.refuse();
                continue;
            };
            let link = self.clone();
            tokio::spawn(async move {
                let Some(connection) = link.greet(incoming).await else { return };
                drop(place);
                if connection.alpn() == pair::ALPN {
                    link.let_in(connection).await;
                } else {
                    link.answer(connection).await;
                }
            });
        }
    }

    /// Sees who it is. One that isn't on the account gets no further.
    async fn greet(&self, incoming: Incoming) -> Option<Connection> {
        let connection = tokio::time::timeout(REACH, incoming.accept().ok()?).await.ok()?.ok()?;
        self.0.taken.lock().expect("nothing panics with it").push(connection.clone());
        // Looked up once it is in the list, so one struck off meanwhile is
        // found by one side or the other.
        self.drop_strangers();
        if !self.knows(connection.remote_id()) {
            self.0.host.knocked();
        }
        connection.close_reason().is_none().then_some(connection)
    }

    async fn reach(&self, key: Key, alpn: &[u8]) -> Result<Connection, Fault> {
        let address = {
            let others = self.0.others.read().expect("nothing panics with it");
            others.get(&key).ok_or(Fault::Stranger)?.address.clone()
        };
        // The site passes the address on, so only what can't do harm is used
        // of it: numbers to try, and never a relay it might name. A wrong one
        // reaches nobody, since iroh asks whoever answers for this very key.
        let tried = address.and_then(|text| serde_json::from_str::<EndpointAddr>(&text).ok());
        let direct = tried.iter().flat_map(EndpointAddr::ip_addrs).take(32).copied().map(TransportAddr::Ip);
        let address = EndpointAddr::new(key).with_relay_url(self.0.relay.clone()).with_addrs(direct);
        match tokio::time::timeout(REACH, self.0.endpoint.connect(address, alpn)).await {
            Ok(Ok(connection)) => Ok(connection),
            _ => Err(Fault::Offline),
        }
    }
}

/// Exactly `N` bytes, soon.
async fn hear<const N: usize>(from: &mut RecvStream, within: Duration) -> Result<[u8; N], Fault> {
    let mut bytes = [0; N];
    match tokio::time::timeout(within, from.read_exact(&mut bytes)).await {
        Ok(Ok(())) => Ok(bytes),
        _ => Err(Fault::Offline),
    }
}

async fn say(to: &mut SendStream, bytes: &[u8]) -> Result<(), Fault> {
    match tokio::time::timeout(STALL, to.write_all(bytes)).await {
        Ok(Ok(())) => Ok(()),
        _ => Err(Fault::Offline),
    }
}
