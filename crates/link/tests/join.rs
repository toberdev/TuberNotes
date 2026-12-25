//! Letting a new iPad in.

mod common;

use std::time::Duration;

use common::{Pad, Relay, SHARED, Setup, key, relay, secret};
use iroh::{
    Endpoint, EndpointAddr,
    endpoint::{Connection, RecvStream},
};
use tokio::time::timeout;
use tuberlink::{Fault, Shared};

async fn new(n: u8, relay: &Relay) -> Pad {
    Pad::open(Setup { secret: secret(n), relay: &relay.url, shared: None, relay_only: true }).await.reachable().await
}

/// One that has the key, a new one that doesn't, and the account knows both.
async fn two() -> (Relay, Pad, Pad) {
    let relay = relay([key(1), key(2), key(3)]).await;
    let (old, new) = tokio::join!(async { Pad::numbered(1, &relay).await.reachable().await }, new(2, &relay));
    old.knows([key(2), key(3)]);
    new.knows([key(1)]);
    (relay, old, new)
}

#[tokio::test]
async fn a_new_ipad_shows_the_same_digits_and_is_given_the_key() {
    let (_relay, mut old, new) = two().await;
    old.put("Devices/A", *b"head");
    assert_eq!(new.link.read(key(1), "Devices/A").await, Err(Fault::Stranger));

    let joining = new.link.join(key(1)).await.unwrap();
    let newcomer = old.newcomers.recv().await.unwrap();
    assert_eq!(newcomer.key(), key(2));
    assert_eq!(newcomer.code(), joining.code());
    newcomer.let_in(Shared::new(SHARED));
    let shared = joining.confirm().await.unwrap();
    assert_eq!(shared.bytes(), &SHARED);
    assert_eq!(old.outcomes.recv().await, Some((key(2), Fault::None)));

    new.link.set_shared(Some(shared));
    assert_eq!(new.link.read(key(1), "Devices/A").await, Ok(b"head".to_vec()));
}

/// The key goes nowhere until the person has said yes on both.
#[tokio::test]
async fn one_yes_is_not_enough() {
    let (_relay, mut old, new) = two().await;
    let joining = new.link.join(key(1)).await.unwrap();
    let confirming = tokio::spawn(joining.confirm());
    drop(old.newcomers.recv().await.unwrap());
    assert_eq!(confirming.await.unwrap(), Err(Fault::Declined));
    assert_eq!(old.outcomes.recv().await, Some((key(2), Fault::Declined)));

    let joining = new.link.join(key(1)).await.unwrap();
    old.newcomers.recv().await.unwrap().let_in(Shared::new(SHARED));
    drop(joining);
    assert_eq!(old.outcomes.recv().await, Some((key(2), Fault::Declined)));
}

/// What a break-in at the site could try: a key of its own given to each iPad
/// in place of the other's.
#[tokio::test]
async fn someone_in_between_shows_other_digits() {
    let (relay, mut old, new) = two().await;
    let mut between = self::new(3, &relay).await;
    between.knows([key(1), key(2)]);
    new.knows([key(3)]);

    let theirs = new.link.join(key(3)).await.unwrap();
    let ours = between.link.join(key(1)).await.unwrap();
    let shown_on_old = old.newcomers.recv().await.unwrap().code();
    assert_eq!(shown_on_old, ours.code());
    assert_eq!(between.newcomers.recv().await.unwrap().code(), theirs.code());
    assert_ne!(shown_on_old, theirs.code());
}

#[tokio::test]
async fn one_at_a_time_and_only_from_the_account() {
    let (relay, mut old, new) = two().await;
    let third = self::new(3, &relay).await;
    third.knows([key(1)]);
    let first = new.link.join(key(1)).await.unwrap();
    let newcomer = old.newcomers.recv().await.unwrap();
    assert_eq!(third.link.join(key(1)).await.err(), Some(Fault::Busy));

    drop(first);
    drop(newcomer);
    assert_eq!(old.outcomes.recv().await, Some((key(2), Fault::Declined)));
    let joining = third.link.join(key(1)).await.unwrap();
    assert_eq!(old.newcomers.recv().await.unwrap().code(), joining.code());

    assert!(old.knocks.try_recv().is_err());
    old.knows([key(3)]);
    assert_eq!(new.link.join(key(1)).await.err(), Some(Fault::Stranger));
    assert_eq!(old.knocks.recv().await, Some(()));
}

/// Number 3, talking to the first iPad without the library's manners: it has
/// hidden `promised`, heard the other's number and shown `number`.
async fn rude(relay: &Relay, promised: [u8; 32], number: [u8; 32]) -> (Endpoint, Connection, RecvStream) {
    let endpoint = common::bare(3, relay, vec![]).await;
    let address = EndpointAddr::new(key(1)).with_relay_url(relay.url.parse().unwrap());
    let connection = endpoint.connect(address, b"tubernotes/join/1").await.unwrap();
    let (mut to, mut from) = connection.open_bi().await.unwrap();
    to.write_all(&promised).await.unwrap();
    from.read_exact(&mut [0; 32]).await.unwrap();
    to.write_all(&number).await.unwrap();
    // Kept open: finished, it would look like one that gave up.
    std::mem::forget(to);
    (endpoint, connection, from)
}

/// A new iPad that waited for the other's number before settling on its own
/// could make the digits come out as it likes.
#[tokio::test]
async fn a_number_changed_after_the_fact_is_turned_away() {
    let (relay, mut old, _new) = two().await;
    let (_endpoint, connection, _from) = rude(&relay, [1; 32], [2; 32]).await;
    timeout(Duration::from_secs(5), connection.closed()).await.expect("turned away");
    assert!(old.newcomers.try_recv().is_err());
}

/// The person has said yes on the old iPad, and not yet on the new one.
#[tokio::test]
async fn the_key_waits_for_the_new_ipads_yes() {
    let (relay, mut old, _new) = two().await;
    let mut hidden = blake3::Hasher::new_derive_key("TuberNotes link 1: a new iPad's number, hidden");
    hidden.update(key(3).as_bytes()).update(key(1).as_bytes()).update(&[2; 32]);
    let (_endpoint, _connection, mut from) = rude(&relay, *hidden.finalize().as_bytes(), [2; 32]).await;
    old.newcomers.recv().await.unwrap().let_in(Shared::new(SHARED));
    let heard = timeout(Duration::from_secs(1), from.read_exact(&mut [0; 1])).await;
    assert!(heard.is_err(), "something came early: {heard:?}");
}
