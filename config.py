"""Where the runner finds things: defaults that work anywhere, each overridable in bbtales.toml (README, "Setup")."""
import functools, glob, hashlib, os, re, shutil, signal, subprocess, sys, sysconfig, time, tomllib
from pathlib import Path

VERSION = "0.3"
ENGINE_TAG = "v0.4.0-suor.1"  # the engine's release that ours is built with and runs on

WINDOWS = os.name == "nt"
EXE = ".exe" * WINDOWS
if WINDOWS and not sys.flags.utf8_mode:  # Python before 3.15 reads and writes files in the system's code page
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    sys.exit(subprocess.run([sys.executable, *sys.orig_argv[1:]], env=dict(os.environ, PYTHONUTF8="1")).returncode)

HERE = Path(__file__).resolve().parent
WORK = HERE / "work"
# The repo's own file over the user's.
CONFIG = {}
for _f in (Path("~/.config/bbtales/config.toml").expanduser(), HERE / "bbtales.toml"):
    if _f.exists():
        CONFIG.update(tomllib.loads(_f.read_text()))


def _path(key, default):
    v = CONFIG.get(key)
    return Path(v).expanduser() if v else default


def _steam():
    if not WINDOWS:
        return Path("~/.local/share/Steam").expanduser()
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as k:
            return Path(winreg.QueryValueEx(k, "SteamPath")[0])
    except OSError:
        return Path(r"C:\Program Files (x86)\Steam")


STEAM = _steam()


def steam_app(appid):
    """The install dir of a Steam app, from the libraries Steam knows of."""
    vdf = STEAM / "steamapps/libraryfolders.vdf"
    for lib in re.findall(r'"path"\s+"([^"]+)"', vdf.read_text() if vdf.exists() else ""):
        acf = Path(lib.replace("\\\\", "\\")) / f"steamapps/appmanifest_{appid}.acf"
        if acf.exists():
            return acf.parent / "common" / re.search(r'"installdir"\s+"([^"]+)"', acf.read_text())[1]
    return None


# Working copies `id@dev` builds, besides the tales' own mods and header paths; globs fine.
DEV_DIRS = [Path(p) for d in CONFIG.get("dev", []) for p in sorted(glob.glob(os.path.expanduser(d)))]
# Collected third-party zips with their indices: the store, besides mods/.
SOURCES = _path("sources", WORK / "sources")
# Our fork of modern-bb-engine: the checkout engine/ (bbtales's binaries) builds against.
CHECKOUT = HERE / "engine/modern-bb-engine"
FORK = "https://github.com/Suor/modern-bb-engine"
PLATFORM = sysconfig.get_platform()
# With no checkout, the engine's release and ours: our binaries and the engine's files we read, see engine/pack.py.
PREBUILT = None
if PLATFORM in ("linux-x86_64", "win-amd64") and not ({"engine", "bin"} & CONFIG.keys() or CHECKOUT.exists()):
    PREBUILT = WORK / "prebuilt" / VERSION
ENGINE = PREBUILT or _path("engine", CHECKOUT)
# The engine's binaries: rebuilt from ENGINE when stale, unless `bin` points elsewhere.
BIN_DIR = PREBUILT or _path("bin", ENGINE / "target/release")
GAME_DATA = _path("game_data", (steam_app(365360) or STEAM / "steamapps/common/Battle Brothers") / "data")


def linked(dst, src):
    """Whether link() made dst of src, and src is still the file it was."""
    if not WINDOWS:
        return dst.is_symlink() and os.readlink(dst) == str(src)
    if not dst.exists():
        return False
    a, b = dst.stat(), src.stat()
    return os.path.samestat(a, b) or not src.is_dir() and (a.st_size, a.st_mtime_ns) == (b.st_size, b.st_mtime_ns)


def link(dst, src):
    """A symlink to src, replacing what was there. Windows lets only admins make those: there a junction for a dir, a
    hard link for a file, a copy if it's on another drive."""
    dst.unlink(missing_ok=True)
    if not WINDOWS:
        dst.symlink_to(src)
    elif src.is_dir():
        import _winapi
        _winapi.CreateJunction(str(src.resolve()), str(dst))
    else:
        try:
            dst.hardlink_to(src)
        except OSError:
            shutil.copy2(src, dst)


# gcc for 32-bit code, the shell and the tools the code env's build.sh take, for Windows, which has none of them.
W64DEVKIT = ("https://github.com/skeeto/w64devkit/releases/download/v2.12.1/w64devkit-x86-2.12.1.7z.exe",
             "58deaaa79fea67fea6ee87e3af4bd10bf82d185980acb9ec2477d3bb3a81df9e")


def download(url, path):
    """url to path. By Windows' own curl there: it gets the root certificates that Python finds missing."""
    if not WINDOWS:
        import urllib.request  # 25 ms, only for the first run
        urllib.request.urlretrieve(url, path)
        return
    p = subprocess.run(["curl.exe", "-sSfL", "-o", path, url], stderr=subprocess.PIPE, text=True, errors="replace")
    if p.returncode:
        raise OSError(p.stderr.strip())


def sh(script, *args):
    """The command running a build script, and its environment."""
    if not WINDOWS:
        return [script, *args], None
    url, sha = W64DEVKIT
    d = WORK / "tools" / url.rsplit("/", 1)[1].removesuffix(".7z.exe")
    if not d.exists():
        print("Downloading w64devkit, a C++ compiler ...", end=" ", flush=True)
        d.parent.mkdir(parents=True, exist_ok=True)
        tmp = d.with_name(f"{d.name}.{os.getpid()}")
        arc = tmp.with_name(tmp.name + ".exe")
        download(url, arc)
        if hashlib.sha256(arc.read_bytes()).hexdigest() != sha:
            sys.exit(f"FAILED\nbbtales: {url} isn't the release expected (sha256 {sha})")
        subprocess.run([arc, "-y", f"-o{tmp}"], check=True, capture_output=True)
        (tmp / "w64devkit").rename(d)
        tmp.rmdir()
        arc.unlink()
        print("OK", flush=True)
    d = short_path(d)
    args = [short_path(a) if isinstance(a, Path) else a for a in args]
    return [f"{d}/bin/sh.exe", short_path(script).replace("\\", "/"), *args], \
        dict(os.environ, PATH=f"{d}/bin;{os.environ['PATH']}", PYTHON=sys.executable)


def short_path(path):
    """path by its 8.3 names, where the drive keeps them: gcc's linker opens none with letters beyond ASCII."""
    import ctypes
    if path.suffix != ".sh":
        path.mkdir(parents=True, exist_ok=True)  # only what exists has them
    buf = ctypes.create_unicode_buffer(32768)
    return buf.value if ctypes.windll.kernel32.GetShortPathNameW(str(path), buf, len(buf)) else str(path)


def _release(url, path, base=None):
    """path, unpacked from a release's archive and with base's files added: by the first run that needs it."""
    if path.exists():
        return
    print(f"Downloading {url} ...", end=" ", flush=True)
    t0 = time.monotonic()
    tmp = path.with_name(f".{path.name}.{os.getpid()}")
    tmp.mkdir(parents=True, exist_ok=True)
    arc = tmp / url.rsplit("/", 1)[1]
    try:
        download(url, arc)
        shutil.unpack_archive(arc, tmp / "unpacked", **{} if arc.suffix == ".zip" else {"filter": "data"})
        [root] = (tmp / "unpacked").iterdir()
        if base:
            shutil.copytree(base, root, copy_function=os.link, dirs_exist_ok=True)
        root.rename(path)
    except OSError as e:
        if not path.exists():  # another run was faster
            sys.exit(f"FAILED\nbbtales: {e}. To build it instead set `engine`, see README, \"Setup\"")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print(f"OK, {time.monotonic() - t0:.0f}s", flush=True)


@functools.cache
def prebuilt():
    """PREBUILT, with the engine's release in it: bbtales_ui looks for CEF beside itself."""
    if PREBUILT.exists():
        return PREBUILT
    # Of its own too: our next version may need the same.
    engine = PREBUILT.with_name(ENGINE_TAG)
    bb = "bb-x86_64-pc-windows-msvc.zip" if WINDOWS else "bb-x86_64-unknown-linux-gnu.tar.gz"
    _release(f"{FORK}/releases/download/{ENGINE_TAG}/{bb}", engine)
    ours = f"bbtales-{VERSION}-{PLATFORM}.{'zip' if WINDOWS else 'tar.xz'}"
    _release(f"https://github.com/Suor/bbtales/releases/download/{VERSION}/{ours}", PREBUILT, engine)
    for old in PREBUILT.parent.glob("[!.]*"):
        if old not in (PREBUILT, engine):
            shutil.rmtree(old, ignore_errors=True)
    return PREBUILT


def engine_env():
    """os.environ for the engine's binaries. On Windows they find CEF's DLLs, which the build downloaded, by PATH."""
    if not WINDOWS or PREBUILT:
        return os.environ
    lock = (HERE / "engine/Cargo.lock").read_text()
    cef = re.search(r'name = "cef-dll-sys"\nversion = "[^+"]*\+([^"]+)"', lock)[1]
    return dict(os.environ, PATH=f"{ENGINE / 'target/cef' / cef / 'cef_windows_x86_64'};{os.environ['PATH']}")


def engine_bin(name, *features):
    """A binary of engine/."""
    return built(HERE / "engine", name, "--bin", name, *[a for f in features for a in ("--features", f)])


@functools.cache
def _sources_mtime():
    newest = 0
    for root in (ENGINE, HERE / "engine"):
        for dp, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if d not in ("target", "node_modules", ".git")]
            newest = max([newest] + [os.lstat(os.path.join(dp, f)).st_mtime for f in files])
    return newest


def built_by_profile(cmd, env, path):
    """An engine's binary by clang with the VM's profile (engine/pgo/pgo.py), for less CPU.
    False where it can't be built so: no clang or lld, or older ones; on Windows the engine has flags of its own."""
    if WINDOWS or not (shutil.which("clang") and shutil.which("ld.lld")):
        return False
    # Of its own: other flags would have the engine's builds and these redo each other's.
    target = ENGINE / "target/pgo"
    # Named by its content: cargo rebuilds the VM when the flags change, not the file they name.
    data = (HERE / "engine/vm.profdata").read_bytes()
    profile = target / f"vm-{hashlib.sha256(data).hexdigest()[:12]}.profdata"
    target.mkdir(parents=True, exist_ok=True)
    profile.write_bytes(data)
    c = f"-fprofile-use={profile} -flto=thin -Wno-profile-instr-out-of-date"
    env = dict(env, CC="clang", CXX="clang++", CFLAGS=c, CXXFLAGS=c, CARGO_TARGET_DIR=str(target),
               RUSTFLAGS="-Clinker-plugin-lto -Clinker=clang -Clink-arg=-fuse-ld=lld")
    if subprocess.run(cmd, cwd=ENGINE, env=env, capture_output=True).returncode:
        print("not by its profile, plain ...", end=" ", flush=True)
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    # Replaced, not written over: a run may be on the old one.
    new = path.with_name(path.name + ".new")
    shutil.copy2(target / "release" / path.name, new)
    new.replace(path)
    return True


def built(crate, out, *args):
    """BIN_DIR/out, rebuilt by `cargo build --release` of a crate under engine/ when older than the sources."""
    path = BIN_DIR / (out + EXE)
    if PREBUILT:
        return prebuilt() / path.name
    if BIN_DIR != ENGINE / "target/release":
        if not path.exists():
            sys.exit(f"bbtales: no {path} in the config's bin")
        return path
    if not (ENGINE / "Cargo.toml").exists():
        if "engine" in CONFIG:
            sys.exit(f"bbtales: no engine checkout at {ENGINE}, the config's `engine`")
        print(f"Cloning the engine into {ENGINE} ...", flush=True)
        if subprocess.run(["git", "clone", "--recurse-submodules", "--branch", ENGINE_TAG, FORK, ENGINE]).returncode:
            sys.exit("bbtales: cloning the engine failed")
    # Any other cargo build puts its own variant here: `cargo test` one without the features asked for
    ours = path.with_name(out + ".bbtales")
    def variant():
        st = path.stat()
        return f"{st.st_ino} {st.st_mtime_ns} {' '.join(args)}"
    if path.exists() and path.stat().st_mtime >= _sources_mtime() \
            and ours.exists() and ours.read_text() == variant():
        return path
    print(f"Rebuilding {out} ...", end=" ", flush=True)
    t0 = time.monotonic()
    if CHECKOUT != ENGINE and not linked(CHECKOUT, ENGINE):
        link(CHECKOUT, ENGINE)
    # Run from the engine checkout for its .cargo/config.toml (CEF_PATH, cmake's policy) and toolchain;
    # its target dir shares the engine's dependencies and CEF download.
    env = dict(os.environ, RUSTC_BOOTSTRAP="1", CARGO_TARGET_DIR=str(ENGINE / "target"))
    cmd = ["cargo", "build", "--release", "--manifest-path", crate / "Cargo.toml", *args]
    if out.endswith(".a") or not built_by_profile(cmd, env, path):
        p = subprocess.run(cmd, cwd=ENGINE, env=env, capture_output=True, text=True)
        if p.returncode:
            sys.exit(f"FAILED\n{p.stderr}")
    path.touch()  # cargo leaves a binary its sources' edits don't change as it was
    ours.write_text(variant())
    print(f"OK, {time.monotonic() - t0:.0f}s", flush=True)
    return path
