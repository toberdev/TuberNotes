use loco_rs::testing::prelude::*;
use serial_test::serial;
use tubernotes_server::app::App;

use super::{ipad, key, person};

#[tokio::test]
#[serial]
async fn the_relay_takes_only_ipads_that_are_signed_in() {
    request::<App, _, _>(|request, ctx| async move {
        person(&ctx, "ana@example.com").await;
        ipad(&request, "ana@example.com", 1).await;
        let ask = |secret: &str, n: u8| {
            request
                .post("/relay/may-connect")
                .add_header("authorization", format!("Bearer {secret}"))
                .add_header("x-iroh-endpoint-id", key(n))
        };
        assert_eq!(ask("only for development", 1).await.text(), "true");
        assert_eq!(ask("only for development", 2).await.text(), "false");
        assert_eq!(ask("a guess", 1).await.status_code(), 401);
    })
    .await;
}
