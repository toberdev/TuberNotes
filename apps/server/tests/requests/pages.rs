use loco_rs::testing::prelude::*;
use serial_test::serial;
use tubernotes_server::app::App;

#[tokio::test]
#[serial]
async fn every_page_draws() {
    request::<App, _, _>(|request, _ctx| async move {
        for (path, words) in [
            ("/", "The notebook you kept asking for"),
            ("/move-from-goodnotes", "Tap Manual Backup Documents"),
            ("/privacy", "hello@example.com"),
            ("/sign-in", "Forgot your password?"),
            ("/sign-up?invite=%22%3E%3Cb%3E", "&quot;&gt;&lt;b&gt;"),
            ("/forgot", "Send a link"),
            ("/reset/abc", "Your iPads will have to sign in again."),
        ] {
            let page = request.get(path).await;
            assert_eq!(page.status_code(), 200, "{path}: {}", page.text());
            assert!(page.text().contains(words), "{path}: {}", page.text());
            // What the page may load is held to the site's own files, which
            // drops a style or a script written into it.
            assert!(page.header("content-security-policy").to_str().unwrap().contains("style-src 'self'"));
            assert!(!page.text().contains(" style="), "{path} has a style written into it");
            assert!(!page.text().contains("<script"), "{path} has a script");
            for part in page.text().split('"').filter(|part| part.starts_with("/static/")) {
                assert_eq!(request.get(part).await.status_code(), 200, "{path} asks for {part}");
            }
        }
        let none = request.get("/nothing-here").await;
        assert_eq!(none.status_code(), 404);
        assert!(none.text().contains("There's no page here"));
    })
    .await;
}
