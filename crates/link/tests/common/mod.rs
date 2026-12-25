//! A relay of our own, and iPads with a few files each.
#![allow(dead_code)]

use std::{
    collections::{BTreeMap, BTreeSet},
    net::Ipv4Addr,
    sync::{Arc, Mutex},
    time::Duration,
};

use iroh::{Endpoint, RelayMode, SecretKey, endpoint::presets};
use iroh_relay::server::{Access, AccessControl, ClientRequest, RelayConfig, Server, ServerConfig};
use tokio::sync::mpsc;
use tuberlink::{Answer, Fault, File, Host, Key, Link, Newcomer, Other, Question, Settings, Shared, Want};

pub const SHARED: [u8; Shared::BYTES] = [7; Shared::BYTES];

/// Lets in the keys it was told of, as the site has the real one do.
#[derive(Debug)]
struct Known(BTreeSet<Key>);

impl AccessControl for Known {
    async fn on_connect(&self, request: &ClientRequest) -> Access {
        if self.0.contains(&request.endpoint_id()) { Access::Allow } else { Access::Deny { reason: None } }
    }
}

pub struct Relay {
    pub url: String,
    _server: Server,
}

pub async fn relay(known: impl IntoIterator<Item = Key>) -> Relay {
    let mut relay = RelayConfig::new((Ipv4Addr::LOCALHOST, 0));
    relay.access = Arc::new(Known(known.into_iter().collect()));
    let mut config = ServerConfig::default();
    config.relay = Some(relay);
    let server = Server::spawn(config).await.expect("a relay");
    Relay { url: format!("http://{}", server.http_addr().expect("over http")), _server: server }
}

/// Number `n` with nothing of ours in it, to say what the library never would.
pub async fn bare(n: u8, relay: &Relay, alpns: Vec<Vec<u8>>) -> Endpoint {
    let endpoint = Endpoint::builder(presets::Minimal)
        .secret_key(SecretKey::from_bytes(&secret(n)))
        .alpns(alpns)
        .relay_mode(RelayMode::custom([relay.url.parse().unwrap()]))
        .bind()
        .await
        .expect("an endpoint");
    endpoint.online().await;
    endpoint
}

pub fn secret(n: u8) -> [u8; 32] {
    [n; 32]
}

pub fn key(n: u8) -> Key {
    tuberlink::key(&secret(n))
}

pub type Files = Arc<Mutex<BTreeMap<String, Vec<u8>>>>;

/// An iPad's library, as a folder of files. What a path says decides the
/// answer, but for `broken`, which it has and can't give.
struct Shelf {
    files: Files,
    newcomers: mpsc::UnboundedSender<Newcomer>,
    outcomes: mpsc::UnboundedSender<(Key, Fault)>,
    knocks: mpsc::UnboundedSender<()>,
}

pub fn answer(files: &Files, want: &Want) -> Answer {
    let files = files.lock().unwrap();
    match want {
        Want::List(folder) => Answer::Files(
            files
                .iter()
                .filter_map(|(path, bytes)| {
                    let name = path.strip_prefix(folder.as_str())?.strip_prefix('/')?;
                    (!name.contains('/')).then(|| File { name: name.to_owned(), tag: Some(bytes.len().to_string()) })
                })
                .collect(),
        ),
        Want::Read(path) => files.get(path).cloned().map_or(Answer::Missing, Answer::Bytes),
    }
}

impl Host for Shelf {
    fn asked(&self, question: Question) {
        if *question.want() == Want::Read("broken".into()) {
            return;
        }
        let answer = answer(&self.files, question.want());
        question.answer(answer);
    }

    fn joining(&self, newcomer: Newcomer) {
        let _ = self.newcomers.send(newcomer);
    }

    fn joined(&self, key: Key, outcome: Fault) {
        let _ = self.outcomes.send((key, outcome));
    }

    fn knocked(&self) {
        let _ = self.knocks.send(());
    }
}

pub struct Pad {
    pub link: Link,
    pub files: Files,
    pub newcomers: mpsc::UnboundedReceiver<Newcomer>,
    pub outcomes: mpsc::UnboundedReceiver<(Key, Fault)>,
    pub knocks: mpsc::UnboundedReceiver<()>,
}

pub struct Setup<'a> {
    pub secret: [u8; 32],
    pub relay: &'a str,
    pub shared: Option<[u8; Shared::BYTES]>,
    pub relay_only: bool,
}

impl Pad {
    pub async fn open(setup: Setup<'_>) -> Self {
        let files = Files::default();
        let (newcomers, their_newcomers) = mpsc::unbounded_channel();
        let (outcomes, their_outcomes) = mpsc::unbounded_channel();
        let (knocks, their_knocks) = mpsc::unbounded_channel();
        let settings = Settings {
            secret: setup.secret,
            relay: setup.relay.to_owned(),
            shared: setup.shared.map(Shared::new),
            relay_only: setup.relay_only,
        };
        let shelf = Shelf { files: files.clone(), newcomers, outcomes, knocks };
        let link = Link::open(settings, shelf).await.expect("a link");
        Self { link, files, newcomers: their_newcomers, outcomes: their_outcomes, knocks: their_knocks }
    }

    /// Number `n`, with the shared key.
    pub async fn numbered(n: u8, relay: &Relay) -> Self {
        Self::open(Setup { secret: secret(n), relay: &relay.url, shared: Some(SHARED), relay_only: true }).await
    }

    pub async fn reachable(self) -> Self {
        tokio::time::timeout(Duration::from_secs(10), self.link.wait_until_reachable()).await.expect("the relay");
        self
    }

    pub fn put(&self, path: &str, bytes: impl Into<Vec<u8>>) {
        self.files.lock().unwrap().insert(path.to_owned(), bytes.into());
    }

    /// The account has these iPads, and nobody knows where they are.
    pub fn knows(&self, keys: impl IntoIterator<Item = Key>) {
        self.link.set_others(keys.into_iter().map(|key| Other { key, address: None }));
    }
}
