//! The link across the C boundary (`include/tuberlink.h`). It has threads of
//! its own: whatever takes time comes back through a callback on one of them,
//! once each, whether it worked or not.

use std::{
    ffi::{CStr, CString, c_char, c_void},
    sync::Arc,
    time::Duration,
};

use tokio::{runtime::Runtime, sync::Notify};

use crate::{Answer, Fault, File, Host, Joining, Key, Link, Newcomer, Other, Question, Settings, Shared, Want};

/// Bytes Rust made and owns until `tl_bytes_free`.
#[repr(C)]
pub struct TLBytes {
    pub bytes: *mut u8,
    pub count: usize,
}

#[repr(C)]
pub struct TLFile {
    pub name: *const c_char,
    /// Null when there is none.
    pub tag: *const c_char,
}

#[repr(C)]
pub struct TLOther {
    pub key: [u8; 32],
    /// Null when the site has none.
    pub address: *const c_char,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct TLHost {
    pub context: *mut c_void,
    pub asked: extern "C" fn(*mut c_void, *mut TLQuestion),
    pub joining: extern "C" fn(*mut c_void, *mut TLNewcomer),
    pub joined: extern "C" fn(*mut c_void, *const u8, Fault),
    pub knocked: extern "C" fn(*mut c_void),
}

// The app says its context may be used from any thread (`tuberlink.h`).
unsafe impl Send for TLHost {}
unsafe impl Sync for TLHost {}

pub struct TLLink {
    link: Link,
    runtime: Runtime,
}

pub struct TLQuestion {
    question: Question,
    path: CString,
}

pub struct TLNewcomer(Newcomer);

/// A join under way: the digits are on the screen, or about to be.
pub struct TLJoin {
    confirmed: Notify,
    called_off: Notify,
}

/// A context of the app's, on its way to a callback.
struct Context(*mut c_void);
unsafe impl Send for Context {}
unsafe impl Sync for Context {}

impl Context {
    fn pointer(&self) -> *mut c_void {
        self.0
    }
}

unsafe fn key_at(key: *const u8) -> Option<Key> {
    let bytes: [u8; 32] = unsafe { bytes_at(key, 32) }.try_into().expect("32 bytes");
    Key::from_bytes(&bytes).ok()
}

unsafe fn bytes_at<'a>(bytes: *const u8, count: usize) -> &'a [u8] {
    if count == 0 {
        return &[];
    }
    assert!(!bytes.is_null(), "{count} bytes behind null");
    unsafe { std::slice::from_raw_parts(bytes, count) }
}

unsafe fn text_at(text: *const c_char) -> String {
    assert!(!text.is_null(), "a text is null");
    unsafe { CStr::from_ptr(text) }.to_str().expect("a text is UTF-8").to_owned()
}

unsafe fn optional_text_at(text: *const c_char) -> Option<String> {
    (!text.is_null()).then(|| unsafe { text_at(text) })
}

unsafe fn shared_at(shared: *const u8) -> Shared {
    Shared::new(unsafe { bytes_at(shared, Shared::BYTES) }.try_into().expect("as many as were asked for"))
}

unsafe fn link_at<'a>(link: *const TLLink) -> &'a TLLink {
    assert!(!link.is_null(), "the link is null");
    unsafe { &*link }
}

fn c_text(text: &str) -> Option<CString> {
    CString::new(text).ok()
}

fn give(bytes: Vec<u8>) -> TLBytes {
    let boxed = bytes.into_boxed_slice();
    let count = boxed.len();
    TLBytes { bytes: Box::into_raw(boxed).cast(), count }
}

impl Host for TLHost {
    fn asked(&self, question: Question) {
        let (Want::List(path) | Want::Read(path)) = question.want();
        // No path of the app's has a zero in it. Dropped, it is refused.
        let Some(path) = c_text(path) else { return };
        (self.asked)(self.context, Box::into_raw(Box::new(TLQuestion { question, path })));
    }

    fn joining(&self, newcomer: Newcomer) {
        (self.joining)(self.context, Box::into_raw(Box::new(TLNewcomer(newcomer))));
    }

    fn joined(&self, key: Key, outcome: Fault) {
        (self.joined)(self.context, key.as_bytes().as_ptr(), outcome);
    }

    fn knocked(&self) {
        (self.knocked)(self.context);
    }
}

/// # Safety
/// `bytes` came from here and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_bytes_free(bytes: TLBytes) {
    if !bytes.bytes.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(bytes.bytes, bytes.count)) });
    }
}

/// # Safety
/// `out` has room for 32 bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_make_secret(out: *mut u8) {
    let secret = crate::make_secret();
    unsafe { std::ptr::copy_nonoverlapping(secret.as_ptr(), out, 32) };
}

/// # Safety
/// `secret` is 32 bytes; `out` has room for 32.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_key(secret: *const u8, out: *mut u8) {
    let secret = unsafe { bytes_at(secret, 32) }.try_into().expect("32 bytes");
    unsafe { std::ptr::copy_nonoverlapping(crate::key(&secret).as_bytes().as_ptr(), out, 32) };
}

/// # Safety
/// `secret` is 32 bytes, `relay` a text, `shared` null or 48 bytes, and `host`
/// good until `tl_link_close` has called back.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_link_open(
    secret: *const u8,
    relay: *const c_char,
    shared: *const u8,
    host: TLHost,
    fault: *mut Fault,
) -> *mut TLLink {
    assert!(!fault.is_null(), "the fault out is null");
    let settings = Settings {
        secret: unsafe { bytes_at(secret, 32) }.try_into().expect("32 bytes"),
        relay: unsafe { text_at(relay) },
        shared: (!shared.is_null()).then(|| unsafe { shared_at(shared) }),
        relay_only: false,
    };
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .thread_name("tuberlink")
        .enable_all()
        .build()
        .expect("the system gives two threads");
    let (link, why) = match runtime.block_on(Link::open(settings, host)) {
        Ok(link) => (Box::into_raw(Box::new(TLLink { link, runtime })), Fault::None),
        Err(why) => (std::ptr::null_mut(), why),
    };
    unsafe { *fault = why };
    link
}

/// # Safety
/// `link` came from `tl_link_open` and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_link_close(link: *mut TLLink, context: *mut c_void, done: extern "C" fn(*mut c_void)) {
    assert!(!link.is_null(), "closing a null link");
    let TLLink { link, runtime } = *unsafe { Box::from_raw(link) };
    let context = Context(context);
    // A thread of its own: a runtime can't wait for its own end.
    std::thread::spawn(move || {
        runtime.block_on(link.close());
        drop(link);
        // Drops whatever was under way, and with it calls back. A name still
        // being looked up may outlast it, and calls nothing.
        runtime.shutdown_timeout(Duration::from_secs(1));
        done(context.pointer());
    });
}

/// # Safety
/// `link` is open. The text is freed with `tl_bytes_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_link_address(link: *const TLLink) -> TLBytes {
    let link = unsafe { link_at(link) };
    let _inside = link.runtime.enter();
    give(link.link.address().into_bytes())
}

/// # Safety
/// `link` is open; `others` is `count` of them. One whose key isn't a key is
/// left out: the site said it, and nobody can be reached by it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_link_set_others(link: *const TLLink, others: *const TLOther, count: usize) {
    assert!(count == 0 || !others.is_null(), "{count} iPads behind null");
    let others = if count == 0 { &[] } else { unsafe { std::slice::from_raw_parts(others, count) } };
    let others = others.iter().filter_map(|other| {
        let key = unsafe { key_at(other.key.as_ptr()) }?;
        Some(Other { key, address: unsafe { optional_text_at(other.address) } })
    });
    let link = unsafe { link_at(link) };
    let _inside = link.runtime.enter();
    link.link.set_others(others);
}

/// # Safety
/// `link` is open; `shared` is 48 bytes, or null for none.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_link_set_shared(link: *const TLLink, shared: *const u8) {
    let shared = (!shared.is_null()).then(|| unsafe { shared_at(shared) });
    unsafe { link_at(link) }.link.set_shared(shared);
}

/// # Safety
/// `link` is open.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_link_woke(link: *const TLLink) {
    let link = unsafe { link_at(link) };
    let woken = link.link.clone();
    link.runtime.spawn(async move { woken.woke().await });
}

/// Calls back exactly once: with what came of it, or, dropped unanswered as
/// the link closes, with `Fault::Offline`.
struct Once<T: FnOnce(Outcome)>(Option<T>);

enum Outcome {
    Files(Vec<File>),
    Bytes(Vec<u8>),
    Fault(Fault),
}

impl<T: FnOnce(Outcome)> Once<T> {
    fn call(mut self, outcome: Outcome) {
        self.0.take().expect("called once")(outcome);
    }
}

impl<T: FnOnce(Outcome)> Drop for Once<T> {
    fn drop(&mut self) {
        if let Some(callback) = self.0.take() {
            callback(Outcome::Fault(Fault::Offline));
        }
    }
}

type ListDone = extern "C" fn(*mut c_void, Fault, *const TLFile, usize);
type ReadDone = extern "C" fn(*mut c_void, Fault, TLBytes);

/// # Safety
/// `link` is open, `key` is 32 bytes and `folder` a text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_list(
    link: *const TLLink,
    key: *const u8,
    folder: *const c_char,
    context: *mut c_void,
    done: ListDone,
) {
    let (at, folder, key) = unsafe { (link_at(link), text_at(folder), key_at(key)) };
    let context = Context(context);
    let once = Once(Some(move |outcome| {
        let files = match outcome {
            Outcome::Files(files) => files,
            Outcome::Fault(why) => return done(context.pointer(), why, std::ptr::null(), 0),
            Outcome::Bytes(_) => unreachable!("a list is files"),
        };
        // A name with a zero in it is none of the app's.
        let texts: Vec<_> =
            files.iter().filter_map(|file| Some((c_text(&file.name)?, file.tag.as_deref().and_then(c_text)))).collect();
        let files: Vec<_> = texts
            .iter()
            .map(|(name, tag)| TLFile {
                name: name.as_ptr(),
                tag: tag.as_ref().map_or(std::ptr::null(), |tag| tag.as_ptr()),
            })
            .collect();
        done(context.pointer(), Fault::None, files.as_ptr(), files.len());
    }));
    let link = at.link.clone();
    at.runtime.spawn(async move {
        let answer = match key {
            Some(key) => link.list(key, &folder).await,
            None => Err(Fault::Stranger),
        };
        once.call(answer.map_or_else(Outcome::Fault, Outcome::Files));
    });
}

/// # Safety
/// `link` is open, `key` is 32 bytes and `path` a text. The bytes are the
/// app's to free, with `tl_bytes_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_read(
    link: *const TLLink,
    key: *const u8,
    path: *const c_char,
    context: *mut c_void,
    done: ReadDone,
) {
    let (at, path, key) = unsafe { (link_at(link), text_at(path), key_at(key)) };
    let link = at.link.clone();
    let once = bytes_once(context, done);
    at.runtime.spawn(async move {
        let answer = match key {
            Some(key) => link.read(key, &path).await,
            None => Err(Fault::Stranger),
        };
        once.call(answer.map_or_else(Outcome::Fault, Outcome::Bytes));
    });
}

fn bytes_once(context: *mut c_void, done: ReadDone) -> Once<impl FnOnce(Outcome) + Send> {
    let context = Context(context);
    Once(Some(move |outcome| match outcome {
        Outcome::Bytes(bytes) => done(context.pointer(), Fault::None, give(bytes)),
        Outcome::Fault(why) => done(context.pointer(), why, TLBytes { bytes: std::ptr::null_mut(), count: 0 }),
        Outcome::Files(_) => unreachable!("a file is bytes"),
    }))
}

// Being asked

/// Whether a list is wanted, and not a file.
///
/// # Safety
/// `question` came to `asked` and has not been answered.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_question_is_list(question: *const TLQuestion) -> bool {
    matches!(unsafe { &*question }.question.want(), Want::List(_))
}

/// The folder or the file, good until it is answered.
///
/// # Safety
/// `question` came to `asked` and has not been answered.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_question_path(question: *const TLQuestion) -> *const c_char {
    unsafe { &*question }.path.as_ptr()
}

/// # Safety
/// `question` came to `asked` and is not used again; `files` is `count` of
/// them.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_answer_files(question: *mut TLQuestion, files: *const TLFile, count: usize) {
    assert!(count == 0 || !files.is_null(), "{count} files behind null");
    let files = if count == 0 { &[] } else { unsafe { std::slice::from_raw_parts(files, count) } };
    let files = files
        .iter()
        .map(|file| unsafe { File { name: text_at(file.name), tag: optional_text_at(file.tag) } })
        .collect();
    unsafe { Box::from_raw(question) }.question.answer(Answer::Files(files));
}

/// # Safety
/// `question` came to `asked` and is not used again; `bytes` is `count` of
/// them, copied here.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_answer_bytes(question: *mut TLQuestion, bytes: *const u8, count: usize) {
    let bytes = unsafe { bytes_at(bytes, count) }.to_vec();
    unsafe { Box::from_raw(question) }.question.answer(Answer::Bytes(bytes));
}

/// # Safety
/// `question` came to `asked` and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_answer_missing(question: *mut TLQuestion) {
    unsafe { Box::from_raw(question) }.question.answer(Answer::Missing);
}

/// There is an answer and it can't be given.
///
/// # Safety
/// `question` came to `asked` and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_answer_refused(question: *mut TLQuestion) {
    drop(unsafe { Box::from_raw(question) });
}

// Letting one in

/// # Safety
/// `newcomer` came to `joining` and has had no answer; `out` has room for 32
/// bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_newcomer_key(newcomer: *const TLNewcomer, out: *mut u8) {
    let key = unsafe { &*newcomer }.0.key();
    unsafe { std::ptr::copy_nonoverlapping(key.as_bytes().as_ptr(), out, 32) };
}

/// # Safety
/// `newcomer` came to `joining` and has had no answer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_newcomer_code(newcomer: *const TLNewcomer) -> u32 {
    unsafe { &*newcomer }.0.code()
}

/// # Safety
/// `newcomer` came to `joining` and is not used again; `shared` is 48 bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_newcomer_let_in(newcomer: *mut TLNewcomer, shared: *const u8) {
    let shared = unsafe { shared_at(shared) };
    unsafe { Box::from_raw(newcomer) }.0.let_in(shared);
}

/// # Safety
/// `newcomer` came to `joining` and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_newcomer_turn_away(newcomer: *mut TLNewcomer) {
    drop(unsafe { Box::from_raw(newcomer) });
}

/// # Safety
/// `link` is open and `key` is 32 bytes. Both callbacks get `context`: `shown`
/// once at most, with the digits, and `done` once, always, with the 48 bytes
/// of the shared key or a fault.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_join(
    link: *const TLLink,
    key: *const u8,
    context: *mut c_void,
    shown: extern "C" fn(*mut c_void, u32),
    done: ReadDone,
) -> *mut TLJoin {
    let (at, key) = unsafe { (link_at(link), key_at(key)) };
    let link = at.link.clone();
    let join = Arc::new(TLJoin { confirmed: Notify::new(), called_off: Notify::new() });
    let held = join.clone();
    let once = bytes_once(context, done);
    let context = Context(context);
    at.runtime.spawn(async move {
        let whole = async {
            let joining: Joining = link.join(key.ok_or(Fault::Stranger)?).await?;
            shown(context.pointer(), joining.code());
            held.confirmed.notified().await;
            joining.confirm().await
        };
        let outcome = tokio::select! {
            outcome = whole => outcome,
            () = held.called_off.notified() => Err(Fault::Declined),
        };
        once.call(outcome.map_or_else(Outcome::Fault, |shared| Outcome::Bytes(shared.bytes().to_vec())));
    });
    Arc::into_raw(join).cast_mut()
}

/// The person says the digits match.
///
/// # Safety
/// `join` came from `tl_join` and has not been freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_join_confirm(join: *const TLJoin) {
    unsafe { &*join }.confirmed.notify_one();
}

/// Ends it, if it hasn't ended. `done` is still called.
///
/// # Safety
/// `join` came from `tl_join` and is not used again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tl_join_free(join: *mut TLJoin) {
    let join = unsafe { Arc::from_raw(join.cast_const()) };
    join.called_off.notify_one();
}
