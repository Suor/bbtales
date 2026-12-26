//! Wall and CPU time on the lines that open and close a test: tests compare across envs by them.
use std::sync::LazyLock;
use std::time::Instant;

static START: LazyLock<Instant> = LazyLock::new(Instant::now);

/// The time counts from here; before any fork, for theirs to go on from it.
#[allow(dead_code)] // the windowed runner forks nothing
pub fn start() {
	LazyLock::force(&START);
}

pub fn row(text: String) -> String {
	if !text.starts_with("BBTALES_BEGIN ") && !text.starts_with("BBTALES_END ") {
		return text;
	}
	format!("{text} @ wall={:.3} cpu={:.3}", START.elapsed().as_secs_f64(), cpu())
}

/// This process's user + system time, all threads.
fn cpu() -> f64 {
	let stat = std::fs::read_to_string("/proc/self/stat").unwrap_or_default();
	// After the command's `)`: utime and stime are the 12th and 13th fields, in 100ths of a second.
	let f: Vec<f64> = stat.rsplit_once(')').map_or("", |x| x.1).split_whitespace().map(|x| x.parse().unwrap_or(0.0)).collect();
	(f.get(11).unwrap_or(&0.0) + f.get(12).unwrap_or(&0.0)) / 100.0
}
