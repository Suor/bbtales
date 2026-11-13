//! Transcode every `*.cnut` of the game archives (or mod zips) into a directory tree, for
//! running real bytecode outside the engine (bbtest's code env, a plain Squirrel
//! interpreter built from `squirrel-sys`). Mods keep compiled scripts outside `scripts/` too.
//!
//! Archives are mounted in the order given, a later one's entry wins, as the game's.
//! `--float32` narrows floats to 4 bytes for an interpreter built without `SQUSEDOUBLE`.
//!
//! Run: `transcode_scripts [--float32] OUT_DIR DAT|ZIP...` (built by `config.engine_bin`)

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use bb_engine::{DatArchive, transcode_cnut};

fn main() {
	let mut args: Vec<String> = std::env::args().skip(1).collect();
	let float32 = args.iter().any(|a| a == "--float32");
	args.retain(|a| a != "--float32");
	let Some((out, dats)) = args.split_first() else {
		eprintln!("usage: transcode_scripts [--float32] OUT_DIR DAT|ZIP...");
		std::process::exit(2);
	};
	let out = Path::new(out);

	let mut archives: Vec<DatArchive> =
		dats.iter().map(|d| DatArchive::open(d).unwrap_or_else(|e| panic!("{d}: {e}"))).collect();
	let mut winner: BTreeMap<String, usize> = BTreeMap::new();
	for (i, a) in archives.iter().enumerate() {
		for name in a.names() {
			if name.ends_with(".cnut") {
				winner.insert(name, i);
			}
		}
	}

	let mut failed = 0;
	for (name, i) in &winner {
		let result = archives[*i]
			.read(name)
			.ok_or_else(|| "unreadable entry".to_string())
			.and_then(|cnut| transcode_cnut(&cnut))
			.and_then(|bytes| if float32 { narrow_floats(&bytes) } else { Ok(bytes) });
		match result {
			Ok(bytes) => {
				let dst: PathBuf = out.join(name);
				std::fs::create_dir_all(dst.parent().unwrap()).expect("create dir");
				std::fs::write(&dst, bytes).expect("write");
			}
			Err(e) => {
				failed += 1;
				eprintln!("{name} ({}): {e}", archives[*i].path().display());
			}
		}
	}
	println!("{} scripts, {failed} failed", winner.len());
	std::process::exit(if failed > 0 { 1 } else { 0 });
}

const PART: u32 = u32::from_be_bytes(*b"PART");
const RT_MASK: u32 = 0x00FF_FFFF;

/// The transcoder's 64-bit stream with `SQFloat` narrowed to f32: the header's float size
/// and every float object. f32 → f64 → f32 is exact, so no value changes.
fn narrow_floats(src: &[u8]) -> Result<Vec<u8>, String> {
	let mut c = Copier { src, pos: 0, out: Vec::with_capacity(src.len()) };
	c.copy(2 + 4 + 4 + 4)?; // tag, HEAD, sizeof(SQChar), sizeof(SQInteger)
	c.take(4)?;
	c.out.extend_from_slice(&4u32.to_le_bytes()); // sizeof(SQFloat)
	c.proto()?;
	c.copy(4)?; // TAIL
	if c.pos != src.len() {
		return Err("trailing bytes after the closure".into());
	}
	Ok(c.out)
}

struct Copier<'a> {
	src: &'a [u8],
	pos: usize,
	out: Vec<u8>,
}

impl Copier<'_> {
	fn take(&mut self, n: usize) -> Result<&[u8], String> {
		let s = self.src.get(self.pos..self.pos + n).ok_or("unexpected end of stream")?;
		self.pos += n;
		Ok(s)
	}
	fn copy(&mut self, n: usize) -> Result<(), String> {
		let s = self.src.get(self.pos..self.pos + n).ok_or("unexpected end of stream")?;
		self.out.extend_from_slice(s);
		self.pos += n;
		Ok(())
	}
	fn u32(&mut self) -> Result<u32, String> {
		Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap()))
	}
	fn copy_u32(&mut self) -> Result<u32, String> {
		let v = self.u32()?;
		self.out.extend_from_slice(&v.to_le_bytes());
		Ok(v)
	}
	fn copy_i64(&mut self) -> Result<i64, String> {
		let v = i64::from_le_bytes(self.take(8)?.try_into().unwrap());
		self.out.extend_from_slice(&v.to_le_bytes());
		Ok(v)
	}
	fn part(&mut self) -> Result<(), String> {
		match self.copy_u32()? {
			PART => Ok(()),
			got => Err(format!("expected PART, got {got:#010x}")),
		}
	}
	fn object(&mut self) -> Result<(), String> {
		match self.copy_u32()? & RT_MASK {
			0x01 => {}                                  // null
			0x02 | 0x08 => self.copy(8)?,               // integer, bool
			0x04 => {
				let v = f64::from_le_bytes(self.take(8)?.try_into().unwrap());
				self.out.extend_from_slice(&(v as f32).to_le_bytes());
			}
			0x10 => {
				let len = self.copy_i64()?;
				self.copy(usize::try_from(len).map_err(|_| "negative string length")?)?;
			}
			t => return Err(format!("unexpected object type {t:#x}")),
		}
		Ok(())
	}
	fn proto(&mut self) -> Result<(), String> {
		self.part()?;
		self.object()?; // source name
		self.object()?; // name
		self.part()?;
		let mut n = [0usize; 8];
		for c in &mut n {
			*c = usize::try_from(self.copy_i64()?).map_err(|_| "negative count")?;
		}
		let [literals, params, outers, locals, lines, defaults, instructions, functions] = n;
		self.part()?;
		for _ in 0..literals {
			self.object()?;
		}
		self.part()?;
		for _ in 0..params {
			self.object()?;
		}
		self.part()?;
		for _ in 0..outers {
			self.copy(8)?;
			self.object()?;
			self.object()?;
		}
		self.part()?;
		for _ in 0..locals {
			self.object()?;
			self.copy(3 * 8)?;
		}
		self.part()?;
		self.copy(lines * 16)?;
		self.part()?;
		self.copy(defaults * 8)?;
		self.part()?;
		self.copy(instructions * 8)?;
		self.part()?;
		for _ in 0..functions {
			self.proto()?;
		}
		self.copy(8 + 1 + 8) // stack size, generator flag, varparams
	}
}
