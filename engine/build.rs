//! With `cef`: an rpath to the CEF distribution `cef-dll-sys` downloaded, for `libcef.so`; to the
//! binary's own dir for a release (pack.py).

fn main() {
	println!("cargo::rerun-if-env-changed=DEP_CEF_DLL_WRAPPER_CEF_DIR");
	println!("cargo::rerun-if-env-changed=BB_PACKAGE_RPATH");
	let Ok(dir) = std::env::var("DEP_CEF_DLL_WRAPPER_CEF_DIR") else {
		return;
	};
	if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("linux") {
		let origin = std::env::var("BB_PACKAGE_RPATH").as_deref() == Ok("origin");
		println!("cargo::rustc-link-arg=-Wl,-rpath,{}", if origin { "$ORIGIN" } else { &dir });
	}
}
