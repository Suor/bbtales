#!/usr/bin/env python3
"""Packs our release for this platform: what config.PREBUILT is downloaded as. .github/workflows/release.yml runs it.

    engine/pack.py BB_ARCHIVE OUT_DIR

BB_ARCHIVE is the engine's own release bundle, of config.ENGINE_TAG: `bb`, CEF. Added to it are our binaries, built
against the engine's checkout in engine/modern-bb-engine, the code env's interpreters and the engine's files read here.
"""
import os, shutil, subprocess, sys, tarfile, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE.parent), str(HERE.parent / "code")]
import codetest, config
from config import CHECKOUT, ENGINE_TAG, EXE, PLATFORM, VERSION, WINDOWS

archive, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
tag = subprocess.run(["git", "describe", "--tags", "--exact-match"], cwd=CHECKOUT, capture_output=True, text=True)
if tag.stdout.strip() != ENGINE_TAG:
    sys.exit(f"pack: {CHECKOUT} is at {tag.stdout.strip() or 'no tag'}, not {ENGINE_TAG}")

if WINDOWS:  # MSVC and a static C runtime, as bb is built
    sys.path.insert(0, str(CHECKOUT / "scripts"))
    import bundle
    cache, env = CHECKOUT / "target/bundle-cache", dict(os.environ)
    bundle.ninja(cache, *bundle.host(), env)
    env, _ = bundle.compiler_env("x86_64-pc-windows-msvc", "windows", cache, env, None)
    os.environ.update(env)
os.environ["BB_PACKAGE_RPATH"] = "origin"
binaries = [config.engine_bin("bbtales"), config.engine_bin("bbtales_ui", "cef")]
if not WINDOWS:  # 32-bit ones, run where there is no 32-bit libc
    # Ubuntu 24.04's 32-bit static libm has no `fmod`, only what it wraps to set errno.
    os.environ["LDFLAGS"] = "-static -Wl,--defsym=fmod=__ieee754_fmod"
binaries += [codetest.interpreter() + EXE, codetest.sqdump() + EXE]

out.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=out) as tmp:
    shutil.unpack_archive(archive, tmp)
    [root] = Path(tmp).iterdir()
    for b in binaries:
        shutil.copy2(b, root)
    for f in ("bb-engine/src/harness.rs", "bb-engine/tests/testdata/scripted_player.nut"):
        (root / f).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(CHECKOUT / f, root / f)
    path = out / f"bbtales-{VERSION}-{PLATFORM}.tar.xz"
    with tarfile.open(path, "w:xz") as tar:
        tar.add(root, ".")
print(f"{path} {path.stat().st_size / 1e6:.0f} MB")
