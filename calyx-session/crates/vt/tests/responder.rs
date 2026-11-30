//! Tests 17 and 18 (spec): `Terminal::set_responder`'s contract for
//! detached-mode query responses (DSR 6 cursor-position report here;
//! DA1/DECRQM are the same contract, not re-tested per-sequence).

use std::cell::RefCell;
use std::rc::Rc;

use vt::Terminal;

const SCROLLBACK_BYTES: u32 = 1024 * 1024;

#[test]
fn set_responder_receives_dsr6_cursor_position_report() {
    let mut t = Terminal::new(80, 24, SCROLLBACK_BYTES).expect("create terminal");
    // Move the cursor to a known, non-origin position before the query
    // so the reported coordinates can't pass by accident from a
    // default/zeroed cursor.
    t.feed(b"\x1b[5;10H")
        .expect("feed CUP to position the cursor");
    let (row, col) = t.cursor_pos().expect("cursor pos after CUP");
    assert_eq!(
        (row, col),
        (4, 9),
        "sanity: CUP 5;10 should be 0-indexed (4, 9)"
    );

    let received: Rc<RefCell<Vec<u8>>> = Rc::new(RefCell::new(Vec::new()));
    let received_in_closure = Rc::clone(&received);
    t.set_responder(move |bytes: &[u8]| {
        received_in_closure.borrow_mut().extend_from_slice(bytes);
    });

    t.feed(b"\x1b[6n")
        .expect("feed DSR 6 (cursor position report request)");

    let response = received.borrow().clone();
    let expected = format!("\x1b[{};{}R", row + 1, col + 1);
    assert_eq!(
        response,
        expected.into_bytes(),
        "responder should receive a CPR reply matching the 1-indexed cursor position"
    );
}

// ==================== P2 review item 11 ====================
//
// Query-class coverage beyond DSR 6: OSC 11 (background color query)
// and CSI ?u (kitty keyboard protocol query) must also produce a
// responder callback. DSR `?996` (color scheme) is deliberately not
// tested here: a real terminal that never requested dark/light
// notifications correctly stays silent to it, so "no response" is the
// right behavior there, not a bug.

#[test]
fn set_responder_receives_osc11_background_color_query_response() {
    let mut t = Terminal::new(80, 24, SCROLLBACK_BYTES).expect("create terminal");

    let received: Rc<RefCell<Vec<u8>>> = Rc::new(RefCell::new(Vec::new()));
    let received_in_closure = Rc::clone(&received);
    t.set_responder(move |bytes: &[u8]| {
        received_in_closure.borrow_mut().extend_from_slice(bytes);
    });

    t.feed(b"\x1b]11;?\x07")
        .expect("feed OSC 11 (background color query)");

    let response = received.borrow().clone();
    assert!(
        !response.is_empty(),
        "responder should receive an OSC 11 background-color reply, got no bytes at all"
    );
    let text = String::from_utf8_lossy(&response);
    assert!(
        text.starts_with("\u{1b}]11;"),
        "OSC 11 reply should start with the OSC 11 introducer, got {text:?}"
    );
}

#[test]
fn set_responder_receives_kitty_keyboard_query_response() {
    let mut t = Terminal::new(80, 24, SCROLLBACK_BYTES).expect("create terminal");

    let received: Rc<RefCell<Vec<u8>>> = Rc::new(RefCell::new(Vec::new()));
    let received_in_closure = Rc::clone(&received);
    t.set_responder(move |bytes: &[u8]| {
        received_in_closure.borrow_mut().extend_from_slice(bytes);
    });

    t.feed(b"\x1b[?u")
        .expect("feed CSI ?u (kitty keyboard protocol query)");

    let response = received.borrow().clone();
    assert!(
        !response.is_empty(),
        "responder should receive a kitty keyboard protocol reply, got no bytes at all"
    );
    let text = String::from_utf8_lossy(&response);
    assert!(
        text.starts_with("\u{1b}[?") && text.ends_with('u'),
        "kitty keyboard query reply should look like CSI ? <flags> u, got {text:?}"
    );
}

#[test]
fn feed_with_dsr6_and_no_responder_registered_does_not_panic() {
    let mut t = Terminal::new(80, 24, SCROLLBACK_BYTES).expect("create terminal");
    // No `set_responder` call at all: the query must be silently
    // ignored rather than panicking or erroring.
    let result = t.feed(b"\x1b[6n");
    assert!(
        result.is_ok(),
        "feed should tolerate a query sequence with no responder registered, got {result:?}"
    );
}

// ==================== ghostty 1.4 queries ====================
//
// Queries ghostty 1.4 added (DECXCPR, CSI 19 t, CSI ? 998 n, DEC mode
// 2033). A detached session has no client, so the answers match what
// ghostty's own handler gives when no surface is visible.

fn terminal_with_recorder() -> (Terminal, Rc<RefCell<Vec<u8>>>) {
    let mut t = Terminal::new(80, 24, SCROLLBACK_BYTES).expect("create terminal");
    let received: Rc<RefCell<Vec<u8>>> = Rc::new(RefCell::new(Vec::new()));
    let sink = Rc::clone(&received);
    t.set_responder(move |bytes: &[u8]| sink.borrow_mut().extend_from_slice(bytes));
    (t, received)
}

#[test]
fn responder_answers_decxcpr_without_origin_mode() {
    let (mut t, received) = terminal_with_recorder();
    t.feed(b"\x1b[5;10H").expect("feed CUP");
    t.feed(b"\x1b[?6n").expect("feed DECXCPR");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?5;10;1R");
}

#[test]
fn responder_answers_decxcpr_relative_to_region_in_origin_mode() {
    let (mut t, received) = terminal_with_recorder();
    // Region rows 5..20, origin mode on, then CUP 3;4 is relative to the
    // region: absolute row 7, but the report must say row 3.
    t.feed(b"\x1b[5;20r\x1b[?6h\x1b[3;4H")
        .expect("feed DECSTBM, DECOM, CUP");
    let (row, col) = t.cursor_pos().expect("cursor pos");
    assert_eq!((row, col), (6, 3), "sanity: absolute cursor position");
    t.feed(b"\x1b[?6n").expect("feed DECXCPR");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?3;4;1R");
    // The plain CPR shares the calculation and must agree.
    received.borrow_mut().clear();
    t.feed(b"\x1b[6n").expect("feed CPR");
    assert_eq!(received.borrow().as_slice(), b"\x1b[3;4R");
}

#[test]
fn responder_answers_csi_19_t_with_text_area_size() {
    let (mut t, received) = terminal_with_recorder();
    t.feed(b"\x1b[19t").expect("feed CSI 19 t");
    assert_eq!(received.borrow().as_slice(), b"\x1b[9;24;80t");
}

#[test]
fn responder_answers_visibility_query_as_not_visible() {
    let (mut t, received) = terminal_with_recorder();
    t.feed(b"\x1b[?998n").expect("feed CSI ? 998 n");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?999;2n");
}

#[test]
fn responder_reports_visibility_when_mode_2033_is_enabled() {
    let (mut t, received) = terminal_with_recorder();
    t.feed(b"\x1b[?2033h").expect("feed DECSET 2033");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?999;2n");
    // The mode itself is still recorded (DECRQM: set = 1).
    received.borrow_mut().clear();
    t.feed(b"\x1b[?2033$p").expect("feed DECRQM 2033");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?2033;1$y");
    // Disabling reports nothing.
    received.borrow_mut().clear();
    t.feed(b"\x1b[?2033l").expect("feed DECRST 2033");
    assert!(received.borrow().is_empty(), "DECRST 2033 must not answer");
}

#[test]
fn responder_reports_visibility_when_xtrestore_brings_mode_2033_back_on() {
    let (mut t, received) = terminal_with_recorder();
    t.feed(b"\x1b[?2033h").expect("DECSET 2033");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?999;2n");
    received.borrow_mut().clear();
    // XTSAVE records the enabled value; saving never answers.
    t.feed(b"\x1b[?2033s").expect("XTSAVE 2033");
    assert!(received.borrow().is_empty(), "XTSAVE must not answer");
    t.feed(b"\x1b[?2033l").expect("DECRST 2033");
    assert!(received.borrow().is_empty(), "DECRST must not answer");
    // XTRESTORE re-enables the mode and, as ghostty does, reports.
    t.feed(b"\x1b[?2033r").expect("XTRESTORE 2033");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?999;2n");
    received.borrow_mut().clear();
    t.feed(b"\x1b[?2033$p").expect("DECRQM 2033");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?2033;1$y");
}

#[test]
fn responder_stays_silent_when_xtrestore_brings_mode_2033_back_off() {
    let (mut t, received) = terminal_with_recorder();
    t.feed(b"\x1b[?2033s").expect("XTSAVE 2033 while disabled");
    t.feed(b"\x1b[?2033h").expect("DECSET 2033");
    received.borrow_mut().clear();
    t.feed(b"\x1b[?2033r").expect("XTRESTORE 2033");
    assert!(
        received.borrow().is_empty(),
        "restoring a disabled value must not answer, got {:?}",
        received.borrow()
    );
    t.feed(b"\x1b[?2033$p").expect("DECRQM 2033");
    assert_eq!(received.borrow().as_slice(), b"\x1b[?2033;2$y");
}

#[test]
fn cleared_responder_answers_none_of_the_1_4_queries() {
    let (mut t, received) = terminal_with_recorder();
    t.clear_responder();
    t.feed(b"\x1b[?6n\x1b[19t\x1b[?998n\x1b[?2033h")
        .expect("feed queries without a responder");
    assert!(
        received.borrow().is_empty(),
        "no responder registered, but got {:?}",
        received.borrow()
    );
}
