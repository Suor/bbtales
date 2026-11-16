//! The real time a frame is given: 1/fps, so runs go fast and the same way each time; but a frame the scripts spend
//! long in (a world's generation, a load) spans seconds of real time in the original, whose clock is the wall's, so
//! what they schedule on it (an origin's intro, 1 s in) is due by the next frame. That span is a constant here, so a
//! launch still repeats.
use std::cell::Cell;
use std::time::{Duration, Instant};

/// Under a load's frame here (0.43 s measured), well over a battle's or a world day's (rough estimate).
const LONG: Duration = Duration::from_millis(250);
/// The original's world generation, ~13 s measured.
const LONG_MS: f64 = 13_000.0;

pub struct RealTime {
	frame_ms: f64,
	owed_ms: Cell<f64>,
}

impl RealTime {
	pub fn new(frame_ms: f64) -> Self {
		Self { frame_ms, owed_ms: Cell::new(0.0) }
	}

	/// Runs `frame` with the real time this frame is given (ms).
	pub fn frame<T>(&self, frame: impl FnOnce(f64) -> T) -> T {
		let delta = self.frame_ms.max(self.owed_ms.take());
		let started = Instant::now();
		let r = frame(delta);
		if started.elapsed() >= LONG {
			self.owed_ms.set(LONG_MS);
		}
		r
	}
}
