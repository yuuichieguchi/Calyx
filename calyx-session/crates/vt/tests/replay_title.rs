//! Integration tests for the window title (OSC 2) in `Terminal::render_replay`.
//!
//! The replay must carry the title the shell set, before OSC 7: a client
//! that has not received a title falls back to the OSC 7 path as its title.

use vt::Terminal;

const SCROLLBACK_BYTES: u32 = 8 * 1024 * 1024;
const OSC2_TILDE: &[u8] = b"\x1b]2;~\x1b\\";
const OSC7: &[u8] = b"\x1b]7;";

fn new_terminal() -> Terminal {
    Terminal::new(80, 24, SCROLLBACK_BYTES).expect("create terminal")
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack.windows(needle.len()).position(|w| w == needle)
}

fn contains_osc2(replay: &[u8]) -> bool {
    find(replay, b"\x1b]2;").is_some()
}

#[test]
fn replay_emits_title_before_osc7() {
    let mut t = new_terminal();
    t.feed(b"\x1b]2;~\x07\x1b]7;file://h/Users/x\x07")
        .expect("feed");
    let replay = t.render_replay().expect("render replay");

    let title_at = find(&replay, OSC2_TILDE).expect("replay must contain ESC]2;~ESC\\");
    let pwd_at = find(&replay, OSC7).expect("replay must contain OSC 7");
    assert!(title_at < pwd_at, "OSC 2 must precede OSC 7: {replay:?}");
}

#[test]
fn replay_without_title_has_no_osc2() {
    let mut t = new_terminal();
    t.feed(b"\x1b]7;file://h/Users/x\x07hello").expect("feed");
    let replay = t.render_replay().expect("render replay");
    assert!(!contains_osc2(&replay), "unexpected OSC 2: {replay:?}");
}

#[test]
fn replay_after_empty_title_has_no_osc2() {
    let mut t = new_terminal();
    t.feed(b"\x1b]2;~\x07\x1b]2;\x07\x1b]7;file://h/Users/x\x07")
        .expect("feed");
    let replay = t.render_replay().expect("render replay");
    assert!(!contains_osc2(&replay), "unexpected OSC 2: {replay:?}");
}

#[test]
fn replayed_title_survives_another_replay() {
    let mut a = new_terminal();
    a.feed(b"\x1b]2;~\x07\x1b]7;file://h/Users/x\x07")
        .expect("feed");
    let replay_a = a.render_replay().expect("render replay A");

    let mut b = new_terminal();
    b.feed(&replay_a).expect("feed replay into B");
    let replay_b = b.render_replay().expect("render replay B");

    assert!(
        find(&replay_b, OSC2_TILDE).is_some(),
        "title lost on second replay: {replay_b:?}"
    );
    assert_eq!(replay_a, replay_b, "replay is not stable across re-feeding");
}

#[test]
fn replay_osc7_is_exact_url_without_nul() {
    let mut t = new_terminal();
    t.feed(b"\x1b]7;file://h/Users/x\x07").expect("feed");
    let replay = t.render_replay().expect("render replay");

    assert!(!replay.contains(&0), "replay contains NUL: {replay:?}");
    let start = find(&replay, OSC7).expect("replay must contain OSC 7") + OSC7.len();
    let len = find(&replay[start..], b"\x1b\\").expect("OSC 7 must end with ST");
    assert_eq!(&replay[start..start + len], b"file://h/Users/x");
}
