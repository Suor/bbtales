//! Headless scenario runner for mod tests (driven by the bbtales runner's `bbtales.py`).
//!
//! ```text
//! bbtales --data DIR --out events.log [--logs DIR] [--saves DIR] [--mod a.zip]...
//!        [--script file.nut | --tale NAME tale.nut]... [--mode menu|campaign] [--seed S] [--origin scenario.x]
//!        [--timeout SECS] [--fps 62.5] [--max-frames N] [--load SAVE | --snapshot SAVE]
//! ```
//!
//! Mounts only the `data_*.dat` of `--data` plus the given mod zips, boots the main menu,
//! runs every `--script` and `--tale` there (each compiled on its own, with the game's f32 math), then,
//! in campaign mode, starts a campaign through the menu (`::__Tales.newCampaign()` /
//! `::__Tales.startCampaign()`), runs past the origin's intro and calls
//! `::__Tales.onCampaignStarted()`. `--load SAVE` loads that save through the main menu instead
//! of starting a campaign; `--snapshot SAVE` saves the campaign as started (paused, past the
//! intro). Then `::__Tales.start()` and frames until `::__Tales.Finished`, calling
//! `::__Tales.tick()` after each (and `::__Tales.tickFailed(msg)` when it raises).
//!
//! Every log row goes to `--out` as `ROW <class> <tag> <text>`, every uncaught script
//! error as `SCRIPT_ERROR <message>` followed by `  at` lines; runner lines start with
//! `RUNNER`. Exit codes: 0 the scripts finished, 2 a script failed to load or the game to
//! boot, 3 a frame failed, 124 timeout.

use std::io::Write;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use bb_engine::{harness, tactical_player};
use squirrel::{ErrorValue, FromArg, SQVM, SqStrongRef, SqTable};
use squirrel_bb::html_log;

#[path = "../real_time.rs"]
mod real_time;
#[path = "../stamp.rs"]
mod stamp;
#[cfg(unix)]
#[path = "../fork.rs"]
mod fork;

const IN_WORLD: &str = "(\"State\" in ::World) && ::World.State != null && ::World.State.getPlayer() != null && !::LoadingScreen.isVisible()";
const MSU_SETTINGS: &str = "(\"MSU\" in ::getroottable()) && ::MSU.SettingsScreen.isVisible()";

struct Options {
	data: PathBuf,
	out: PathBuf,
	logs: Option<PathBuf>,
	saves: Option<PathBuf>,
	mods: Vec<PathBuf>,
	scripts: Vec<(PathBuf, Option<String>)>, // a `--tale` with its name
	campaign: bool,
	seed: String,
	origin: String,
	timeout: f64,
	fps: f64,
	max_frames: u64,
	load: Option<String>,
	snapshot: Option<String>,
}

fn options() -> Result<Options, String> {
	let mut o = Options {
		data: PathBuf::from(harness::STEAM_DATA_DIR),
		out: PathBuf::new(),
		logs: None,
		saves: None,
		mods: Vec::new(),
		scripts: Vec::new(),
		campaign: false,
		seed: "bbtest".into(),
		origin: "scenario.early_access".into(),
		timeout: 300.0,
		// 16 ms: an event's delay counts from whole ms, a fraction of one would put it a frame off by the frames before.
		fps: 62.5,
		max_frames: 2_000_000,
		load: None,
		snapshot: None,
	};
	let mut args = std::env::args().skip(1);
	while let Some(a) = args.next() {
		let mut v = || args.next().ok_or(format!("{a} needs a value"));
		match a.as_str() {
			"--data" => o.data = v()?.into(),
			"--out" => o.out = v()?.into(),
			"--logs" => o.logs = Some(v()?.into()),
			"--saves" => o.saves = Some(v()?.into()),
			"--mod" => o.mods.push(v()?.into()),
			"--script" => o.scripts.push((v()?.into(), None)),
			"--tale" => {
				let name = v()?;
				o.scripts.push((v()?.into(), Some(name)))
			}
			"--mode" => {
				o.campaign = match v()?.as_str() {
					"menu" => false,
					"campaign" => true,
					m => return Err(format!("unknown mode {m}")),
				}
			}
			"--seed" => o.seed = v()?,
			"--origin" => o.origin = v()?,
			"--timeout" => o.timeout = v()?.parse().map_err(|e| format!("--timeout: {e}"))?,
			"--fps" => o.fps = v()?.parse().map_err(|e| format!("--fps: {e}"))?,
			"--max-frames" => o.max_frames = v()?.parse().map_err(|e| format!("--max-frames: {e}"))?,
			"--load" => o.load = Some(v()?),
			"--snapshot" => o.snapshot = Some(v()?),
			_ => return Err(format!("unknown argument {a}")),
		}
	}
	if o.out.as_os_str().is_empty() {
		return Err("--out <file> is required".into());
	}
	Ok(o)
}

/// `::__Tales.WALKING`
const WALKING: i64 = 1_000_000_001;

type Out = Arc<Mutex<std::fs::File>>;

/// A script class as an argument.
struct Class(SqStrongRef);

impl FromArg for Class {
	const MASK: &'static str = "y";
	fn from_arg(_vm: &SQVM, value: SqStrongRef) -> Result<Self, String> {
		Ok(Class(value))
	}
}

fn say(out: &Out, s: &str) {
	let _ = writeln!(out.lock().unwrap(), "{s}");
}

/// A tale's top level runs in a table of its own, `::__Tales.env(name)`: its test() without new globals.
fn run_tale(vm: &SQVM, closure: &SqStrongRef, name: &str) -> Result<(), String> {
	let bbtales = SqTable::root(vm).get::<SqStrongRef>("__Tales").ok_or("no ::__Tales")?;
	let env = bbtales.call_method_ret::<SqStrongRef, _>(vm, "env", (name.to_string(),))?.ok_or("::__Tales.env returned no table")?;
	closure.call_with_this(vm, &env, ())
}

/// A row's text on one line: the log's `<br>` stays as is.
fn one_line(s: &str) -> String {
	s.replace('\n', "<br>").replace('\r', "")
}

fn main() -> std::process::ExitCode {
	let o = match options() {
		Ok(o) => o,
		Err(e) => {
			eprintln!("{e}");
			return std::process::ExitCode::from(2);
		}
	};
	let out: Out = Arc::new(Mutex::new(std::fs::File::create(&o.out).expect("create --out")));
	let timed_out = Arc::new(AtomicBool::new(false));
	let code = match run(&o, &out, &timed_out) {
		Ok(()) => 0,
		Err((code, e)) => {
			say(&out, &format!("RUNNER STOPPED {}", one_line(&e)));
			code
		}
	};
	let code = if timed_out.load(Ordering::Relaxed) { 124 } else { code };
	say(&out, &format!("RUNNER EXIT {code}"));
	html_log::close();
	// Skip the engine's teardown: a run's state is thrown away anyway.
	std::process::exit(code.into())
}

fn run(o: &Options, out: &Out, timed_out: &Arc<AtomicBool>) -> Result<(), (u8, String)> {
	let started = Instant::now();
	stamp::start();
	let boot = |e: String| (2u8, e);
	let io = |e: std::io::Error| (2u8, e.to_string());
	let mut archives = harness::data_archives(&o.data).map_err(io)?;
	let mut mods = harness::mod_archives(&o.data).map_err(io)?;  // as the original: every .zip in data/
	mods.extend(o.mods.iter().cloned());
	for m in &mods {
		say(out, &format!("RUNNER MOD {}", m.display()));
	}
	archives.extend(mods.iter().cloned());
	let owners = std::env::var_os("BB_SCRIPT_PROFILE").map(|_| bb_engine::script_profile::Owners::of(&archives));
	if let Some(logs) = &o.logs {
		std::fs::create_dir_all(logs).map_err(io)?;
		html_log::open(&logs.join("log.html"), "bbtales").map_err(io)?;
	}
	{
		let out = out.clone();
		html_log::set_tap(Some(Box::new(move |class: html_log::Class, tag: &str, text: &[u8]| {
			let text = stamp::row(one_line(&String::from_utf8_lossy(text)));
			say(&out, &format!("ROW {} {} {}", class.name(), if tag.is_empty() { "-" } else { tag }, text));
		})));
	}
	// Moves paced over virtual time, as the original's (`travel` answers true a frame at a time until it lands).
	// The camera glides too, and the AI waits for it.
	let mut engine = harness::open_mounted(&o.data, archives, |c| {
		c.battle_motion = squirrel_bb::BattleMotion::Timed;
		c.battle_camera = squirrel_bb::BattleCamera::Glides;
	})
	.map_err(io)?;
	if let Some(saves) = &o.saves {
		std::fs::create_dir_all(saves).map_err(io)?;
		engine.saves().set_directory(saves.clone());
	}
	engine.saves().set_modified(!mods.is_empty());
	{
		let out = out.clone();
		engine.vm_mut().set_runtime_error_handler(move |error| {
			html_log::script_error(error);
			let message = match &error.error {
				ErrorValue::String(b) => String::from_utf8_lossy(b).into_owned(),
				other => format!("(a thrown {other:?})"),
			};
			let mut s = format!("SCRIPT_ERROR {}", one_line(&message));
			for f in &error.frames {
				s += &format!(
					"\n  at {} ({}:{})",
					f.function.as_deref().unwrap_or("?"),
					f.source.as_deref().unwrap_or("?"),
					f.line
				);
				if !f.locals.is_empty() {
					let locals: Vec<String> = f
						.locals
						.iter()
						.take(10)
						.map(|l| {
							let v: String = String::from_utf8_lossy(&html_log::value::local(&l.value)).chars().take(60).collect();
							format!("{}={}", l.name, one_line(&v))
						})
						.collect();
					s += &format!("\n     {}", locals.join(", "));
				}
			}
			say(&out, &s);
		});
	}
	// Watchdog: interrupt the scripts at their next native call, then give up.
	let limit = Duration::from_secs_f64(o.timeout);
	let watch = {
		let (out, timed_out) = (out.clone(), timed_out.clone());
		let interrupter = engine.vm().interrupter();
		move || {
			std::thread::sleep(limit.saturating_sub(started.elapsed()));
			say(&out, &format!("RUNNER TIMEOUT after {limit:.0?}"));
			timed_out.store(true, Ordering::Relaxed);
			interrupter.request();
			std::thread::sleep(Duration::from_secs(10));
			say(&out, "RUNNER TIMEOUT scripts didn't stop within 10 s, exiting");
			say(&out, "RUNNER EXIT 124");
			std::process::exit(124);
		}
	};
	std::thread::spawn(watch.clone());
	#[cfg(unix)]
	{
		let make = engine.vm_mut().make_closure(move || fork::run_in_child(watch.clone()));
		let done = engine.vm_mut().make_closure(|| -> () { fork::exit(0) });
		let mut root = SqTable::root(engine.vm());
		root.set("__fork", make);
		root.set("__forkDone", done);
	}
	// bench/mod_fast_battle marks the wrappers' classes with it.
	let weak_get = engine.vm_mut().make_closure(|vm: &SQVM, class: Class| class.0.set_weak_get(vm, c"WeakTable"));
	SqTable::root(engine.vm()).set("__weakGet", weak_get);
	SqTable::root(engine.vm()).set("__findHeld", engine.vm().find_held());
	let real_time = real_time::RealTime::new(1000.0 / o.fps, engine.vm_mut());
	let step = || -> Result<(), (u8, String)> {
		if timed_out.load(Ordering::Relaxed) {
			return Err((124, "timed out".into()));
		}
		harness::run_frame(&engine, real_time.next_frame()).map_err(|e| (3, e))
	};
	let eval = |expr: &str| tactical_player::eval_i64(&engine, &format!("({expr}) ? 1 : 0")).ok().flatten() == Some(1);
	let script = |src: &str, name: &str| engine.run_script(src, name).map_err(|e| (3u8, format!("{name}: {e}")));
	let mark = |what: &str| say(out, &format!("RUNNER TIME {what} {:.3}", started.elapsed().as_secs_f64()));

	// `include` and `new` go on past a script error in a file or a `create()`, as the original's at boot too.
	engine.modules().set_script_errors(squirrel_bb::ScriptErrors::GoOn);
	harness::boot_menu(&engine).map_err(boot)?;
	harness::install_autoplay(&engine).map_err(boot)?;
	script(real_time::WATCH_WORLD, "real time")?;
	// Booted: a script error in the states' hooks is logged and the game goes on, as the original's.
	engine.set_script_errors(squirrel_bb::ScriptErrors::GoOn);
	for _ in 0..30 {
		step()?;
	}
	mark("menu");
	for (path, tale) in &o.scripts {
		let src = std::fs::read_to_string(path).map_err(|e| (2, format!("{}: {e}", path.display())))?;
		let name = path.to_string_lossy();
		let vm = engine.vm();
		match vm.compile_capturing(&src, &name) {
			Ok(closure) => {
				closure.set_f32_math(vm, true);
				let run = match tale {
					Some(tale) => run_tale(vm, &closure, tale),
					None => closure.call(vm, ()),
				};
				if let Err(e) = run {
					say(out, &format!("RUNNER SCRIPT_FAILED {name}: {}", one_line(&e.to_string())));
				}
			}
			Err(e) => say(out, &format!("RUNNER COMPILE_ERROR {}:{}:{} {}", e.source, e.line, e.column, one_line(&e.message))),
		}
	}
	if let (true, Some(save)) = (o.campaign, &o.load) {
		script("::__Tales.runBeforeCampaign();", "beforeCampaign")?;
		// world_state ignores a load within 4 s of real time after the last one, the game's start included.
		for _ in 0..600 {
			if eval("::Time.getRealTimeF() > 4.1") {
				break;
			}
			step()?;
		}
		script(&format!("::RootState.get(\"MainMenuState\").campaign_menu_module_onLoadPressed({save:?});"), "load")?;
		let mut in_world = false;
		for _ in 0..6000 {
			if eval(IN_WORLD) {
				in_world = true;
				break;
			}
			step()?;
		}
		if !in_world {
			return Err((2, format!("{save} didn't load in 6000 frames")));
		}
		mark("campaign");
		script("::World.State.setPause(true); ::__Tales.onCampaignStarted();", "campaign loaded")?;
	} else if o.campaign {
		script("::__Tales.runBeforeCampaign();", "beforeCampaign")?;
		script("::__Tales.newCampaign();", "new campaign")?;
		step()?;
		script(
			&format!("::__Tales.startCampaign({:?}, {:?});", o.seed, o.origin),
			"start campaign",
		)?;
		let mut in_world = false;
		for _ in 0..6000 {
			if eval(IN_WORLD) {
				in_world = true;
				break;
			}
			if eval(MSU_SETTINGS) {
				script("::MSU.SettingsScreen.onSaveButtonPressed({});", "MSU settings")?;
			}
			step()?;
		}
		if !in_world {
			return Err((2, "the campaign didn't start in 6000 frames".into()));
		}
		// Past the origin's intro event (shown 1 s of real time in), answered by the
		// autoplay. Not harness::run_past_intro: mods keep real-time events pending.
		for i in 0..600 {
			if i >= 90 && !eval("::World.State.getEventScreen().isVisible()") {
				break;
			}
			step()?;
		}
		mark("campaign");
		if let Some(save) = &o.snapshot {
			script(&format!("::World.State.setPause(true); ::World.State.saveCampaign({save:?});"), "snapshot")?;
		}
		script("::__Tales.onCampaignStarted();", "campaign started")?;
	}
	script("::__Tales.start();", "start")?;
	let mut frames = 0u64;
	let (instant, mut waited, mut idle) = (eval("::__Tales.Instant"), 0, 0u64);
	// Run every frame, so compiled once.
	let compile = |src: &str, name: &str| {
		engine.vm().compile(src, name).map_err(|e| (3u8, format!("{name}: {e}")))
	};
	let test_index =
		compile("return ::__Tales.Finished ? -1 : ::__Tales.Index;", "test index")?;
	let tick = compile("::__Tales.tick();", "tick")?;
	let idle_until = compile("return ::__Tales.idleUntil();", "idle until")?;
	let idled = compile("::__Tales.idled(vargv[0]);", "idled")?;
	// A hang is a test's: a launch of many long tests runs past the cap legitimately.
	let (mut test, mut test_frames) = (None, 0u64);
	let mut prof = owners.as_ref().map(|_| squirrel::ScriptProfiler::new());
	loop {
		let index = test_index.call_ret::<i64, _>(engine.vm(), ()).map_err(|e| (3, e))?;
		if index == Some(-1) {
			break;
		}
		if index != test {
			(test, test_frames) = (index, 0);
		}
		if test_frames >= o.max_frames {
			return Err((124, format!("a test not finished after {test_frames} frames")));
		}
		if instant {
			let until = idle_until.call_ret::<i64, _>(engine.vm(), ()).map_err(|e| (3, e))?;
			let until = until.unwrap_or(0);
			// A full frame first, for what the last one left to do.
			let idles = until > 0 && until == waited
				&& (until != WALKING || engine.tactical_navigator().is_travelling());
			waited = until;
			let mut n = 0u64;
			while idles && engine.idle_frame(real_time.next_frame(), until) {
				n += 1;
			}
			if n > 0 {
				waited = 0;
				frames += n;
				idle += n;
				test_frames += n;
				idled.call(engine.vm(), (n as i64,)).map_err(|e| (3, e))?;
			}
		}
		match &mut prof {
			Some(p) => engine.vm().profiled(p, &step)?,
			None => step()?,
		}
		frames += 1;
		test_frames += 1;
		// Outside any try, so a test's error reaches the error handler with its stack.
		if let Err(e) = tick.call(engine.vm(), ()) {
			script(&format!("::__Tales.tickFailed({:?});", one_line(&e)), "tick failed")?;
		}
	}
	if let (Some(p), Some(owners), Ok(path)) = (&prof, &owners, std::env::var("BB_SCRIPT_PROFILE")) {
		let text = bb_engine::script_profile::report("bbtales", "", &p.profile(), owners, 70);
		std::fs::write(format!("{path}.{}", std::process::id()), text).map_err(io)?;
	}
	#[cfg(unix)]
	if fork::is_child() {
		say(out, &format!("RUNNER FRAMES {frames}, {idle} idle"));
		fork::end_test();
	}
	mark("done");
	say(out, &format!("RUNNER FRAMES {frames}, {idle} idle"));
	Ok(())
}
