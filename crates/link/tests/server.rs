//! Three iPads, one account, the real site and iroh's own relay.
//! `tests/with-server` starts both and runs this.

mod common;

use std::collections::BTreeMap;

use chacha20poly1305::{
    ChaCha20Poly1305, KeyInit,
    aead::{Aead, Payload},
};
use common::{Pad, Setup};
use serde_json::{Value, json};
use tuberlink::{Fault, Key, Other, Shared, make_secret};

const PASSWORD: &str = "a password only for this test";
const EMAIL: &str = "ana@example.com";

struct Site {
    at: String,
    agent: ureq::Agent,
}

impl Site {
    fn ask(&self, method: &str, path: &str, token: Option<&str>, body: Vec<u8>, kind: &str) -> (u16, Vec<u8>) {
        let mut request = ureq::http::Request::builder()
            .method(method)
            .uri(format!("{}{path}", self.at))
            .header("content-type", kind);
        if let Some(token) = token {
            request = request.header("authorization", format!("Bearer {token}"));
        }
        let mut answer = self.agent.run(request.body(body).unwrap()).expect("the site");
        (answer.status().as_u16(), answer.body_mut().read_to_vec().unwrap())
    }

    fn json(&self, method: &str, path: &str, token: Option<&str>, body: &Value) -> (u16, Vec<u8>) {
        self.ask(method, path, token, body.to_string().into_bytes(), "application/json")
    }
}

/// An iPad with the app on it, as far as sync goes: its own files, copies of
/// the others', and what it leaves in the mailbox.
struct Ipad<'a> {
    site: &'a Site,
    /// Its name in the folder, as `CloudPath` writes one.
    id: String,
    secret: [u8; 32],
    token: String,
    shared: Option<Shared>,
    pad: Option<Pad>,
    files: BTreeMap<String, Vec<u8>>,
}

impl<'a> Ipad<'a> {
    fn sign_in(site: &'a Site, n: u8) -> Self {
        let secret = make_secret();
        let key = tuberlink::key(&secret).to_string();
        let name = format!("iPad {n}");
        let (status, body) = site.json(
            "POST",
            "/api/devices",
            None,
            &json!({ "email": EMAIL, "password": PASSWORD, "key": key, "name": name }),
        );
        assert_eq!(status, 200);
        let token = serde_json::from_slice::<Value>(&body).unwrap()["token"].as_str().unwrap().to_owned();
        let id = format!("{n:08X}-0000-4000-8000-000000000000");
        Self { site, id, secret, token, shared: None, pad: None, files: BTreeMap::new() }
    }

    fn key(&self) -> Key {
        tuberlink::key(&self.secret)
    }

    fn account(&self) -> Value {
        let (status, body) = self.site.ask("GET", "/api/account", Some(&self.token), vec![], "application/json");
        assert_eq!(status, 200);
        serde_json::from_slice(&body).unwrap()
    }

    async fn wake(&mut self) {
        let relay = self.account()["relay"].as_str().unwrap().to_owned();
        let shared = self.shared.as_ref().map(|shared| *shared.bytes());
        let pad = Pad::open(Setup { secret: self.secret, relay: &relay, shared, relay_only: true }).await;
        let pad = pad.reachable().await;
        *pad.files.lock().unwrap() = self.files.clone();
        let greeting = json!({ "name": "iPad", "address": pad.link.address() });
        assert!(self.site.json("PUT", "/api/device", Some(&self.token), &greeting).0 < 300);
        self.pad = Some(pad);
        self.look_around();
    }

    async fn sleep(&mut self) {
        self.pad.take().unwrap().link.close().await;
    }

    fn link(&self) -> &tuberlink::Link {
        &self.pad.as_ref().unwrap().link
    }

    fn look_around(&self) -> Vec<Key> {
        let account = self.account();
        let others: Vec<Other> = account["devices"]
            .as_array()
            .unwrap()
            .iter()
            .map(|device| Other {
                key: device["key"].as_str().unwrap().parse().unwrap(),
                address: device["address"].as_str().map(str::to_owned),
            })
            .filter(|other| other.key != self.key())
            .collect();
        let keys = others.iter().map(|other| other.key).collect();
        self.link().set_others(others);
        keys
    }

    /// Writes something, and leaves it in the mailbox too, sealed.
    fn write(&mut self, number: u32, text: &str) {
        let path = format!("Notes/{0}/{0}.{0}.{number}.1", self.id);
        let sealed = seal(self.shared.as_ref().unwrap(), &path, text.as_bytes());
        assert!(!sealed.windows(text.len()).any(|window| window == text.as_bytes()));
        let at = format!("/api/mailbox/{path}");
        assert_eq!(self.site.ask("PUT", &at, Some(&self.token), sealed, "application/octet-stream").0, 204);
        self.keep(path, text.into());
    }

    fn keep(&mut self, path: String, bytes: Vec<u8>) {
        self.pad.as_ref().unwrap().put(&path, bytes.clone());
        self.files.insert(path, bytes);
    }

    /// Takes what it lacks: from every iPad that is awake, and then from the
    /// mailbox. Answers how many came each way.
    async fn sync(&mut self, folders: &[String]) -> (usize, usize) {
        let (mut direct, mut waiting) = (0, 0);
        // All at once: one that is asleep takes ten seconds to say nothing.
        let mut tried = tokio::task::JoinSet::new();
        for key in self.look_around() {
            let link = self.link().clone();
            tried.spawn(async move { (key, link.list(key, "Devices").await) });
        }
        let awake = tried.join_all().await.into_iter().filter_map(|(key, answer)| match answer {
            Ok(_) => Some(key),
            Err(Fault::Offline) => None,
            Err(fault) => panic!("{fault:?}"),
        });
        for key in awake {
            for folder in folders.iter().map(|id| format!("Notes/{id}")) {
                let files = self.link().list(key, &folder).await.unwrap();
                for path in files.iter().map(|file| format!("{folder}/{}", file.name)) {
                    if !self.files.contains_key(&path) {
                        let bytes = self.link().read(key, &path).await.unwrap();
                        self.keep(path, bytes);
                        direct += 1;
                    }
                }
            }
        }
        for folder in folders.iter().map(|id| format!("Notes/{id}")) {
            let at = format!("/api/mailbox?folder={folder}");
            let (status, listed) = self.site.ask("GET", &at, Some(&self.token), vec![], "application/json");
            assert_eq!(status, 200);
            for file in serde_json::from_slice::<Vec<Value>>(&listed).unwrap() {
                let path = format!("{folder}/{}", file["name"].as_str().unwrap());
                if !self.files.contains_key(&path) {
                    let at = format!("/api/mailbox/{path}");
                    let (status, sealed) = self.site.ask("GET", &at, Some(&self.token), vec![], "application/json");
                    assert_eq!(status, 200);
                    self.keep(path.clone(), open(self.shared.as_ref().unwrap(), &path, &sealed));
                    waiting += 1;
                }
            }
        }
        (direct, waiting)
    }
}

/// As `CloudKey.seal` does in the app, but for how the key is drawn from the
/// shared one, which is CryptoKit's to do there.
fn cipher(shared: &Shared) -> ChaCha20Poly1305 {
    ChaCha20Poly1305::new(&blake3::derive_key("TuberNotes test: files", shared.bytes()).into())
}

fn seal(shared: &Shared, path: &str, bytes: &[u8]) -> Vec<u8> {
    let nonce: [u8; 12] = make_secret()[..12].try_into().unwrap();
    let sealed = cipher(shared).encrypt(&nonce.into(), Payload { msg: bytes, aad: path.as_bytes() }).unwrap();
    [&nonce[..], &sealed].concat()
}

fn open(shared: &Shared, path: &str, sealed: &[u8]) -> Vec<u8> {
    let nonce: [u8; 12] = sealed[..12].try_into().unwrap();
    cipher(shared).decrypt(&nonce.into(), Payload { msg: &sealed[12..], aad: path.as_bytes() }).unwrap()
}

/// `new` is let in by `old`, with the person looking at both.
async fn let_in(old: &mut Ipad<'_>, new: &mut Ipad<'_>) {
    old.look_around();
    let joining = new.link().join(old.key()).await.unwrap();
    let newcomer = old.pad.as_mut().unwrap().newcomers.recv().await.unwrap();
    assert_eq!((newcomer.key(), newcomer.code()), (new.key(), joining.code()));
    newcomer.let_in(old.shared.clone().unwrap());
    let shared = joining.confirm().await.unwrap();
    new.link().set_shared(Some(shared.clone()));
    new.shared = Some(shared);
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs the site and the relay: tests/with-server"]
async fn three_ipads_end_up_the_same_with_one_away() {
    let site = Site {
        at: std::env::var("SITE").expect("SITE"),
        agent: ureq::Agent::config_builder().http_status_as_error(false).max_redirects(0).build().into(),
    };
    let invite = std::env::var("INVITE").expect("INVITE");
    let form = format!("email={EMAIL}&password={}&invite={invite}", PASSWORD.replace(' ', "+"));
    let signed_up = site.ask("POST", "/sign-up", None, form.into(), "application/x-www-form-urlencoded").0;
    assert!((200..400).contains(&signed_up), "{signed_up}");

    let [mut a, mut b, mut c] = [1, 2, 3].map(|n| Ipad::sign_in(&site, n));
    let ids = [&a, &b, &c].map(|ipad| ipad.id.clone());
    // The first one on an account makes the key.
    let mut made = [0; Shared::BYTES];
    made[..32].copy_from_slice(&make_secret());
    a.shared = Some(Shared::new(made));
    tokio::join!(a.wake(), b.wake(), c.wake());
    a.write(1, "written before anyone else was here");

    // The third is let in by the second. The first has never met it, and
    // answers it all the same.
    let_in(&mut a, &mut b).await;
    let_in(&mut b, &mut c).await;
    a.look_around();
    assert_eq!(b.sync(&ids).await, (1, 0));
    assert_eq!(c.sync(&ids).await, (1, 0));

    // B is put away. A and C go on, and are put away too.
    b.sleep().await;
    a.write(2, "written in class");
    c.write(1, "written on the train");
    assert_eq!(tokio::join!(a.sync(&ids), c.sync(&ids)), ((1, 0), (1, 0)));
    a.sleep().await;
    c.sleep().await;

    // Alone, it finds both in the mailbox.
    b.wake().await;
    assert_eq!(b.sync(&ids).await, (0, 2));
    b.write(1, "written at home");
    tokio::join!(a.wake(), c.wake());
    assert_eq!(a.sync(&ids).await, (1, 0));
    assert_eq!(c.sync(&ids).await, (1, 0));
    assert_eq!(a.files.len(), 4);
    assert_eq!(a.files, b.files);
    assert_eq!(a.files, c.files);

    // C is lost, and taken off on A.
    let gone = format!("/api/devices/{}", c.key());
    assert!(site.ask("DELETE", &gone, Some(&a.token), vec![], "application/json").0 < 300);
    assert_eq!(site.ask("GET", "/api/account", Some(&c.token), vec![], "application/json").0, 401);
    a.look_around();
    b.look_around();
    let path = a.files.keys().next().unwrap().clone();
    assert_eq!(c.link().read(a.key(), &path).await, Err(Fault::Stranger));
    assert_eq!(c.link().read(b.key(), &path).await, Err(Fault::Stranger));
    assert!(a.link().read(b.key(), &path).await.is_ok());
}
