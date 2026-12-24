//! The real time a frame is given: 1/fps, so runs go fast and the same way each time; but a world's generation or load
//! spans seconds of real time in the original, whose clock is the wall's, so what the scripts schedule on it (an
//! origin's intro, 1 s in) is due by the next frame. The scripts' calls tell such a frame, not the wall clock: a busy
//! machine takes as long over an AI's turn.
use std::cell::Cell;
use std::rc::Rc;

use squirrel::{SQVM, SqTable};

/// The original's world generation, ~13 s measured.
const LONG_MS: f64 = 13_000.0;

/// Run once the natives are there: a generation resizes the world, a load goes through `World.load`.
pub const WATCH_WORLD: &str = r#"
foreach (name in ["resizeScene", "load"]) {
	local native = ::World[name];
	::World[name] = function (...) {
		::__worldMade();
		vargv.insert(0, this);
		return native.acall(vargv);
	};
}
"#;

pub struct RealTime {
	frame_ms: f64,
	owed_ms: Rc<Cell<f64>>,
}

impl RealTime {
	pub fn new(frame_ms: f64, vm: &mut SQVM) -> Self {
		let owed_ms = Rc::new(Cell::new(0.0));
		let owed = owed_ms.clone();
		let made = vm.make_closure(move || owed.set(LONG_MS));
		SqTable::root(vm).set("__worldMade", made);
		Self { frame_ms, owed_ms }
	}

	/// The real time the next frame is given (ms).
	pub fn next_frame(&self) -> f64 {
		self.frame_ms.max(self.owed_ms.take())
	}
}
