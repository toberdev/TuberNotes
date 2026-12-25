//! The same through the C boundary, as the app will use it.

mod common;

use std::{
    ffi::{CStr, CString, c_char, c_void},
    sync::mpsc::{Receiver, Sender, channel},
    time::Duration,
};

use common::{Files, SHARED, key, secret};
use tuberlink::{Answer, Fault, Want, ffi::*};

const SOON: Duration = Duration::from_secs(15);

struct Context {
    files: Files,
    joining: Sender<usize>,
    joined: Sender<Fault>,
}

extern "C" fn asked(context: *mut c_void, question: *mut TLQuestion) {
    let context = unsafe { &*context.cast::<Context>() };
    let path = unsafe { CStr::from_ptr(tl_question_path(question)) }.to_str().unwrap().to_owned();
    if path == "broken" {
        return unsafe { tl_answer_refused(question) };
    }
    let want = if unsafe { tl_question_is_list(question) } { Want::List(path) } else { Want::Read(path) };
    match common::answer(&context.files, &want) {
        Answer::Files(files) => {
            let names: Vec<_> = files.iter().map(|file| CString::new(file.name.as_str()).unwrap()).collect();
            let files: Vec<_> =
                names.iter().map(|name| TLFile { name: name.as_ptr(), tag: std::ptr::null() }).collect();
            unsafe { tl_answer_files(question, files.as_ptr(), files.len()) };
        }
        Answer::Bytes(bytes) => unsafe { tl_answer_bytes(question, bytes.as_ptr(), bytes.len()) },
        Answer::Missing => unsafe { tl_answer_missing(question) },
    }
}

extern "C" fn joining(context: *mut c_void, newcomer: *mut TLNewcomer) {
    unsafe { &*context.cast::<Context>() }.joining.send(newcomer as usize).unwrap();
}

extern "C" fn joined(context: *mut c_void, _: *const u8, outcome: Fault) {
    unsafe { &*context.cast::<Context>() }.joined.send(outcome).unwrap();
}

extern "C" fn knocked(_: *mut c_void) {}

struct Pad {
    link: *mut TLLink,
    context: *mut Context,
    files: Files,
    joining: Receiver<usize>,
    joined: Receiver<Fault>,
}

impl Pad {
    fn open(n: u8, relay: &str, shared: Option<[u8; 48]>) -> Self {
        let (files, (to_joining, joining_), (to_joined, joined_)) = (Files::default(), channel(), channel());
        let context = Box::into_raw(Box::new(Context { files: files.clone(), joining: to_joining, joined: to_joined }));
        let host = TLHost { context: context.cast(), asked, joining, joined, knocked };
        let relay = CString::new(relay).unwrap();
        let shared = shared.as_ref().map_or(std::ptr::null(), |shared| shared.as_ptr());
        let mut fault = Fault::Busy;
        let link = unsafe { tl_link_open(secret(n).as_ptr(), relay.as_ptr(), shared, host, &mut fault) };
        assert_eq!(fault, Fault::None);
        Self { link, context, files, joining: joining_, joined: joined_ }
    }

    fn address(&self) -> CString {
        let bytes = unsafe { tl_link_address(self.link) };
        let text = CString::new(unsafe { std::slice::from_raw_parts(bytes.bytes, bytes.count) }).unwrap();
        unsafe { tl_bytes_free(bytes) };
        text
    }

    fn knows(&self, n: u8, address: &CStr) {
        let other = TLOther { key: *key(n).as_bytes(), address: address.as_ptr() };
        unsafe { tl_link_set_others(self.link, &other, 1) };
    }

    fn read(&self, n: u8, path: &str) -> (Fault, Vec<u8>) {
        let (to, from) = channel::<(Fault, Vec<u8>)>();
        let path = CString::new(path).unwrap();
        let context = Box::into_raw(Box::new(to)).cast();
        unsafe { tl_read(self.link, key(n).as_bytes().as_ptr(), path.as_ptr(), context, came) };
        from.recv_timeout(SOON).unwrap()
    }

    fn close(self) {
        let (to, from) = channel::<()>();
        unsafe { tl_link_close(self.link, Box::into_raw(Box::new(to)).cast(), closed) };
        from.recv_timeout(SOON).unwrap();
        drop(unsafe { Box::from_raw(self.context) });
    }
}

extern "C" fn came(context: *mut c_void, fault: Fault, bytes: TLBytes) {
    let to = unsafe { Box::from_raw(context.cast::<Sender<(Fault, Vec<u8>)>>()) };
    let held = if bytes.bytes.is_null() {
        vec![]
    } else {
        unsafe { std::slice::from_raw_parts(bytes.bytes, bytes.count) }.to_vec()
    };
    unsafe { tl_bytes_free(bytes) };
    to.send((fault, held)).unwrap();
}

extern "C" fn listed(context: *mut c_void, fault: Fault, files: *const TLFile, count: usize) {
    let to = unsafe { Box::from_raw(context.cast::<Sender<(Fault, Vec<String>)>>()) };
    let files = if count == 0 { &[] } else { unsafe { std::slice::from_raw_parts(files, count) } };
    let names = files.iter().map(|file| unsafe { CStr::from_ptr(file.name as *const c_char) }.to_str().unwrap().into());
    to.send((fault, names.collect())).unwrap();
}

extern "C" fn closed(context: *mut c_void) {
    unsafe { Box::from_raw(context.cast::<Sender<()>>()) }.send(()).unwrap();
}

struct JoinContext {
    shown: Sender<u32>,
    done: Sender<(Fault, Vec<u8>)>,
}

extern "C" fn shown(context: *mut c_void, code: u32) {
    unsafe { &*context.cast::<JoinContext>() }.shown.send(code).unwrap();
}

extern "C" fn let_in(context: *mut c_void, fault: Fault, shared: TLBytes) {
    let done = unsafe { Box::from_raw(context.cast::<JoinContext>()) }.done;
    came(Box::into_raw(Box::new(done)).cast(), fault, shared);
}

#[test]
fn a_new_ipad_is_let_in_and_reads() {
    let (old, new) = (Pad::open(1, "http://127.0.0.1:9", Some(SHARED)), Pad::open(2, "http://127.0.0.1:9", None));
    old.knows(2, &new.address());
    new.knows(1, &old.address());
    old.files.lock().unwrap().insert("Devices/A".into(), b"head".to_vec());
    assert_eq!(new.read(1, "Devices/A").0, Fault::Stranger);

    let ((shown_, digits), (done, outcome)) = (channel(), channel());
    let context = Box::into_raw(Box::new(JoinContext { shown: shown_, done })).cast();
    let join = unsafe { tl_join(new.link, key(1).as_bytes().as_ptr(), context, shown, let_in) };
    let code = digits.recv_timeout(SOON).unwrap();
    let newcomer = old.joining.recv_timeout(SOON).unwrap() as *mut TLNewcomer;
    let mut who = [0; 32];
    unsafe { tl_newcomer_key(newcomer, who.as_mut_ptr()) };
    assert_eq!(&who, key(2).as_bytes());
    assert_eq!(unsafe { tl_newcomer_code(newcomer) }, code);
    unsafe { tl_newcomer_let_in(newcomer, SHARED.as_ptr()) };
    unsafe { tl_join_confirm(join) };
    let (fault, shared) = outcome.recv_timeout(SOON).unwrap();
    assert_eq!((fault, shared.as_slice()), (Fault::None, SHARED.as_slice()));
    unsafe { tl_join_free(join) };
    assert_eq!(old.joined.recv_timeout(SOON), Ok(Fault::None));

    unsafe { tl_link_set_shared(new.link, shared.as_ptr()) };
    assert_eq!(new.read(1, "Devices/A"), (Fault::None, b"head".to_vec()));
    assert_eq!(new.read(1, "Devices/B"), (Fault::Missing, vec![]));
    assert_eq!(new.read(1, "broken"), (Fault::Refused, vec![]));
    let (to, from) = channel::<(Fault, Vec<String>)>();
    let folder = CString::new("Devices").unwrap();
    let context = Box::into_raw(Box::new(to)).cast();
    unsafe { tl_list(new.link, key(1).as_bytes().as_ptr(), folder.as_ptr(), context, listed) };
    assert_eq!(from.recv_timeout(SOON).unwrap(), (Fault::None, vec!["A".to_owned()]));

    // Called off before anybody has said a word: it still ends, once.
    let ((shown_, digits), (done, outcome)) = (channel(), channel());
    let context = Box::into_raw(Box::new(JoinContext { shown: shown_, done })).cast();
    let join = unsafe { tl_join(new.link, key(1).as_bytes().as_ptr(), context, shown, let_in) };
    digits.recv_timeout(SOON).unwrap();
    unsafe { tl_join_free(join) };
    assert_eq!(outcome.recv_timeout(SOON).unwrap().0, Fault::Declined);
    unsafe { tl_newcomer_turn_away(old.joining.recv_timeout(SOON).unwrap() as *mut TLNewcomer) };
    assert_eq!(old.joined.recv_timeout(SOON), Ok(Fault::Declined));

    // Closing ends what is under way, and calls back for it first.
    let (to, from) = channel::<(Fault, Vec<u8>)>();
    let path = CString::new("Devices/A").unwrap();
    let context = Box::into_raw(Box::new(to)).cast();
    old.close();
    unsafe { tl_read(new.link, key(1).as_bytes().as_ptr(), path.as_ptr(), context, came) };
    new.close();
    assert_eq!(from.try_recv().unwrap().0, Fault::Offline);
}

#[test]
fn a_relay_that_is_no_address_is_refused() {
    let host = TLHost { context: std::ptr::null_mut(), asked, joining, joined, knocked };
    let mut fault = Fault::None;
    let relay = CString::new("not an address").unwrap();
    let link = unsafe { tl_link_open(secret(1).as_ptr(), relay.as_ptr(), std::ptr::null(), host, &mut fault) };
    assert!(link.is_null());
    assert_eq!(fault, Fault::Refused);
}

/// The header is written by hand.
#[test]
fn the_header_names_every_function_and_no_other() {
    let names = |text: &str, before: &str| -> std::collections::BTreeSet<String> {
        text.split(before)
            .skip(1)
            .filter_map(|rest| rest.split_once('(').map(|(name, _)| name.trim_start_matches('*').to_owned()))
            .filter(|name| name.chars().all(|c| c.is_ascii_lowercase() || c == '_'))
            .map(|name| format!("tl_{name}"))
            .collect()
    };
    let header: String =
        include_str!("../include/tuberlink.h").lines().filter(|line| !line.trim_start().starts_with("//")).collect();
    let code = names(include_str!("../src/ffi.rs"), "extern \"C\" fn tl_");
    assert!(code.len() > 20);
    assert_eq!(names(&header, "tl_"), code);
}
