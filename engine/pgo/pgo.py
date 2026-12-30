#!/usr/bin/env python3
"""Makes engine/vm.profdata anew, the profile clang builds the VM by (config.py): what its code
does in tale_pgo.nut. Worth it after big changes of the VM only: a profile of older code still
serves the functions it knows."""
import os, runpy, shutil, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(ROOT))
import config

target = config.ENGINE / "target/pgo-gen"
raw = target / "raw"
shutil.rmtree(raw, ignore_errors=True)
flags = f"-fprofile-generate={raw}"
runtime = subprocess.check_output(
    ["clang", "-print-file-name=libclang_rt.profile-x86_64.a"], text=True).strip()
env = dict(
    os.environ, RUSTC_BOOTSTRAP="1", CARGO_TARGET_DIR=str(target),
    CC="clang", CXX="clang++", CFLAGS=flags, CXXFLAGS=flags,
    RUSTFLAGS="-Clink-arg=-Wl,-u,__llvm_profile_runtime -Clink-arg=-lc"
              f" -Clink-arg={runtime}",
    # The build scripts write a profile too: not beside the sources.
    LLVM_PROFILE_FILE=str(target / "build.profraw"))
subprocess.run(
    ["cargo", "build", "--release", "--manifest-path", ROOT / "engine/Cargo.toml",
     "--bin", "bbtales"], cwd=config.ENGINE, env=env, check=True)

config.BIN_DIR = target / "release"
sys.argv = [str(ROOT / "bbtales.py"), "--env", "engine", "--no-cache", "-j", "3", str(HERE / "tale_pgo.nut")]
try:
    runpy.run_path(sys.argv[0], run_name="__main__")
except SystemExit as e:
    if e.code:
        raise
subprocess.run(["llvm-profdata", "merge", "-o", ROOT / "engine/vm.profdata",
                *raw.glob("*.profraw")], check=True)
