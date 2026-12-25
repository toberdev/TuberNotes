use loco_rs::prelude::*;
use serde_json::Value;
use serial_test::serial;
use tubernotes_server::{
    app::App,
    models::{
        devices,
        letters::{self, Place, Put},
    },
};

use super::{bearer, ipad, person};

const A: &str = "4A1D2C6E-6E0F-4E53-9A3C-0D8C5B1E7F10";

fn pack(first: u32) -> String {
    format!("/api/mailbox/Notes/{A}/{A}.{A}.{first}.1")
}

#[tokio::test]
#[serial]
async fn what_one_ipad_leaves_another_finds() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        person(&ctx, "ben@example.com").await;
        let one = bearer(&ipad(&request, "ana@example.com", 1).await);
        let two = bearer(&ipad(&request, "ana@example.com", 2).await);
        let ben = bearer(&ipad(&request, "ben@example.com", 3).await);
        let list = format!("/api/mailbox?folder=Notes/{A}");

        let put = request.put(&pack(1)).add_header(one.0.clone(), one.1.clone()).bytes(vec![7u8; 100].into()).await;
        assert_eq!(put.status_code(), 204, "{}", put.text());

        let files: Value = request.get(&list).add_header(two.0.clone(), two.1.clone()).await.json();
        assert_eq!(files[0]["name"], format!("{A}.{A}.1.1"));
        let tag = files[0]["tag"].clone();
        let got = request.get(&pack(1)).add_header(two.0.clone(), two.1.clone()).await;
        assert_eq!(got.as_bytes().to_vec(), vec![7u8; 100]);

        // Another account has none of it, and can't be told that it is there.
        let theirs: Value = request.get(&list).add_header(ben.0.clone(), ben.1.clone()).await.json();
        assert_eq!(theirs.as_array().unwrap().len(), 0);
        assert_eq!(request.get(&pack(1)).add_header(ben.0.clone(), ben.1.clone()).await.status_code(), 404);

        // Only who left it replaces it or takes it away.
        let over = request.put(&pack(1)).add_header(two.0.clone(), two.1.clone()).bytes(vec![8u8].into()).await;
        assert_eq!(over.status_code(), 507);
        request.delete(&pack(1)).add_header(two.0.clone(), two.1.clone()).await;
        let still = request.get(&pack(1)).add_header(two.0.clone(), two.1.clone()).await;
        assert_eq!(still.as_bytes().len(), 100);

        request.put(&pack(1)).add_header(one.0.clone(), one.1.clone()).bytes(vec![9u8].into()).await;
        let files: Value = request.get(&list).add_header(two.0.clone(), two.1.clone()).await.json();
        assert_ne!(files[0]["tag"], tag);
        request.delete(&pack(1)).add_header(one.0.clone(), one.1.clone()).await;
        assert_eq!(request.get(&pack(1)).add_header(one.0, one.1).await.status_code(), 404);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn nothing_but_the_apps_files_is_taken() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        let one = bearer(&ipad(&request, "ana@example.com", 1).await);
        for path in ["holiday.mov", "TuberNotes.json", "Devices/me", "Devices/..%2F..%2Fetc"] {
            let put = request
                .put(&format!("/api/mailbox/{path}"))
                .add_header(one.0.clone(), one.1.clone())
                .bytes(vec![1u8].into())
                .await;
            assert_eq!(put.status_code(), 400, "{path}");
        }
        let large = vec![0u8; letters::MOST_BYTES + 1];
        let put = request.put(&pack(1)).add_header(one.0, one.1).bytes(large.into()).await;
        assert_eq!(put.status_code(), 413);
        assert_eq!(request.put(&pack(1)).bytes(vec![1u8].into()).await.status_code(), 401);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn a_full_mailbox_takes_no_more_and_loses_nothing() {
    request::<App, _, _>(|request, ctx| async move {
        let ana = person(&ctx, "ana@example.com").await;
        ipad(&request, "ana@example.com", 1).await;
        let device = devices::Model::all(&ctx.db, ana.id).await.unwrap()[0].id;
        let place = |n: usize| Place::parse(&format!("Notes/{A}/{A}.{A}.{n}.1")).unwrap();
        let piece = usize::try_from(letters::MOST_WAITING).unwrap() / 10;
        for n in 1..=10 {
            let put = letters::Model::put(&ctx.db, ana.id, device, &place(n), vec![0; piece]).await.unwrap();
            assert_eq!(put, Put::Kept);
        }
        let over = letters::Model::put(&ctx.db, ana.id, device, &place(11), vec![0]).await.unwrap();
        assert_eq!(over, Put::Refused);
        // One that takes the place of its like needs no more room.
        let same = letters::Model::put(&ctx.db, ana.id, device, &place(10), vec![1; piece]).await.unwrap();
        assert_eq!(same, Put::Kept);
        assert_eq!(letters::Model::waiting(&ctx.db, ana.id).await.unwrap(), letters::MOST_WAITING);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn two_at_once_cant_both_have_the_last_of_the_room() {
    request::<App, _, _>(|request, ctx| async move {
        let ana = person(&ctx, "ana@example.com").await;
        ipad(&request, "ana@example.com", 1).await;
        let device = devices::Model::all(&ctx.db, ana.id).await.unwrap()[0].id;
        let place = |n: u32| Place::parse(&format!("Notes/{A}/{A}.{A}.{n}.1")).unwrap();
        letters::Model::put(&ctx.db, ana.id, device, &place(1), vec![0]).await.unwrap();
        let mut full = letters::Entity::find().one(&ctx.db).await.unwrap().unwrap().into_active_model();
        full.size = Set(letters::MOST_WAITING - 100);
        full.update(&ctx.db).await.unwrap();

        let put = |n: u32| {
            let (db, place) = (ctx.db.clone(), place(n));
            tokio::spawn(async move { letters::Model::put(&db, ana.id, device, &place, vec![0; 60]).await.unwrap() })
        };
        let all: Vec<_> = (2..=9).map(put).collect();
        let mut kept = 0;
        for one in all {
            kept += usize::from(one.await.unwrap() == Put::Kept);
        }
        assert_eq!(kept, 1);
    })
    .await;
}

#[tokio::test]
#[serial]
async fn a_letter_goes_after_two_weeks() {
    request::<App, _, _>(|request, ctx| async move {
        let ana = person(&ctx, "ana@example.com").await;
        let one = bearer(&ipad(&request, "ana@example.com", 1).await);
        request.put(&pack(1)).add_header(one.0.clone(), one.1.clone()).bytes(vec![1u8].into()).await;
        let held = letters::Entity::find().one(&ctx.db).await.unwrap().unwrap();
        let mut old = held.clone().into_active_model();
        old.put_at = Set(held.put_at - letters::KEPT_SECONDS);
        old.update(&ctx.db).await.unwrap();

        assert_eq!(request.get(&pack(1)).add_header(one.0, one.1).await.status_code(), 404);
        letters::Model::sweep(&ctx.db).await.unwrap();
        assert_eq!(letters::Model::waiting(&ctx.db, ana.id).await.unwrap(), 0);
    })
    .await;
}
