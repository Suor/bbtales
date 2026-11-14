//! `sqbb_transcode`: bb-engine's `transcode_cnut` over C buffers, its sources compiled in as they are.

#[path = "../modern-bb-engine/bb-engine/src/crypt.rs"]
#[allow(dead_code)]
mod crypt;
#[path = "../modern-bb-engine/bb-engine/src/transcode.rs"]
mod transcode;

/// The game's `.cnut` bytes `src` transcoded into `*out` (freed with `sqbb_free`): 0, or
/// nonzero with the error message in `*out` instead.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sqbb_transcode(src: *const u8, len: usize, out: *mut *mut u8, out_len: *mut usize) -> i32 {
	let (rc, bytes) = match transcode::transcode_cnut(unsafe { std::slice::from_raw_parts(src, len) }) {
		Ok(b) => (0, b),
		Err(e) => (1, e.into_bytes()),
	};
	let bytes = Box::leak(bytes.into_boxed_slice());
	unsafe {
		*out_len = bytes.len();
		*out = bytes.as_mut_ptr();
	}
	rc
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn sqbb_free(p: *mut u8, len: usize) {
	drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(p, len)) });
}
