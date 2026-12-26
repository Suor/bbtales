//! A test in a copy of the launch's process: it starts from the campaign as loaded and leaves no
//! trace, for the tens of ms a fork takes against a load's half a second.
use std::sync::atomic::{AtomicI32, Ordering};

unsafe extern "C" {
	fn fork() -> i32;
	fn waitpid(pid: i32, status: *mut i32, options: i32) -> i32;
	fn _exit(code: i32) -> !;
	fn kill(pid: i32, signal: i32) -> i32;
	fn getpid() -> i32;
}

/// How many forks deep this process is.
static DEPTH: AtomicI32 = AtomicI32::new(0);

/// A test's own fork has ended the test: the processes it was made from say no more of it.
const TEST_ENDED: i32 = 3;

pub fn is_child() -> bool {
	DEPTH.load(Ordering::Relaxed) > 0
}

/// The fork's test is over.
pub fn end_test() -> ! {
	exit(if DEPTH.load(Ordering::Relaxed) > 1 { TEST_ENDED } else { 0 })
}

/// Without what the process does at its exit: the files are the launch's too.
pub fn exit(code: i32) -> ! {
	unsafe { _exit(code) }
}

/// True in the fork, which runs `watchdog`, a fork having none of the threads; false once it is
/// over.
/// A fork that failed ends the launch the same way.
pub fn run_in_child(watchdog: impl FnOnce() + Send + 'static) -> bool {
	let pid = unsafe { fork() };
	assert!(pid >= 0, "fork: {}", std::io::Error::last_os_error());
	if pid == 0 {
		DEPTH.fetch_add(1, Ordering::Relaxed);
		std::thread::spawn(watchdog);
		return true;
	}
	let mut status = 0;
	while unsafe { waitpid(pid, &mut status, 0) } != pid {}
	let signal = status & 0x7f;
	if signal != 0 {
		unsafe { kill(getpid(), signal) };
	}
	let code = status >> 8 & 0xff;
	if code == TEST_ENDED {
		end_test();
	}
	if code != 0 {
		exit(code);
	}
	false
}
