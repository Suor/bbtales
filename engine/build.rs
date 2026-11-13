//! With `cef`: an rpath to the CEF distribution `cef-dll-sys` downloaded, for `libcef.so`.

fn main() {
	println!("cargo::rerun-if-env-changed=DEP_CEF_DLL_WRAPPER_CEF_DIR");
	let Ok(dir) = std::env::var("DEP_CEF_DLL_WRAPPER_CEF_DIR") else {
		return;
	};
	if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("linux") {
		println!("cargo::rustc-link-arg=-Wl,-rpath,{dir}");
	}
}
