//! Pins that `attach --create --initial-cols/--initial-rows` does not
//! leave the session at that size when the attaching tty is a different
//! size. Calyx passes the focused pane's grid for a new tab, which for a
//! tab opened from a split pane is narrower than the new full-width tab;
//! the tty is already at its final size by then, so no SIGWINCH follows,
//! and the shell would keep the stale width (its line editor then
//! mis-wraps long lines) until the window was next resized.

use std::io::Read;
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use nix::pty::{openpty, Winsize};

mod common;
use common::{bin, spawn_foreground_daemon};

#[test]
fn attach_reconciles_the_session_size_with_the_ttys_real_size() {
    let tempdir = tempfile::tempdir().expect("create scratch tempdir");
    let runtime_dir = tempdir.path().join("run");
    let state_dir = tempdir.path().join("state");
    let cwd_dir = tempdir.path().join("cwd");
    std::fs::create_dir_all(&cwd_dir).expect("create scratch cwd dir");
    let _guard = spawn_foreground_daemon(&runtime_dir, &state_dir, |_| {}, String::new);

    // The attaching tty is 180x42; the explicit initial grid says 91x42.
    let winsize = Winsize {
        ws_row: 42,
        ws_col: 180,
        ws_xpixel: 0,
        ws_ypixel: 0,
    };
    let pty = openpty(Some(&winsize), None).expect("open a pty");

    // Drain the master concurrently: output still buffered when the last
    // slave closes is not guaranteed to stay readable.
    let output = Arc::new(Mutex::new(Vec::new()));
    {
        let output = Arc::clone(&output);
        let mut master = std::fs::File::from(pty.master);
        thread::spawn(move || {
            let mut buf = [0u8; 4096];
            while let Ok(n) = master.read(&mut buf) {
                if n == 0 {
                    break;
                }
                output.lock().unwrap().extend_from_slice(&buf[..n]);
            }
        });
    }

    let mut child = Command::new(bin())
        .args(["--runtime-dir", runtime_dir.to_str().unwrap()])
        .args(["--state-dir", state_dir.to_str().unwrap()])
        .args([
            "attach",
            "01J-cli-attach-initial-size-sync",
            "--create",
            "--initial-cols",
            "91",
            "--initial-rows",
            "42",
            "--cwd",
            cwd_dir.to_str().unwrap(),
            "--argv",
            "/bin/sh",
            "--argv",
            "-c",
            "--argv",
            "sleep 0.5; echo SIZE=$(stty size)",
        ])
        .env_remove("GHOSTTY_RESOURCES_DIR")
        .stdin(Stdio::from(pty.slave.try_clone().expect("clone slave")))
        .stdout(Stdio::from(pty.slave.try_clone().expect("clone slave")))
        .stderr(Stdio::null())
        .spawn()
        .expect("spawn `calyx-session attach`");
    drop(pty.slave);

    // Nothing else sends this client a SIGWINCH: the size must be
    // reconciled by the attach itself.
    let status = child.wait().expect("wait for attach");
    assert_eq!(status.code(), Some(0), "attach should exit 0, got {status:?}");

    let deadline = Instant::now() + Duration::from_secs(3);
    while Instant::now() < deadline
        && !String::from_utf8_lossy(&output.lock().unwrap()).contains("SIZE=")
    {
        thread::sleep(Duration::from_millis(50));
    }
    let output = String::from_utf8_lossy(&output.lock().unwrap()).into_owned();
    assert!(
        output.contains("SIZE=42 180"),
        "the session's pty should have been resized to the tty's 42x180, got: {output:?}"
    );
}
