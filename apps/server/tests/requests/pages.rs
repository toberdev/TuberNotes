use loco_rs::testing::prelude::*;
use serial_test::serial;
use tubernotes_server::app::App;

#[tokio::test]
#[serial]
async fn every_page_is_there() {
    request::<App, _, _>(|request, _ctx| async move {
        for (path, words) in [
            ("/", "The notebook you kept asking for"),
            ("/move-from-goodnotes", "Tap Manual Backup Documents"),
            ("/privacy", "The app without an account"),
            // The script draws these.
            ("/sign-in", "<div id=\"root\"></div>"),
            ("/sign-up?invite=abc", "<div id=\"root\"></div>"),
            ("/forgot", "<div id=\"root\"></div>"),
            ("/reset/abc", "<div id=\"root\"></div>"),
            ("/account", "<div id=\"root\"></div>"),
            ("/account/settings", "<div id=\"root\"></div>"),
        ] {
            let page = request.get(path).await;
            assert_eq!(page.status_code(), 200, "{path}: {}", page.text());
            assert!(page.text().contains(words), "{path}: {}", page.text());
            // What the page may load is held to the site's own files, which
            // drops a style or a script written into it.
            let policy = page.header("content-security-policy");
            assert!(policy.to_str().unwrap().contains("script-src 'self'; connect-src 'self'"));
            assert!(!page.text().contains(" style="), "{path} has a style written into it");
            assert!(!page.text().contains("<script>"), "{path} has a script written into it");
            for part in page.text().split('"').filter(|part| part.starts_with("/static/")) {
                assert_eq!(request.get(part).await.status_code(), 200, "{path} asks for {part}");
            }
        }
        let none = request.get("/nothing-here").await;
        assert_eq!(none.status_code(), 404);
        assert!(none.text().contains("There’s no page here"));
        // Not a page, so nobody mistakes it for an answer.
        assert_eq!(request.get("/api/nothing-here").await.status_code(), 404);
    })
    .await;
}
