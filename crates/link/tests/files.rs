//! One iPad reading another's files, near and far, and who may.

mod common;

use std::time::{Duration, Instant};

use common::{Pad, SHARED, Setup, key, relay, secret};
use iroh::EndpointAddr;
use tuberlink::{Fault, File, Other};

#[tokio::test]
async fn an_ipad_lists_and_reads_what_another_has() {
    let relay = relay([key(1), key(2)]).await;
    let (a, b) = tokio::join!(Pad::numbered(1, &relay), Pad::numbered(2, &relay));
    let (a, b) = tokio::join!(a.reachable(), b.reachable());
    a.knows([key(2)]);
    b.knows([key(1)]);
    // Longer than any window, and nothing a chunk out of place would hide in.
    let long: Vec<u8> = (0..5_000_003u32).map(|n| (n.wrapping_mul(2_654_435_761) >> 24) as u8).collect();
    b.put("Notes/B/one", *b"first");
    b.put("Notes/B/two", long.clone());
    b.put("Devices/B", *b"");

    let file = |name: &str, tag: &str| File { name: name.into(), tag: Some(tag.into()) };
    assert_eq!(a.link.list(key(2), "Notes/B").await, Ok(vec![file("one", "5"), file("two", "5000003")]));
    assert_eq!(a.link.list(key(2), "Notes/C").await, Ok(vec![]));
    let (one, two, empty, none, broken) = tokio::join!(
        a.link.read(key(2), "Notes/B/one"),
        a.link.read(key(2), "Notes/B/two"),
        a.link.read(key(2), "Devices/B"),
        a.link.read(key(2), "Notes/B/three"),
        a.link.read(key(2), "broken"),
    );
    assert_eq!(one, Ok(b"first".to_vec()));
    assert!(two == Ok(long));
    assert_eq!(empty, Ok(vec![]));
    assert_eq!(none, Err(Fault::Missing));
    assert_eq!(broken, Err(Fault::Refused));
}

/// The site says where the other one is, and the relay isn't needed.
#[tokio::test]
async fn two_nearby_connect_without_the_relay() {
    let relay = relay([]).await;
    let near = |n| Pad::open(Setup { secret: secret(n), relay: &relay.url, shared: Some(SHARED), relay_only: false });
    let (a, b) = tokio::join!(near(1), near(2));
    b.knows([key(1)]);
    b.put("Devices/B", *b"head");
    a.link.set_others([Other { key: key(2), address: Some(b.link.address()) }]);
    assert_eq!(a.link.read(key(2), "Devices/B").await, Ok(b"head".to_vec()));
}

/// The site could say anything, and the worst it does is waste a try.
#[tokio::test]
async fn a_wrong_address_from_the_site_does_no_harm() {
    let relay = relay([key(1), key(2)]).await;
    let (a, b) = tokio::join!(Pad::numbered(1, &relay), Pad::numbered(2, &relay));
    let (a, b) = tokio::join!(a.reachable(), b.reachable());
    b.knows([key(1)]);
    b.put("Devices/B", *b"head");
    let elsewhere = b.link.address().replace(&relay.url, "http://relay.example.com");
    assert_ne!(elsewhere, b.link.address());
    for address in ["nonsense".to_owned(), elsewhere] {
        a.link.set_others([]);
        a.link.set_others([Other { key: key(2), address: Some(address) }]);
        assert_eq!(a.link.read(key(2), "Devices/B").await, Ok(b"head".to_vec()));
    }
}

#[tokio::test]
async fn only_the_persons_ipads_are_answered() {
    let relay = relay([key(1), key(2), key(3)]).await;
    let other = Setup { secret: secret(3), relay: &relay.url, shared: Some([8; 48]), relay_only: true };
    let (a, b, c) = tokio::join!(Pad::numbered(1, &relay), Pad::numbered(2, &relay), Pad::open(other));
    let (a, b, c) = tokio::join!(a.reachable(), b.reachable(), c.reachable());
    b.put("Devices/B", *b"head");
    c.put("Devices/C", *b"head");
    a.knows([key(2), key(3)]);
    c.knows([key(2), key(1)]);

    // The site hasn't told B of A.
    assert_eq!(a.link.read(key(2), "Devices/B").await, Err(Fault::Stranger));
    // It says C is one of them, and C can't prove it, asking or asked.
    b.knows([key(1), key(3)]);
    assert_eq!(c.link.read(key(2), "Devices/B").await, Err(Fault::Stranger));
    assert_eq!(a.link.read(key(3), "Devices/C").await, Err(Fault::Stranger));
    // Nobody told A of a fourth.
    assert_eq!(a.link.read(key(4), "Devices/D").await, Err(Fault::Stranger));
    // One that hasn't been let in yet asks nobody.
    c.link.set_shared(None);
    assert_eq!(c.link.read(key(2), "Devices/B").await, Err(Fault::Stranger));

    assert_eq!(a.link.read(key(2), "Devices/B").await, Ok(b"head".to_vec()));
}

/// One the site put on the account that says yes to everybody. It has to prove
/// itself too, and handing back what it was told is no proof.
#[tokio::test]
async fn an_ipad_that_only_pretends_is_not_believed() {
    let relay = relay([key(1), key(2)]).await;
    let a = Pad::numbered(1, &relay).await.reachable().await;
    a.knows([key(2)]);
    let pretender = common::bare(2, &relay, vec![b"tubernotes/files/1".to_vec()]).await;
    for echoes in [true, false] {
        let endpoint = pretender.clone();
        let served = tokio::spawn(async move {
            let connection = endpoint.accept().await.unwrap().await.unwrap();
            let (mut to, mut from) = connection.accept_bi().await.unwrap();
            let mut proof = [0; 32];
            from.read_exact(&mut proof).await.unwrap();
            to.write_all(&if echoes { proof } else { [9; 32] }).await.unwrap();
            connection.closed().await;
        });
        assert_eq!(a.link.read(key(2), "Devices/B").await, Err(Fault::Stranger));
        served.await.unwrap();
    }
}

/// The same one, asking: it proves nothing and goes on as if it had.
#[tokio::test]
async fn an_ipad_that_proves_nothing_is_told_nothing() {
    let relay = relay([key(1), key(2)]).await;
    let a = Pad::numbered(1, &relay).await.reachable().await;
    a.knows([key(2)]);
    a.put("Devices/A", *b"head");
    let pretender = common::bare(2, &relay, vec![]).await;
    let address = EndpointAddr::new(key(1)).with_relay_url(relay.url.parse().unwrap());
    let connection = pretender.connect(address, b"tubernotes/files/1").await.unwrap();
    let (mut to, mut from) = connection.open_bi().await.unwrap();
    to.write_all(&[9; 32]).await.unwrap();
    assert!(from.read_exact(&mut [0; 1]).await.is_err());
    let asked = async {
        let (mut to, mut from) = connection.open_bi().await.ok()?;
        to.write_all(b"\x02Devices/A").await.ok()?;
        to.finish().ok()?;
        from.read_to_end(100).await.ok()
    };
    assert_eq!(asked.await, None);
}

#[tokio::test]
async fn an_ipad_taken_off_the_account_is_cut_off() {
    let relay = relay([key(1), key(2)]).await;
    let (a, b) = tokio::join!(Pad::numbered(1, &relay), Pad::numbered(2, &relay));
    let (a, b) = tokio::join!(a.reachable(), b.reachable());
    a.knows([key(2)]);
    b.knows([key(1)]);
    a.put("Devices/A", *b"head");
    b.put("Devices/B", *b"head");
    assert!(a.link.read(key(2), "Devices/B").await.is_ok());
    assert!(b.link.read(key(1), "Devices/A").await.is_ok());

    b.knows([]);
    assert_eq!(a.link.read(key(2), "Devices/B").await, Err(Fault::Stranger));
    assert_eq!(b.link.read(key(1), "Devices/A").await, Err(Fault::Stranger));
}

#[tokio::test]
async fn one_that_was_asleep_is_found_again() {
    let relay = relay([key(1), key(2)]).await;
    let (a, b) = tokio::join!(Pad::numbered(1, &relay), Pad::numbered(2, &relay));
    let (a, b) = tokio::join!(a.reachable(), b.reachable());
    a.knows([key(2)]);
    b.knows([key(1)]);
    b.put("Devices/B", *b"head");
    assert!(a.link.read(key(2), "Devices/B").await.is_ok());

    b.link.close().await;
    let began = Instant::now();
    assert_eq!(a.link.read(key(2), "Devices/B").await, Err(Fault::Offline));
    assert!(began.elapsed() < Duration::from_secs(12), "{:?}", began.elapsed());

    let b = Pad::numbered(2, &relay).await.reachable().await;
    b.knows([key(1)]);
    b.put("Devices/B", *b"newer");
    assert_eq!(a.link.read(key(2), "Devices/B").await, Ok(b"newer".to_vec()));
}

/// As the site has it: a key on no account has no use of the relay.
#[tokio::test]
async fn the_relay_carries_nothing_for_a_stranger() {
    let relay = relay([key(1)]).await;
    let (a, b) = tokio::join!(Pad::numbered(1, &relay), Pad::numbered(2, &relay));
    let a = a.reachable().await;
    a.knows([key(2)]);
    b.knows([key(1)]);
    a.put("Devices/A", *b"head");
    assert!(tokio::time::timeout(Duration::from_secs(3), b.link.wait_until_reachable()).await.is_err());
    assert_eq!(b.link.read(key(1), "Devices/A").await, Err(Fault::Offline));
}
