//! The game's UI page in jsdom: its real `ui/` JS (and mods' JS and CSS) run in a Node
//! process with an emulated DOM (`jsdom/page.js`), for headless mod tests. No
//! layout, no paint, no input: what the page computes and calls, not what it shows.
//!
//! One line of JSON per message over the child's stdin and stdout. The game drives;
//! the page only answers, so nothing runs in it between the game's messages:
//! - `{"load": {}}` opens `coui://ui/main.html`, `{"tick": ms}` moves the page's clock
//!   (timers, animation frames, inserted scripts), `{"eval": code}` runs test code,
//!   `{"run": entry}` runs `engine._trigger` ([`Transport`]); each ends with `{"done": value}`.
//! - Meanwhile the page sends `{"call": [name, id, args...]}` for an `engine.call`,
//!   answered with `{"reply": reply}` or first with a nested `{"run": entry}`, as
//!   [`Transport::run`] nests; `{"file": url}`, answered with `{"text": text or null}`;
//!   `{"console": [level, text]}`, not answered.
//!
//! The page's clock moves only on ticks: a host ticks once per game frame by the
//! frame's time.

use std::cell::RefCell;
use std::io::{BufRead, BufReader, Write};
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::Arc;

use bb_ui::bridge::{Reply, Transport};
use bb_ui::coui::{UiFiles, url_to_path};
use bb_ui::json::Json;

/// The page's script, run by `node` (its `node_modules` beside it: `npm ci` there).
pub const PAGE_SCRIPT: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/jsdom/page.js");

/// A console line of the page: its level (`log`, `warn`, `error`, `uncaught`, `jsdom`)
/// and text.
pub type Console = dyn Fn(&str, &str);

/// The page process, as the game thread talks to it.
pub struct NodePage {
	child: RefCell<Child>,
	to_page: RefCell<ChildStdin>,
	from_page: RefCell<BufReader<ChildStdout>>,
	files: Arc<UiFiles>,
	console: Box<Console>,
}

fn object(key: &str, value: Json) -> Json {
	Json::Object(vec![(key.to_string(), value)])
}

impl NodePage {
	/// Start `node` (`BB_NODE`, else from `PATH`) on [`PAGE_SCRIPT`]. `files` serve its
	/// `coui://` URLs; `console` gets its console lines.
	pub fn start(files: Arc<UiFiles>, console: impl Fn(&str, &str) + 'static) -> Result<NodePage, String> {
		let node = std::env::var("BB_NODE").unwrap_or_else(|_| "node".into());
		let mut child = Command::new(&node)
			.arg(PAGE_SCRIPT)
			.stdin(Stdio::piped())
			.stdout(Stdio::piped())
			.stderr(Stdio::inherit())
			.spawn()
			.map_err(|e| format!("{node} {PAGE_SCRIPT}: {e}"))?;
		let to_page = child.stdin.take().ok_or("no stdin")?;
		let from_page = BufReader::new(child.stdout.take().ok_or("no stdout")?);
		Ok(NodePage {
			child: RefCell::new(child),
			to_page: RefCell::new(to_page),
			from_page: RefCell::new(from_page),
			files,
			console: Box::new(console),
		})
	}

	fn send(&self, message: &Json) -> Result<(), String> {
		let mut line = message.to_text();
		line.push('\n');
		self.to_page.borrow_mut().write_all(line.as_bytes()).map_err(|e| format!("to the page: {e}"))
	}

	fn receive(&self) -> Result<Json, String> {
		let mut line = String::new();
		let read = self.from_page.borrow_mut().read_line(&mut line).map_err(|e| format!("from the page: {e}"))?;
		if read == 0 {
			return Err("the page process exited".into());
		}
		Json::parse(&line).map_err(|e| format!("from the page: {e}: {line}"))
	}

	/// Send `message` and serve the page until it is done; its value.
	fn exchange(&self, message: Json, serve: &mut dyn FnMut(&Json) -> Reply) -> Result<Json, String> {
		self.send(&message)?;
		loop {
			let message = self.receive()?;
			if let Some(value) = message.get("done") {
				return Ok(value.clone());
			}
			if let Some(call) = message.get("call") {
				let reply = serve(call);
				self.send(&object("reply", reply.to_json()))?;
			} else if let Some(url) = message.get("file") {
				let text = url
					.as_str()
					.and_then(url_to_path)
					.and_then(|path| self.files.read(&path))
					.map_or(Json::Null, |bytes| Json::Str(String::from_utf8_lossy(&bytes).into_owned()));
				self.send(&object("text", text))?;
			} else if let Some(line) = message.get("console").and_then(Json::as_array) {
				let part = |i: usize| line.get(i).and_then(Json::as_str).unwrap_or("");
				(self.console)(part(0), part(1));
			} else {
				return Err(format!("unknown message from the page: {}", message.to_text()));
			}
		}
	}

	/// Open the page and run its scripts (it registers its screens on its first tick).
	pub fn load(&self, serve: &mut dyn FnMut(&Json) -> Reply) -> Result<(), String> {
		self.exchange(object("load", Json::Object(vec![])), serve).map(|_| ())
	}

	/// Move the page's clock by `ms` and run what fell due.
	pub fn tick(&self, ms: f64, serve: &mut dyn FnMut(&Json) -> Reply) -> Result<(), String> {
		self.exchange(object("tick", Json::Float(ms)), serve).map(|_| ())
	}

	/// Evaluate `code` in the page: its value as JSON, or what it threw.
	pub fn eval(&self, code: &str, serve: &mut dyn FnMut(&Json) -> Reply) -> Result<Result<Json, String>, String> {
		let result = self.exchange(object("eval", Json::Str(code.into())), serve)?;
		Ok(match (result.get("ok"), result.get("error")) {
			(Some(value), _) => Ok(value.clone()),
			(_, Some(error)) => Err(error.as_str().unwrap_or("?").to_string()),
			_ => Err(format!("bad eval result: {}", result.to_text())),
		})
	}

	/// End the page process (it writes its coverage, if asked to, as it exits).
	pub fn close(&self) {
		if self.send(&object("exit", Json::Null)).is_ok() {
			let _ = self.child.borrow_mut().wait();
		}
	}
}

impl Transport for NodePage {
	fn run(&self, entry: &Json, serve: &mut dyn FnMut(&Json) -> Reply) -> Result<(), String> {
		self.exchange(object("run", entry.clone()), serve).map(|_| ())
	}
}

impl Drop for NodePage {
	fn drop(&mut self) {
		let _ = self.child.get_mut().kill();
		let _ = self.child.get_mut().wait();
	}
}
