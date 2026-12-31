"""Mod specs, the mod store and the resolver behind `// mods:` headers, `-r` and `--lock` (README, "Mods").

A spec is `id[variant]` followed by a version spec (`==0.9.3`, `~=0.9`, `>=1.8,<1.9`) or a source
(`@dev`, `@<path>` of a working copy or a zip, `@latest`, `@nexus:<mod>/<file>`, `@sha:<prefix>`), or nothing (the newest
release in the store).
"""
import concurrent.futures, copy, hashlib, json, os, pickle, re, shutil, subprocess, sys, threading, time, tomllib, zipfile
from pathlib import Path
from config import HERE, WORK, SOURCES, CONFIG, link, linked

REGISTRY = tomllib.loads((HERE / "mods/registry.toml").read_text())
# A language's builds of mods (`[lang.<code>] variant = {name = file name regex}` in the config) are variants of every
# mod: such files are picked only by `id[variant]` or a run in that language.
LANGS = CONFIG.get("lang", {})
# The game's data dir as it is, the player's own mods too: a set, not a translation, so never in `--lang all`.
# Live Console would report a test's game to whoever watches the player's
LANGS.setdefault("installed", {"files": ["*.dat", "*.zip", "-mod_live_console*"]})
for _lang in LANGS.values():
    REGISTRY.setdefault("variants", {}).update(_lang.get("variant", {}))
# Where store zips come from, most trusted first: the same id, variant and version is taken from the first.
INDICES = [("gh", "gh_assets.jsonl", "gh_assets"), ("nexus", "nexus_zips.jsonl", "nexus"),
           ("local", "local_zips.jsonl", "local"), ("discord", "discord_zips.jsonl", "discord")]


class SpecError(Exception):
    pass


class NoVariant(SpecError):
    """A mod has builds of the language's variant, none fitting: its tests skip in that language."""


# --- Versions and specs ---

def vkey(v):
    """A sort key: numeric parts (1.0 == 1), a release above its pre-releases (`-dev.15`, `-alpha`, `b2`)."""
    v = str(v).split("+", 1)[0].lstrip("v")
    m = re.match(r"(\d+(?:\.\d+)*)(.*)", v)
    if not m:
        return None
    nums = [int(x) for x in m[1].split(".")]
    while len(nums) > 1 and nums[-1] == 0:
        nums.pop()
    pre = m[2].lstrip("-.")
    return (tuple(nums), 0 if pre else 1, tuple(int(x) if x.isdigit() else x for x in re.split(r"[.\-]", pre)) if pre else ())


def is_pre(v):
    k = vkey(v)
    return k is not None and k[1] == 0


def nums(v):
    k = vkey(v)
    return list(k[0]) if k else []


def match(version, spec):
    """`spec`: comma-separated `op ver` clauses (pip-like); `~=X.Y` = >=X.Y with X.Y as the prefix,
    `~=X.Y.Z` = >=X.Y.Z, X.Y.*. Pre-releases match only a clause naming one."""
    k = vkey(version)
    if k is None:
        return spec.strip() in ("", "*") or \
            any(c.strip() == f"=={version}" for c in spec.split(","))
    for clause in filter(None, (c.strip() for c in spec.split(","))):
        if clause == "*":
            continue
        m = re.match(r"(==|!=|>=|<=|~=|>|<)\s*(.+)", clause)
        if not m:
            raise SpecError(f"bad version clause {clause!r}")
        op, want = m[1], m[2].strip()
        w = vkey(want)
        if w is None:
            if not (op == "==" and version == want):
                return False
            continue
        if op == "~=":
            n = nums(want)
            prefix = n[:max(2, len(n) - 1)] if len(n) > 1 else n
            ok = k >= w and list(k[0][:len(prefix)]) + [0] * (len(prefix) - len(k[0])) == prefix
        else:
            ok = {"==": k == w, "!=": k != w, ">=": k >= w, "<=": k <= w, ">": k > w, "<": k < w}[op]
        if not ok:
            return False
    return True


SPEC_RE = re.compile(r"^(!?[A-Za-z_][\w.]*?)(?:\[(\w+)\])?((?:@|==|!=|>=|<=|~=|>|<).*)?$")


class Spec:
    def __init__(self, text, base=None):
        m = SPEC_RE.match(text.strip())
        if not m:
            raise SpecError(f"bad mod spec {text!r}: want id[variant] with ==/~=/>=... or @dev/@latest/@nexus:M/F/@sha:P")
        self.text, self.id, self.variant = text, m[1].lstrip("!"), m[2]
        self.default = self.variant == "default"  # `id[default]`: its plain build and those it requires, in any language
        if self.default:
            self.variant = None
        self.exclude = m[1].startswith("!")  # `!id`: never mounted, though required (a missing-dependency test)
        rest = m[3] or ""
        self.source = rest[1:] if rest.startswith("@") else None
        self.path = None  # `id@../stdlib`, `id@x.zip`: a working copy or a zip, relative to base (the tale's dir) or ~
        if self.source and self.source.startswith((".", "/", "~")):
            self.path = ((base or Path.cwd()) / Path(self.source).expanduser()).resolve()
            kind = "zip" if self.path.suffix == ".zip" else "dev"
            self.text, self.source = text.replace(self.source, str(self.path)), kind
        self.version = "" if self.source is not None else rest
        if self.version:
            match("1", self.version)  # validates
        if self.source and not re.match(r"^(dev|zip|latest|nexus:\d+/\d+|sha:[0-9a-f]{4,64})$", self.source):
            raise SpecError(f"bad source in {text!r}: want @dev, @<path>, @latest, @nexus:<mod>/<file> or @sha:<prefix>")

    def __repr__(self):
        return self.text


def parse_specs(texts, base=None):
    return [Spec(t, base) for s in texts for t in s.split()]


# --- Reading zips ---

def strip_comments(src):
    return re.sub(r"//[^\n]*|/\*.*?\*/", "", src, flags=re.S)


# mod_hooks take a number and Modern Hooks a string: `"Hooks" in getroottable() ? "1.4.1" : 1.41`
CHOICE = r'(?:"\w+"\s+in\s+getroottable\(\)\s*\?\s*)?'


def table_field(srcs, name, field):
    """`field` of the table literal assigned to `name` (`::MSU <- {Version = "1.9.0", ...}`) in any of srcs."""
    for src in srcs:
        for m in re.finditer(rf"(?:::|\b){re.escape(name)}\s*(?:<-|=)\s*\{{", src):
            f = re.search(rf'\b{field}\s*=\s*{CHOICE}("[^"]*"|\d+(?:\.\d+)*)',
                          src[m.end():m.end() + 3000])
            if f:
                return f[1]
        m = re.search(rf"(?:::|\b){re.escape(name)}\.{field}\s*<-\s*(\"[^\"]*\"|\d+(?:\.\d+)*)", src)
        if m:
            return m[1]
    return None


def resolve_expr(expr, srcs, extra=()):
    """A string or number literal, or a name/field (`::X.ID`, `mod.Version`, `def.ID`) bound to one;
    a table literal may be in `extra` files too, a plain name only in `srcs`."""
    expr = expr.strip()
    if m := re.fullmatch(r'(.+?)\s*\+\s*"(\w*)"', expr):
        head = resolve_expr(m[1], srcs, extra)
        return head and head + m[2]
    if not re.fullmatch(r'"[^"]*"|\d+(?:\.\d+)*', expr):
        parts = re.sub(r"^::", "", expr).split(".")
        lit = None
        if len(parts) == 2:
            lit = table_field(list(srcs) + list(extra), parts[0], parts[1])
        if lit is None:
            name = parts[-1]
            for src in srcs:
                m = re.search(rf'\b{re.escape(name)}\s*(?:=|<-)\s*{CHOICE}'
                              r'("[^"]*"|\d+(?:\.\d+)*)', src)
                if m:
                    lit = m[1]
                    break
        if lit is None:
            return None
        expr = lit
    # mod_hooks takes a number and prints it as Squirrel does: 2.20 as "2.2", 1.0 as "1".
    return expr[1:-1] if expr.startswith('"') else f"{float(re.match(r'[0-9]+(?:\.[0-9]+)?', expr)[0]):g}"


def balanced(src, start):
    """The text inside the parens opening at src[start]."""
    depth = 0
    for i in range(start, len(src)):
        c = src[i]
        if c == '"':
            j = src.find('"', i + 1)
            while j > 0 and src[j - 1] == "\\":
                j = src.find('"', j + 1)
            i = j if j > 0 else i
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return src[start + 1:i]
    return src[start + 1:]


def req_strings(arg, src):
    """String literals of a require/queue argument; a bare name is a local array of them (`requiredMods`)."""
    arg = re.sub(r'"\s*\+\s*"', "", arg)
    out = re.findall(r'"([^"]*)"', arg)
    for name in re.findall(r"(?<![\w.:\"])([A-Za-z_]\w*)(?![\w\"(])", re.sub(r'"[^"]*"', "", arg)):
        m = re.search(rf"\b{name}\s*(?:=|<-)\s*\[", src)
        if m:
            out += re.findall(r'"([^"]*)"', balanced(src, m.end() - 1))
    return out


DEP = re.compile(r"""([<>!]?)\s*([A-Za-z_]\w*)\s*
    (?:\(\s*([<>!=]?=?)\s*(\d[\w.+-]*)\s*\)  # version: `(>=1.0)`
        |([<>!=]=?)\s*([^\s(\[]+))?\s*  # or `>= 1.0`
    (?:\(.*\))?\s*(?:\[(.*)\])?$""", re.X | re.S)  # (the mod's name) [details]
INVERSE = {"==": "!=", "!=": "==", ">=": "<", "<": ">=", "<=": ">", ">": "<="}


def parse_dep(s):
    """(kind, id, spec, details) of a require, conflictWith or mods_queue string, kind being its
    `<`, `>`, `!` or "", spec `*` for any version; None for a malformed one, the hooks refuse
    these."""
    m = DEP.match(s.strip())
    if not m:
        return None
    op, ver = m[3] or m[5] or "=", m[4] or m[6]
    op = {"=": "==", "!": "!="}.get(op, op)
    kind, spec = m[1], op + ver if ver else "*"
    if kind in ("<", ">") and ver:  # mod_hooks refuses the versions left out of a load order
        kind, spec = "!", INVERSE[op] + ver
    return kind, m[2], spec, m[7]


def join_specs(specs):
    """All of the specs in one."""
    return ",".join(dict.fromkeys(s for s in specs if s != "*")) or "*"


def conflict_specs(conflicts):
    """[[id, spec, details|None]] of read_zip's conflicts."""
    out = []
    for id, values in conflicts.items():
        for v in values if isinstance(values, list) else [values]:
            spec, _, details = v.partition(" [")
            out.append([id, spec, details[:-1] or None])
    return out


REGISTER = re.compile(r"(Hooks\.(?:register|__unverifiedRegister)|mods_registerMod)\s*\(")


def read_zip(path):
    """{ids: [[id, version|None]], reqs: {id: spec}, conflicts: {id: "spec [details]" or a list of
    these}, game: spec, dlc: [id], compiled: bool} from the zip's preload scripts. The game's
    1.5.1.5 is `1.5.1-5` in its specs."""
    ids, reqs, conflicts, game, dlc, compiled = [], {}, {}, [], [], False
    uses_hooks = uses_mods = calls_mods = False
    with zipfile.ZipFile(path) as z:
        names = [n for n in z.namelist() if not n.endswith(("/", "\\"))]
        pre = [n for n in names if "mods_preload/" in n.replace("\\", "/")]
        compiled = any(n.endswith(".cnut") for n in pre)
        texts = {}
        for n in pre:
            if n.endswith(".nut"):
                try:
                    texts[n] = strip_comments(z.read(n).decode("utf-8", "replace"))
                except Exception:
                    pass
        # Tables named in registrations may live outside the preload (MSU's scripts/config, Modern Hooks').
        extra = None

        def more():
            nonlocal extra
            if extra is None:
                extra = []
                for n in names:
                    if n.endswith(".nut") and n not in texts and ("config/" in n or "hooks" in n or n.count("/") <= 2):
                        try:
                            extra.append(strip_comments(z.read(n).decode("utf-8", "replace")))
                        except Exception:
                            pass
            return extra

        def add(dep, conflict=False):
            if not dep or dep[0] in ("<", ">"):
                return
            kind, id, spec, details = dep
            if conflict or kind == "!":
                conflicts.setdefault(id, []).append(f"{spec} [{details}]" if details else spec)
            elif id == "vanilla":
                game.append(spec)
            elif id.startswith("dlc_"):
                dlc.append(id)
            else:
                reqs.setdefault(id, []).append(spec)

        for n, src in texts.items():
            uses_hooks |= "::Hooks." in src or "Hooks.register" in src
            uses_mods |= "mods_registerMod" in src or "mods_queue" in src
            calls_mods |= "::mods_" in src
            for m in REGISTER.finditer(src):
                args = re.split(r",(?![^(\[]*[)\]])", balanced(src, m.end() - 1))
                if len(args) < 2:
                    continue
                i = resolve_expr(args[0], [src]) or resolve_expr(args[0], [src], more())
                if not i or not re.fullmatch(r"[\w.]+", i):
                    continue
                v = resolve_expr(args[1], [src]) or resolve_expr(args[1], [src], more())
                if vf := reg(i).get("version_file"):
                    f, rx = vf.split(":", 1)
                    m2 = f in names and re.search(rx, z.read(f).decode("utf-8", "replace"))
                    v = m2[1] if m2 else v
                ids.append([i, v])
                if m[1] == "mods_registerMod":
                    q = re.search(r"mods_queue\s*\(", src[m.end():])
                    if q:
                        qargs = balanced(src, m.end() + q.end() - 1)
                        parts = re.split(r",(?![^(\[]*[)\]])", qargs, maxsplit=1)
                        if len(parts) > 1:
                            for s in req_strings(re.split(r",\s*function", parts[1])[0], src):
                                for x in s.split(","):
                                    add(parse_dep(x))
            for m in re.finditer(r"\.(require|conflictWith)\s*\(", src):
                for s in req_strings(balanced(src, m.end() - 1), src):
                    add(parse_dep(s), m[1] == "conflictWith")
        # Reforged keeps its conflicts in a file of its own, included from the preload.
        for n in names:
            if n.endswith(".nut") and n not in texts and not n.startswith("scripts/"):
                raw = z.read(n)
                if b".conflictWith" in raw:
                    src = strip_comments(raw.decode("utf-8", "replace"))
                    for m in re.finditer(r"\.conflictWith\s*\(", src):
                        for s in req_strings(balanced(src, m.end() - 1), src):
                            add(parse_dep(s), True)
    # Mods registering or queueing the old way need mod_hooks, those of Modern Hooks' API need it: a mod may do both.
    own = {i for i, _ in ids}
    # One registering nothing only hooks: any call to mod_hooks tells it needs it.
    if (uses_mods if own else calls_mods) and "mod_hooks" not in own:
        reqs.setdefault("mod_hooks", []).append("*")
    if uses_hooks and "mod_modern_hooks" not in own and own:
        reqs.setdefault("mod_modern_hooks", []).append("*")
    uniq = []
    for x in ids:
        if x not in uniq:
            uniq.append(x)
    one = lambda values: values[0] if len(values) == 1 else values
    return {"ids": uniq, "reqs": {i: join_specs(s) for i, s in reqs.items() if i not in own},
            "conflicts": {i: one(list(dict.fromkeys(c))) for i, c in conflicts.items()
                          if i not in own},
            "game": join_specs(game), "dlc": list(dict.fromkeys(dlc)), "compiled": compiled}


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


CACHE = WORK / "store_index.json"
ENTRIES = WORK / "store_entries.pickle"
FORMAT = 7  # raise when read_zip reads a zip otherwise: the cached results are of no use then


def file_stat(path):
    try:
        st = os.stat(path)
    except OSError:
        return None
    return st.st_size, st.st_mtime_ns


def _read_one(item):
    path, stat_key = item
    try:
        return path, stat_key, read_zip(path)
    except Exception as e:  # 7z or rar named .zip, as players post them
        return path, stat_key, {"ids": [], "reqs": {}, "conflicts": {}, "game": "*", "dlc": [],
                                "compiled": False, "bad": str(e)[:200]}


def read_all(paths):
    """read_zip of each path, cached in work/store_index.json by path, size, mtime and FORMAT."""
    cache = json.loads(CACHE.read_text()) if CACHE.exists() else {}
    todo, out = [], {}
    for p in paths:
        st = p.stat()
        key = f"{FORMAT} {st.st_size} {st.st_mtime_ns}"
        c = cache.get(str(p))
        if c and c["key"] == key:
            out[p] = c["data"]
        else:
            todo.append((p, key))
    if todo:
        print(f"bbtales: reading {len(todo)} store zips (cached in {CACHE.relative_to(HERE)}) ...", file=sys.stderr)
        with concurrent.futures.ThreadPoolExecutor(8) as ex:
            for p, key, data in ex.map(_read_one, todo):
                out[p] = data
                cache[str(p)] = {"key": key, "data": data}
        CACHE.parent.mkdir(parents=True, exist_ok=True)
        tmp = CACHE.with_suffix(f".{os.getpid()}")
        tmp.write_text(json.dumps(cache))
        tmp.replace(CACHE)
    return out


# --- The store ---

class Entry:
    """A mod as a launch mounts it: a store zip (by sha256), a zip named by path, a working copy (`dev`), or a stub dir."""

    def __init__(self, id, version, variant, source, path=None, sha=None, provides=(), reqs=(), name=None, dir=None):
        self.id, self.version, self.variant, self.source = id, version, variant, source
        self.path, self.sha, self.dir = path, sha, dir
        self.provides = dict(provides)  # id -> version, of every mod the zip registers
        self.reqs = dict(reqs)
        self.name = name or (path.name if path else None)  # the file name it is mounted under

    def lock(self):
        return {"id": self.id, "variant": self.variant, "version": self.version, "source": self.source,
                "sha256": self.sha, "file": self.name, **({"dir": str(self.dir)} if self.source == "dev" else {}),
                **({"path": str(self.path)} if self.source == "zip" else {})}

    def __repr__(self):
        return f"{self.id}{'[' + self.variant + ']' if self.variant else ''}=={self.version} ({self.source})"


def reg(id):
    return REGISTRY.get("mods", {}).get(id, {})


def variant_of(id, file_name):
    """The variant a file of `id` is: by the mod's own `variants` table, else the global one; None = default."""
    for name, rx in {**REGISTRY.get("variants", {}), **reg(id).get("variants", {})}.items():
        if re.search(rx, file_name):
            return name
    return reg(id).get("default")


def declared_version(row, file_name):
    if row and row.get("declared"):
        return row["declared"]
    if row and row.get("tag"):
        return row["tag"]
    m = re.search(r"[-_ ]v?(\d+(?:[.\-]\d+)*[a-z]?)(?:[-_ ][\w\- ]*)?\.zip$", file_name)
    if not m:
        return None
    # Nexus names put dashes for dots: mod_x-473-5-0e-1749340176.zip is 5.0e.
    m2 = re.search(r"-\d+-(\d+(?:-\d+)*[a-z]?)-\d{9,}", file_name)
    return m2[1].replace("-", ".") if m2 else m[1]


def clean_name(source, file_name):
    """The name a player has the file under: index copies carry a hash or id prefix."""
    if source == "local":
        return re.sub(r"^[0-9a-f]{12}-", "", file_name)
    if source in ("gh", "discord"):
        return re.sub(r"^\d+-", "", file_name)
    return file_name


class Store:
    def __init__(self, dev_dirs=()):
        self.dev = {}       # id -> (dir, prefix, version) of the user's working copies, the first dir of an id wins
        for d in dev_dirs:
            if info := dev_copy(d):
                self.dev.setdefault(info[0], info[1:])
        # Third-party and released zips
        self.entries = [e for e in self._kept() if e.id not in self.dev or self._is_release(e.id, e.source, e.name)]

    def _kept(self):
        """The entries of all the store's zips, kept between runs till one of those or an index changes: they take
        0.3 s to make."""
        made = json.dumps([REGISTRY, FORMAT, os.stat(__file__).st_mtime_ns], sort_keys=True, default=str)
        try:
            kept, stats, entries = pickle.loads(ENTRIES.read_bytes())
            if kept == made and all(file_stat(p) == st for p, st in stats):
                return entries
        except Exception:  # none yet, or of another Python
            pass
        # Before reading them: what changes meanwhile is read again by the next run.
        sources = {SOURCES / index for _, index, _ in INDICES} | {HERE / "mods"} | {SOURCES / d for _, _, d in INDICES}
        stats = [(str(p), file_stat(str(p))) for p in sources]
        rows = self._rows()
        zips = {str(p) for _, p, _ in rows}
        dirs = {os.path.dirname(p) for p in zips} - {p for p, _ in stats}
        stats += [(p, file_stat(p)) for p in zips | dirs]
        entries = self._load(rows)
        ENTRIES.parent.mkdir(parents=True, exist_ok=True)
        tmp = ENTRIES.with_suffix(f".{os.getpid()}")
        tmp.write_bytes(pickle.dumps((made, stats, entries), pickle.HIGHEST_PROTOCOL))
        tmp.replace(ENTRIES)
        return entries

    def _rows(self):
        rows = []
        mods_dir = HERE / "mods"
        for p in sorted(mods_dir.glob("*.zip")):
            rows.append(("bbtales", p, None))
        for src, index, d in INDICES:
            f = SOURCES / index
            if not f.exists():
                continue
            for line in f.read_text().splitlines():
                r = json.loads(line)
                p = SOURCES / d / r["file_name"]
                if p.exists():
                    rows.append((src, p, r))
        return rows

    def _load(self, rows):
        entries = []
        data = read_all([p for _, p, _ in rows])
        by_sha_row = {}
        for src, p, r in rows:
            if r and r.get("sha256"):
                by_sha_row.setdefault(r["sha256"], r)
        seen = set()
        for src, p, r in rows:
            d = data[p]
            sha = r.get("sha256") if r else None
            if not sha:  # mods/ and GitHub assets carry no hash in an index
                sha = self._sha(p)
            if src == "bbtales":
                r = by_sha_row.get(sha)
            if sha in seen:
                continue
            seen.add(sha)
            name = clean_name(src, p.name)
            if "_TMP" in name:  # local builds, not releases
                continue
            ids = [list(x) for x in d["ids"]]
            # Compiled preloads hide registrations: the index's (it decompiles them), or the registry's `match`.
            if not ids and r:
                ids = [list(x) for x in r.get("mods", [])]
            for id, info in REGISTRY.get("mods", {}).items():
                if "match" in info and re.search(info["match"], name) and id not in [i for i, _ in ids]:
                    ids.append([id, None])
            provides = {}
            for id, v in ids:
                if reg(id).get("version") == "declared" or not v:
                    v = declared_version(r, name) or v
                if v and (id not in provides or not provides[id]):
                    provides[id] = v
            for id, v in provides.items():
                entries.append(Entry(id, v, variant_of(id, name), src, p, sha, provides, d["reqs"], name))
        return entries

    def _sha(self, p):
        """sha256 of a store zip, cached in work/store_sha.json by path, size and mtime."""
        cache = WORK / "store_sha.json"
        if not hasattr(self, "_shas"):
            self._shas = json.loads(cache.read_text()) if cache.exists() else {}
        st = p.stat()
        key = f"{p} {st.st_size} {st.st_mtime_ns}"
        if key not in self._shas:
            self._shas[key] = sha256(p)
            cache.parent.mkdir(parents=True, exist_ok=True)
            tmp = cache.with_suffix(f".{os.getpid()}")
            tmp.write_text(json.dumps(self._shas))
            tmp.replace(cache)
        return self._shas[key]

    def _is_release(self, id, src, name):
        """The user's own mods: a published file, or a local one named as `make zip` names a release."""
        if src in ("nexus", "gh", "bbtales"):
            return True
        prefix = self.dev[id][1]
        return src == "local" and re.fullmatch(rf"{re.escape(prefix)}_\d+(\.\d+)*\.zip", name) is not None

    def dev_entry(self, id, d=None):
        """The working copy of id: the store's, or the one at d."""
        if d is not None:
            info = dev_copy(d)
            if not info or info[0] != id:
                raise SpecError(f"{id}@{d}: no working copy of {id} there" + (f", it registers {info[0]}" if info else ""))
            _, d, prefix, version = info
        else:
            d, prefix, version = self.dev[id]
            info = dev_info(d)  # the working copy may have changed since
            version = info[1] if info else version
        return Entry(id, version, None, "dev", None, None, {id: version}, dev_reqs(d, id), f"{prefix}_{version}.zip", d)

    def candidates(self, id, variant):
        return [e for e in self.entries if e.id == id and e.variant == variant]

    def variants(self, id):
        return sorted({e.variant or "" for e in self.entries if e.id == id})


def zip_entry(id, path, sha=None):
    """The zip at path, mounted as is under its own name: the game orders mods by file name; sha: a lock's."""
    if not path.is_file():
        raise SpecError(f"{id}@{path}: no such zip")
    d = read_zip(path)
    provides = {i: v or declared_version(None, path.name) for i, v in d["ids"]}
    if id not in provides:
        raise SpecError(f"{id}@{path}: the zip registers {', '.join(provides) or 'nothing'}, not {id}")
    h = sha256(path)
    if sha and h != sha:
        raise SpecError(f"--lock: {path} has changed since, its sha256 isn't {sha}")
    return Entry(id, provides[id], None, "zip", path, h, provides, d["reqs"])


# What a mod's dir holds besides the mod
NOT_SOURCES = {"tales", "tests", "docs", "unpacked", "unpacked_brushes", "work"}


def own_sources(d):
    """All dirs of a mod that look like a part of it."""
    return sorted(p.name for p in d.iterdir()
                  if p.is_dir() and p.name[0] not in "._" and p.name not in NOT_SOURCES)


def make_includes(d):
    """Generates the i_* files of a mod in a workshop having them."""
    tasks = d / "tasks.py"
    bb = next((p / "bb.py" for p in d.resolve().parents if (p / "bb.py").exists()), None)
    if bb and tasks.exists() and re.search(r"^INCLUDES\b", tasks.read_text(errors="replace"), re.M):
        subprocess.run([sys.executable, bb, "include"], cwd=d, capture_output=True)


def dev_copy(d):
    """(id, dir, zip prefix, version) of a working copy: its preload's registration, the prefix its Makefile's
    MOD_NAME or else the id."""
    info = dev_info(d)
    if not info:
        return None
    mk = (d / "Makefile").read_text() if (d / "Makefile").exists() else ""
    m = re.search(r'^MOD_NAME\s*=\s*"?([^"\s]+)', mk, re.M)
    prefix = info[0] if not m else m[1] if m[1] == "stdlib" else f"mod_{m[1]}"
    return info[0], d, prefix, info[1]


def dev_info(d):
    """(id, version) a working copy registers, from its preload (the registry's `version_file` where unreadable)."""
    srcs = []
    for p in sorted((d / "scripts/!mods_preload").glob("*.nut")):
        srcs.append(strip_comments(p.read_text(errors="replace")))
    config = [strip_comments(p.read_text(errors="replace")) for p in sorted((d / "scripts/config").glob("*.nut"))]
    for src in srcs:
        for m in REGISTER.finditer(src):
            args = re.split(r",(?![^(\[]*[)\]])", balanced(src, m.end() - 1))
            if len(args) < 2:
                continue
            i = resolve_expr(args[0], srcs, config)
            if not i or i.startswith(("vanilla", "test_")):
                continue
            v = resolve_expr(args[1], srcs, config)
            vf = reg(i).get("version_file")
            if vf:
                f, rx = vf.split(":", 1)
                v = re.search(rx, (d / f).read_text())[1]
            return i, v
    return None


def dev_reqs(d, id):
    """What a working copy requires, read as from its zip (a private one: bbtales runs in parallel)."""
    tmp = WORK / "store_dev"
    tmp.mkdir(parents=True, exist_ok=True)
    z = tmp / f"{d.name}.{os.getpid()}.{threading.get_ident()}.zip"
    with zipfile.ZipFile(z, "w") as zf:
        for p in (d / "scripts/!mods_preload").glob("*.nut"):
            zf.write(p, f"scripts/!mods_preload/{p.name}")
        for p in (d / "scripts/config").glob("*.nut") if (d / "scripts/config").exists() else []:
            zf.write(p, f"scripts/config/{p.name}")
    try:
        return read_zip(z)["reqs"]
    finally:
        z.unlink()


# --- Resolving ---

def best(cands, spec_text, latest=False):
    ok = [e for e in cands if match(e.version, spec_text) and (latest or not is_pre(e.version)
                                                                 or any(is_pre(c.split("=")[-1]) for c in spec_text.split(",") if "=" in c))]
    order = {s: i for i, s in enumerate(["bbtales", "gh", "nexus", "local", "discord"])}
    # Of bundles giving the same version of it, the one with the newer other mods.
    others = lambda e: tuple(vkey(e.provides[i]) or ((), 0, ()) for i in sorted(e.provides))
    ok.sort(key=lambda e: (vkey(e.version) or ((), 0, ()), -len(e.provides), others(e), -order[e.source]), reverse=True)
    return ok[0] if ok else None


def pick(store, spec):
    """The entry for one explicit spec."""
    if spec.source == "dev":
        if spec.path:
            return store.dev_entry(spec.id, spec.path)
        if spec.id not in store.dev:
            raise SpecError(f"{spec}: no working copy of {spec.id} (have {', '.join(sorted(store.dev)) or 'none'}): "
                           f"name its dir, {spec.id}@<path>, or add it to `dev` in bbtales.toml")
        e = store.dev_entry(spec.id)
        if spec.version and not match(e.version, spec.version):
            raise SpecError(f"{spec}: the working copy of {spec.id} is {e.version}")
        return e
    if spec.source == "zip":
        return zip_entry(spec.id, spec.path)
    cands = store.candidates(spec.id, spec.variant)
    if spec.source and spec.source.startswith("sha:"):
        found = [e for e in store.entries if e.sha and e.sha.startswith(spec.source[4:]) and e.id == spec.id]
        if not found:
            raise SpecError(f"{spec}: no store zip of {spec.id} with that sha256")
        return found[0]
    if spec.source and spec.source.startswith("nexus:"):
        mod, file = spec.source[6:].split("/")
        rows = {str(p): r for _, p, r in store._rows() if r}
        found = [e for e in store.entries if e.id == spec.id and (r := rows.get(str(e.path)))
                 and str(r.get("nexus_mod")) == mod and str(r.get("file_id")) == file]
        if not found:
            raise SpecError(f"{spec}: no store zip of Nexus mod {mod} file {file} registering {spec.id}")
        return found[0]
    e = best(cands, spec.version, spec.source == "latest")
    if e:
        return e
    if spec.id in store.dev and match(store.dev_entry(spec.id).version, spec.version):
        raise SpecError(f"{spec}: only the working copy of {spec.id} ({store.dev_entry(spec.id).version}) satisfies "
                        f"it, no release does; use {spec.id}@dev")
    have = sorted({e.version for e in cands}, key=lambda v: vkey(v) or ((), 0, ()))
    vs = store.variants(spec.id)
    raise SpecError(f"{spec}: no such version in the store; have {', '.join(have[-12:]) or 'none'}"
                    + (f"; variants: {', '.join(v or '(default)' for v in vs)}" if len(vs) > 1 or vs and vs[0] else ""))


def overridden(e, data):
    """`data`, read_zip's fields of an entry, with those of mods/registry.toml put over them."""
    out, info = dict(data), reg(e.id)
    ours = e.source == "dev" or re.search(REGISTRY.get("fixed", "$^"), e.name or "")
    sections = [s for k, s in info.items() if k[0] in "<>=!~" and not ours
                and e.version and match(e.version, k)]
    for section in [info, *sections]:
        for field in ("reqs", "conflicts"):
            for id, value in section.get(field, {}).items():
                deps = out[field] = dict(out.get(field, {}))
                if value is False:
                    deps.pop(id, None)
                elif field == "reqs":
                    deps[id] = expand(value, deps.get(id, "*"), e.version)
                else:
                    deps[id] = value
        out |= {f: section[f] for f in ("game", "dlc", "broken") if f in section}
    return out


def expand(spec, declared, version):
    """An override's spec with `{declared}` the mod's own one, `{version}` the mod's version."""
    clauses = [c for c in spec.split(",") if version or "{version}" not in c]
    return join_specs([c.replace("{declared}", declared).replace("{version}", version or "")
                       for c in clauses])


def resolve(store, specs, stubs=None, variant=None):
    """Entries for the specs and, transitively, what they require; `stubs` = {token: dir} of test-only mod dirs
    next to the scenario; `variant`: a language's, a mod's build in it where the store has one that fits."""
    def picked(s):
        if variant and s.variant is None and not s.default and s.source in (None, "latest") and store.candidates(s.id, variant):
            v = copy.copy(s)
            v.variant = variant
            try:
                return pick(store, v)
            except SpecError as err:
                have = ", ".join(sorted({c.version for c in store.candidates(s.id, variant)}, key=lambda x: vkey(x) or ((), 0, ())))
                raise NoVariant(f"a [{variant}] {s.text} (have {have})") from None
        return pick(store, s)

    chosen, stub_entries = {}, []
    explicit, excluded = {}, {s.id for s in specs if s.exclude}
    for s in specs:
        if s.exclude:
            continue
        if stubs and s.id in stubs and s.version == "" and s.source is None:
            stub_entries.append(Entry(s.id, None, None, "stub", None, None, {}, [], f"{s.id}.zip", stubs[s.id]))
            continue
        explicit[s.id] = s
    for s in explicit.values():
        chosen[s.id] = picked(s)
    constraints, plain = {}, {s.id for s in explicit.values() if s.default}
    for _ in range(20):
        changed = False
        provided = {i: (e, v) for e in chosen.values() for i, v in e.provides.items()}
        for e in list(chosen.values()):
            for id, sp in overridden(e, {"reqs": e.reqs})["reqs"].items():
                if id in excluded:
                    continue
                if sp != "*" and not any(c == sp for c, _ in constraints.get(id, [])):
                    constraints.setdefault(id, []).append((sp, e.id))
                spec_text = ",".join(c for c, _ in constraints.get(id, []))
                if e.id in plain:
                    plain.add(id)
                if id in provided:
                    pe, pv = provided[id]
                    localized = id in plain and id not in explicit and variant and pe.variant == variant
                    if match(pv, spec_text) and not localized:
                        continue
                    if id in explicit or pe.id != id:
                        raise SpecError(f"{e.id} requires {id} {sp}, but {pe} gives {pv}")
                if variant and id not in plain and (vc := store.candidates(id, variant)):
                    if not (ne := best(vc, spec_text)):
                        have = ", ".join(sorted({c.version for c in vc}, key=lambda v: vkey(v) or ((), 0, ())))
                        raise NoVariant(f"a [{variant}] {id}{spec_text} for {e.id} (have {have})")
                else:
                    ne = best(store.candidates(id, None), spec_text)
                if not ne or not match(ne.version, spec_text):
                    try:
                        pick(store, Spec(id + spec_text))  # raises with what the store has
                    except SpecError as err:
                        raise SpecError(f"{e.id} requires {id} {spec_text or '(any)'}: {err}") from None
                    raise SpecError(f"{e.id} requires {id} {spec_text}: nothing satisfies it")
                chosen[id] = ne
                changed = True
                break
            if changed:
                break
        if not changed:
            break
    return list(chosen.values()) + stub_entries


# --- Building and mounting ---

def build_dev(e, out_dir):
    """Zip a working copy, its own_sources() minus what git ignores, as `<prefix>_<version>.zip`."""
    src = e.dir
    run = lambda *cmd: subprocess.run(cmd, cwd=src, capture_output=True, text=True)
    make_includes(src)
    sources = own_sources(src)
    files = set()
    git = run("git", "ls-files", "--cached", "--others", "--exclude-standard", "--", *sources)
    if git.returncode or not git.stdout:  # not in git, or ignored by one above
        files.update(str(p.relative_to(src)) for s in sources for p in (src / s).rglob("*"))
    files.update(l for l in git.stdout.splitlines() if l)
    for s in sources:
        for p in (src / s).rglob("i_*") if (src / s).is_dir() else []:
            files.add(str(p.relative_to(src)))
    out_dir.mkdir(parents=True, exist_ok=True)
    tmp = out_dir / f"{e.name}.{os.getpid()}.{threading.get_ident()}.tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(files):
            if (src / f).is_file():
                z.write(src / f, f)
    e.path, e.sha = place_built(tmp, out_dir, e.name)
    return e.path


def place_built(tmp, out_dir, name):
    """(path, sha256) of a zip just built, moved to a dir of its content: a parallel run's rebuild never rewrites a zip
    a running game reads."""
    h = sha256(tmp)
    out = out_dir / h[:16] / name
    if out.exists():
        tmp.unlink()
        os.utime(out.parent)
    else:
        out.parent.mkdir(parents=True, exist_ok=True)
        tmp.replace(out)
    for d in out_dir.iterdir():  # no launch lasts a day
        if d.is_dir() and d != out.parent and time.time() - d.stat().st_mtime > 86400:
            shutil.rmtree(d, ignore_errors=True)
    return out, h


def mount_path(e):
    """The store zip under the name a player has it (index copies carry prefixes): a link if renamed."""
    if e.path.name == e.name:
        return e.path
    named = WORK / "store" / e.sha[:12] / e.name
    if not linked(named, e.path):
        named.parent.mkdir(parents=True, exist_ok=True)
        link(named, e.path)
    return named
