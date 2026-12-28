#!/usr/bin/env python3
"""What the original game's Squirrel 3.0 runs otherwise than the engine's 3.2, found in the bytecode its own compiler
makes (code/sq30, `sqdump`): compile errors, and calls that fail or return otherwise there.

    lint.py FILE|DIR...    # prints `file:line: message [rule]` per finding, exits 1 if any

A finding is silenced by `// lint: ok` on its line."""
import json, re, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent

# 3.0's opcodes (sqopcodes.h), in order from 0.
(LINE, LOAD, LOADINT, LOADFLOAT, DLOAD, TAILCALL, CALL, PREPCALL, PREPCALLK, GETK, MOVE, NEWSLOT, DELETE, SET, GET, EQ, NE,
 ADD, SUB, MUL, DIV, MOD, BITW, RETURN, LOADNULLS, LOADROOT, LOADBOOL, DMOVE, JMP, JCMP, JZ, SETOUTER, GETOUTER, NEWOBJ,
 APPENDARRAY, COMPARITH, INC, INCL, PINC, PINCL, CMP, EXISTS, INSTANCEOF, AND, OR, NEG, NOT, BWNOT, CLOSURE, YIELD, RESUME,
 FOREACH, POSTFOREACH, CLONE, TYPEOF, PUSHTRAP, POPTRAP, THROW, NEWSLOTA, GETBASE, CLOSE) = range(61)
NOT_TABLE, NOT_ARRAY = 0, 1
DISCARDED = 0xFF
OT_LOCAL = 0
# 3.0's array and table mutators return null; 3.2's the container.
RETURN_NULL = {"push", "append", "extend", "insert", "resize", "reverse", "sort", "clear"}
# Builtins 3.0 lacks: an error on a table or an array.
MISSING = {"keys": "tables have no keys() in 3.0", "values": "tables have no values() in 3.0",
           "getroot": "closures have no getroot() in 3.0", "setroot": "closures have no setroot() in 3.0"}
# Calling the closure before the generator yields again: these methods run it right away (`::Tales.with` among them),
# as `t.battle` does its `setup`.
RUNS_NOW = {"map", "filter", "apply", "reduce", "sort", "call", "acall", "pcall", "pacall", "with"}
RUN_NOW_KEYS = {"setup"}


def sqdump(files):
    """sqdump's JSON per file, built with codetest's Squirrel 3.0."""
    sys.path.insert(0, str(HERE / "code"))
    import codetest
    out = subprocess.run([codetest.sqdump(), *map(str, files)], capture_output=True, text=True, errors="replace").stdout
    return [json.loads(l) for l in out.splitlines()]


def line_of(fn, pc):
    line = None
    for op, ln in fn["lines"]:
        if op > pc:
            break
        line = ln
    return line


def jump_target(pc, ins):
    op, a0, a1, a2, a3 = ins
    if op in (JMP, JZ, JCMP, POSTFOREACH, AND, OR, FOREACH, PUSHTRAP):
        return pc + 1 + a1
    return None


def reachable(fn):
    """The pcs control can reach from the start."""
    ins, seen, todo = fn["ins"], set(), [0]
    while todo:
        pc = todo.pop()
        if pc in seen or pc >= len(ins):
            continue
        seen.add(pc)
        op, a0, a1, a2, a3 = ins[pc]
        if op in (RETURN, THROW):
            continue
        if (t := jump_target(pc, ins[pc])) is not None:
            todo.append(t)
            if op == JMP:
                continue
        todo.append(pc + 1)
    return seen


def passed_to_yield(fn, pc, reg, end):
    """Whether the closure in the register, set at `pc`, is passed on up to `end` and may be called once the function
    has yielded: into a call's argument or an array."""
    return any((op == MOVE and a1 == reg or op == APPENDARRAY and a1 == reg and a2 == 0) and
               yields_after(fn, i) and not runs_now(fn, i)
               for i, (op, a0, a1, a2, a3) in enumerate(fn["ins"][:end + 1]) if i > pc)


def yields_after(fn, pc):
    """Whether the function may yield after `pc`: a later yield, or one in a loop around it."""
    ins = fn["ins"]
    yields = [i for i, x in enumerate(ins) if x[0] == YIELD]
    if any(y > pc for y in yields):
        return True
    for j, x in enumerate(ins):
        t = jump_target(j, x)
        if t is not None and j > pc and t <= pc and any(t <= y <= j for y in yields):
            return True
    return False


def reads(ins, reg):
    """Whether an instruction reads the register: its register operands as 3.0's VM (sqvm.cpp) takes them."""
    op, a0, a1, a2, a3 = ins
    if op in (CALL, TAILCALL):
        regs = (a1, *range(a2, a2 + a3))
    elif op in (MOVE, NEG, NOT, BWNOT, TYPEOF, CLONE, INCL, PINCL, RESUME):
        regs = (a1,)
    elif op == DMOVE:
        regs = (a1, a3)
    elif op in (PREPCALLK, GETK, AND, OR, SETOUTER):
        regs = (a2,)
    elif op in (PREPCALL, GET, DELETE, ADD, SUB, MUL, DIV, MOD, BITW, CMP, EXISTS, INSTANCEOF, INC, PINC):
        regs = (a1, a2)
    elif op in (SET, NEWSLOT, NEWSLOTA):
        regs = (a1, a2, a3)
    elif op in (EQ, NE):
        regs = (a2,) if a3 else (a1, a2)
    elif op == COMPARITH:
        regs = (a1 >> 16, a1 & 0xFFFF, a2)
    elif op == APPENDARRAY:
        regs = (a0, a1) if a2 == 0 else (a0,)
    elif op in (RETURN, YIELD):
        regs = (a1,) if a0 != DISCARDED else ()
    elif op in (JZ, THROW, FOREACH, POSTFOREACH):
        regs = (a0,)
    elif op == JCMP:
        regs = (a0, a2)
    elif op == CLOSE:
        regs = (a1,)
    else:
        regs = ()
    return reg in regs


def read_after_yield(fn, pc, reg, end):
    """Whether the register, set at `pc`, is read up to `end` after the function may have yielded."""
    ins = fn["ins"]
    yields = [i for i, x in enumerate(ins) if x[0] == YIELD]
    loops = [(t, j) for j, x in enumerate(ins) if (t := jump_target(j, x)) is not None and t <= j]
    for r in range(pc + 1, min(end, len(ins) - 1) + 1):
        if reads(ins[r], reg) and (any(pc < y < r for y in yields) or
                                   any(t <= pc < j and t <= r <= j and any(t <= y <= j for y in yields) for t, j in loops)):
            return True
    return False


def calls(fn):
    """(pc of the call, the called function's name or None, the call's instruction, (pc, register) of the receiver or
    None) per call. A method's function register pairs with the latest PREPCALLK (PREPCALL with a key register loaded
    from a literal); a plain call's names its function by the local, the outer variable or the slot it came from."""
    lits, prep, loaded, named = fn["lits"], {}, {}, {}
    for pc, x in enumerate(fn["ins"]):
        op, a0, a1, a2, a3 = x
        if op in (LOAD, DLOAD):
            loaded[a0] = lits[a1]
            if op == DLOAD:
                loaded[a2] = lits[a3]
            continue
        if op in (PREPCALLK, PREPCALL):
            name = lits[a1] if op == PREPCALLK else loaded.get(a1)
            prep[a0] = (name if isinstance(name, str) else None, (pc, a2))
        elif op in (CALL, TAILCALL):
            if a1 in prep:
                name, recv = prep.pop(a1)
            else:
                local = next((l[0] for l in fn["locals"] if l[1] == a1 and l[2] <= pc <= l[3]), None)
                name, recv = named.get(a1, local), None
            yield pc, name, x, recv
        loaded.pop(a0, None)
        named.pop(a0, None)
        if op == GETK and isinstance(lits[a1], str):
            named[a0] = lits[a1]
        elif op == GETOUTER:
            named[a0] = fn["outers"][a1][0]


def writes(ins):
    """The registers an instruction sets."""
    op, a0, a1, a2, a3 = ins
    if op in (JMP, JZ, JCMP, POSTFOREACH, APPENDARRAY, RETURN, THROW, PUSHTRAP, POPTRAP, CLOSE, LINE):
        return ()
    if op in (SET, NEWSLOT, SETOUTER, CALL, YIELD, NEWSLOTA) and a0 == DISCARDED:
        return ()
    if op == LOADNULLS:
        return tuple(range(a0, a0 + a1))
    if op == DMOVE:
        return (a0, a2)
    if op == FOREACH:
        return (a2, a2 + 1, a2 + 2)
    if op in (INCL, PINCL):
        return (a0, a1)
    return (a0,)


def static(fn):
    """What doesn't change between passes, cached on the function: its calls, jump targets, reachable pcs."""
    if "_calls" not in fn:
        fn["_calls"] = list(calls(fn))
        fn["_targets"] = {t for pc, x in enumerate(fn["ins"]) if (t := jump_target(pc, x)) is not None}
        fn["_reachable"] = reachable(fn)
        fn["_writes"] = [writes(x) for x in fn["ins"]]
    return fn


# Kinds of values, as strings: "array"; "table" (keys unknown), "table#<id>" (a literal: its keys are facts);
# "class#<id>", "instance#<id>" (a Squirrel class, or a game script's template: "bb:scripts/..."); "native#<Class>" (an
# engine object, natives.json); "closure#<id>"; "path#a.b" (a global not known further, "path#" the root); "null".
class Facts:
    """What the program says of its values, gathered over all its functions: each pass reads the last one's facts."""

    def __init__(self, natives=None):
        self.natives = natives or {"globals": {}, "classes": {}}
        self.returns = {}   # function id -> kind
        self.by_name = {}   # function name -> the kind every function of that name returns
        self.tables = {}    # table id -> {key: kind}
        self.classes = {}   # class id -> {"base": class id, "members": {key: kind}, "fields": {key: kind}}
        self.globals = {}   # dotted path -> kind
        self.owner = {}     # function id -> class id, for methods

    def __eq__(self, other):
        return all(getattr(self, k) == getattr(other, k)
                   for k in ("returns", "by_name", "tables", "classes", "globals", "owner"))

    def cls(self, cid):
        return self.classes.get(cid) or {"base": None, "members": {}, "fields": {}}

    def member(self, cid, key, seen=()):
        """A class's member or field, its base's otherwise; a template's members are its table's keys."""
        c = self.cls(cid)
        # A field set by the class's own methods beats its declaration (`Field = null`)
        if c["fields"].get(key) is not None:
            return True, c["fields"][key]
        if key in c["members"] or key in c["fields"]:
            return True, c["members"].get(key)
        if c["base"] and c["base"] not in seen:
            return self.member(c["base"], key, seen + (cid,))
        return False, None


def native_kind(k):
    """A natives.json kind as ours: an engine instance, or a script table whose delegates hold natives (an entity),
    is an object of its own methods."""
    if isinstance(k, str) and k.startswith(("instance:", "table:")):
        return "native#" + k.split(":", 1)[1]
    return k if k in ("array", "table") else None


class Votes:
    """The kinds each fact got this pass; a fact is a kind only if all agree, null aside (a value a method is called
    on isn't null there)."""

    def __init__(self):
        self.returns, self.by_name, self.tables, self.globals = {}, {}, {}, {}
        self.members, self.fields, self.bases, self.templates = {}, {}, {}, {}

    @staticmethod
    def add(store, key, kind):
        # A reference to a global of unknown kind isn't a kind: following such aliases moves a hop a pass
        store.setdefault(key, set()).add(None if isinstance(kind, str) and kind.startswith("path#") else kind)

    @staticmethod
    def resolve(store):
        out = {}
        for key, ks in store.items():
            ks = ks - {"null"}
            out[key] = next(iter(ks)) if len(ks) == 1 else None
        return out

    def facts(self, natives):
        f = Facts(natives)
        f.returns, f.by_name, f.globals = self.resolve(self.returns), self.resolve(self.by_name), self.resolve(self.globals)
        f.tables = {tid: self.resolve(keys) for tid, keys in self.tables.items()}
        for cid in self.bases.keys() | self.members.keys() | self.fields.keys() | self.templates.keys():
            base = self.resolve({0: self.bases.get(cid, set())}).get(0)
            members = self.resolve(self.members.get(cid, {}))
            for tid in self.templates.get(cid, ()):
                members.update(f.tables.get(tid, {}))
            f.classes[cid] = {"base": base, "members": members, "fields": self.resolve(self.fields.get(cid, {}))}
        for cid, c in f.classes.items():
            for k in c["members"].values():
                if isinstance(k, str) and k.startswith("closure#"):
                    f.owner[k[8:]] = cid
        return f


def script_path(file):
    """A game script's path, as `::new` and `inherit` name it: scripts/... without .nut."""
    i = str(file).replace("\\", "/").rfind("/scripts/")
    return str(file)[i + 1:-4] if i >= 0 and str(file).endswith(".nut") else None


def call_result(name, recv_kind, fn_kind, args, facts, votes, file):
    """The kind a call gives: a method of a known receiver, a function of a known kind, or by the function's name."""
    lit = args[0] if args else None
    if name == "new" and isinstance(lit, str) and lit.startswith("scripts/"):
        return "instance#bb:" + lit
    if name == "inherit" and isinstance(lit, str) and lit.startswith("scripts/"):
        cid = "bb:" + (script_path(file) or str(file))
        if votes is not None:
            Votes.add(votes.bases, cid, "bb:" + lit)
            if len(args) > 1 and isinstance(args[1], str) and args[1].startswith("table#"):
                votes.templates.setdefault(cid, set()).add(args[1][6:])
        return "class#" + cid
    k = recv_kind if recv_kind is not None else fn_kind
    if recv_kind is not None:
        if recv_kind == "array":
            return "array" if name in ("map", "filter", "slice") else None
        if recv_kind.startswith(("instance#", "class#")):
            found, m = facts.member(recv_kind.split("#", 1)[1], name)
            return facts.returns.get(m[8:]) if found and isinstance(m, str) and m.startswith("closure#") else None
        if recv_kind.startswith("table#"):
            m = facts.tables.get(recv_kind[6:], {}).get(name)
            return facts.returns.get(m[8:]) if isinstance(m, str) and m.startswith("closure#") else None
        if recv_kind.startswith("native#"):
            return native_kind(facts.natives["classes"].get(recv_kind[7:], {}).get(name))
        if recv_kind.startswith("path#") and name:
            path = (recv_kind[5:] + "." if recv_kind[5:] else "") + name
            k = facts.globals.get(path)
            if k is None and path in facts.natives["globals"]:
                return native_kind(facts.natives["globals"][path])
        elif recv_kind == "table":
            return None
    if isinstance(k, str):
        if k.startswith("closure#"):
            return facts.returns.get(k[8:])
        if k.startswith("class#"):
            return "instance#" + k[6:]
    return facts.by_name.get(name)


def kinds(fn, facts, votes=None, outer_kinds=(), this=None, file=None):
    """{pc: the receiver's kind} of method calls, following the kinds of registers: literals, `vargv`, calls
    (call_result), fields and globals (facts), outer variables (`outer_kinds`, by index), moved along; lost where a
    jump lands. Votes the facts this function shows (`votes`). And {slot: kind} of locals set once, which keep it
    for their whole scope."""
    static(fn)
    ins, lits, known, at_write = fn["ins"], fn["lits"], {}, {}
    pinned = {l[1]: "array" for l in fn["locals"] if l[0] == "vargv"}
    if this is not None:
        pinned[0] = this
    known.update(pinned)
    method = {pc: (name, recv) for pc, name, _, recv in fn["_calls"]}
    loaded, recv_at, recv_kind, recv_reg, recv_slot = {}, {}, {}, {}, {}
    pid = fn["_id"]
    for pc, x in enumerate(ins):
        op, a0, a1, a2, a3 = x
        if pc in fn["_targets"]:
            known = dict(pinned)
        kind, new_loaded = None, {}
        if op in (LOAD, DLOAD):
            new_loaded[a0] = lits[a1]
            if op == DLOAD:
                new_loaded[a2] = lits[a3]
        elif op == NEWOBJ:
            if a3 == NOT_ARRAY:
                kind = "array"
            elif a3 == NOT_TABLE:
                kind = f"table#{pid}@{pc}"
                if votes is not None:
                    votes.tables.setdefault(kind[6:], {})
            else:
                kind = f"class#{pid}@{pc}"
                if votes is not None and a1 != -1 and isinstance(known.get(a1), str) and known[a1].startswith("class#"):
                    Votes.add(votes.bases, kind[6:], known[a1][6:])
        elif op in (MOVE, CLONE):
            kind = known.get(a1)
        elif op == LOADNULLS:
            kind = "null"
        elif op == LOADROOT:
            kind = "path#"
        elif op == CLOSURE:
            kind = "closure#" + fn["funcs"][a1]["_id"]
        elif op == GETOUTER and a1 < len(outer_kinds):
            kind = outer_kinds[a1]
        elif op == GETK:
            kind = field(known.get(a2), lits[a1], facts)
        elif op in (PREPCALLK, PREPCALL):
            recv_at[a0] = known.get(a2)
            recv_reg[a0] = a2
        elif op in (CALL, TAILCALL) and pc in method:
            name, recv = method[pc]
            rk = recv_at.pop(a1, None) if recv else None
            recv_kind[pc] = rk
            if recv:
                recv_slot[pc] = recv_reg.pop(a1, None)
            args = [known.get(r) if r not in loaded else loaded[r] for r in range(a2 + 1, a2 + a3)]
            kind = call_result(name, rk, None if recv else known.get(a1), args, facts, votes, file)
        elif op in (NEWSLOT, SET, NEWSLOTA) and votes is not None and isinstance(loaded.get(a2), str):
            slot(votes, known.get(a1), loaded[a2], known.get(a3), a1 == 0 and this is not None and op != NEWSLOTA)
        elif op == RETURN and votes is not None and pc in fn["_reachable"]:
            k = known.get(a1) if a0 != DISCARDED else "null"
            Votes.add(votes.returns, pid, k)
            if isinstance(fn["name"], str):
                Votes.add(votes.by_name, fn["name"], k)
        if op in (SET, NEWSLOT) and a0 != DISCARDED:
            kind = known.get(a3)
        writes_ = fn["_writes"][pc]
        if writes_:
            for r in writes_:
                known.pop(r, None)
                loaded.pop(r, None)
                at_write.setdefault(r, []).append((pc, kind))
            if kind:
                for r in (writes_ if op == LOADNULLS else (a0,)):
                    known[r] = kind
        loaded.update(new_loaded)
    once = {}
    for name, slot_, start, end in fn["locals"]:
        ws = at_write.get(slot_, [])
        init = [k for wpc, k in ws if wpc < start][-1:]
        if init and init[0] and init[0] != "null" and not any(start <= wpc <= end for wpc, _ in ws):
            once[slot_] = init[0]
            for pc, reg in recv_slot.items():
                if reg == slot_ and start <= pc <= end and recv_kind.get(pc) is None:
                    recv_kind[pc] = init[0]
    return recv_kind, once


def field(obj, key, facts):
    """The kind of obj.key."""
    if not isinstance(obj, str) or not isinstance(key, str):
        return None
    if obj.startswith("path#"):
        path = (obj[5:] + "." if obj[5:] else "") + key
        if path in facts.globals:
            return facts.globals[path]
        if path in facts.natives["globals"]:
            return native_kind(facts.natives["globals"][path])
        return "path#" + path
    if obj.startswith("table#"):
        return facts.tables.get(obj[6:], {}).get(key)
    if obj.startswith(("instance#", "class#")):
        return facts.member(obj.split("#", 1)[1], key)[1]
    if obj.startswith("native#"):
        return native_kind(facts.natives.get("props", {}).get(obj[7:], {}).get(key))
    return None


def slot(votes, obj, key, value, own_field):
    """Vote a slot set: a table literal's key, a global, a class's member, or a field the class's own method sets."""
    if not isinstance(obj, str):
        return
    if obj.startswith("table#"):
        Votes.add(votes.tables.setdefault(obj[6:], {}), key, value)
    elif obj.startswith("path#"):
        Votes.add(votes.globals, (obj[5:] + "." if obj[5:] else "") + key, value)
    elif obj.startswith("class#"):
        Votes.add(votes.members.setdefault(obj[6:], {}), key, value)
    elif obj.startswith("instance#") and own_field:
        Votes.add(votes.fields.setdefault(obj[9:], {}), key, value)


def builtin(kind, name, facts):
    """Which builtin a method call reaches: "array", "table", or None (a member of the object's own, or unknown)."""
    if kind == "array" or kind == "table":
        return kind
    if isinstance(kind, str) and kind.startswith("table#") and name not in facts.tables.get(kind[6:], {}):
        return "table"
    return None


def paths(fn):
    """pc -> {register: path} right before it, for registers holding `::a.b.c` or a field chain off a local."""
    ins, lits, known, out = fn["ins"], fn["lits"], {}, {}
    slots = {l[1] for l in fn["locals"]}
    for pc, x in enumerate(ins):
        op, a0, a1, a2, a3 = x
        out[pc] = dict(known)
        path = ("::",) if op == LOADROOT else None
        if op == GETK and (base := known.get(a2) or (("local", a2) if a2 in slots else None)):
            path = base + (lits[a1],)
        for r in writes(x):
            known.pop(r, None)
        if path:
            known[a0] = path
    return out


def replaced_before_yield(fn, pc, reg):
    """Whether the closure made at `pc` is set into a field that is set again before the function next yields."""
    ins, at = fn["ins"], paths(fn)
    key = lambda spc, r: next((fn["lits"][x[2]] for x in reversed(ins[:spc]) if x[0] == LOAD and x[1] == r), None)
    for spc in range(pc + 1, len(ins)):
        op, a0, a1, a2, a3 = ins[spc]
        if op == YIELD:
            return False
        if op == SET and a3 == reg and a1 in at[spc]:
            field = at[spc][a1] + (key(spc, a2),)
            for rpc in range(spc + 1, len(ins)):
                rop, r0, r1, r2, r3 = ins[rpc]
                if rop == YIELD:
                    return False
                if rop == SET and r1 in at[rpc] and at[rpc][r1] + (key(rpc, r2),) == field:
                    return True
            return False
    return False


def runs_now(fn, pc):
    """Whether the closure made at `pc` goes straight to a method in RUNS_NOW, or to a RUN_NOW_KEYS slot of a table."""
    ins, reg = fn["ins"], fn["ins"][pc][1]
    for cpc, name, (op, a0, a1, a2, a3), _ in calls(fn):
        if cpc > pc and a2 <= reg < a2 + a3:
            break
    else:
        name, cpc = None, len(ins)
    for spc in range(pc + 1, cpc):
        op, a0, a1, a2, a3 = ins[spc]
        if op == NEWSLOT and a3 == reg:
            key = next((fn["lits"][x[2]] for x in reversed(ins[:spc]) if x[0] == LOAD and x[1] == a2), None)
            return key in RUN_NOW_KEYS
    return name in RUNS_NOW


def outer_kinds_of(child, once, outer_kinds):
    """The kinds of a nested function's outer variables: its parent's locals set once, or the parent's own outers."""
    return [once.get(src) if t == OT_LOCAL else outer_kinds[src] if 0 <= src < len(outer_kinds) else None
            for _, t, src in child["outers"]]


def functions(d):
    """(function, outer kinds getter args) of a file: each with an id, top-level first."""
    def walk(fn, path):
        fn["_id"] = f"{d['file']}:{'.'.join(map(str, path))}"
        yield fn
        for i, child in enumerate(fn["funcs"]):
            yield from walk(child, path + (i,))
    return walk(d["fn"], ())


def visit(d, facts, votes, on_fn=None):
    """Runs kinds() over a file's functions, parents first, with their outer kinds and `this`."""
    def walk(fn, outer_kinds, top):
        this = "path#" if top else ("instance#" + facts.owner[fn["_id"]] if fn["_id"] in facts.owner else None)
        recv_kind, once = kinds(fn, facts, votes, outer_kinds, this, d["file"])
        if on_fn:
            on_fn(fn, recv_kind)
        for child in fn["funcs"]:
            walk(child, outer_kinds_of(child, once, outer_kinds), False)
    walk(d["fn"], (), True)


def analyze(dumps, natives=None):
    """The program's facts, to a fixed point: a pass reads the facts of the one before."""
    for d in dumps:
        if "fn" in d:
            for fn in functions(d):
                static(fn)
    facts = Facts(natives)
    for _ in range(10):
        votes = Votes()
        for d in dumps:
            if "fn" in d:
                visit(d, facts, votes)
        new = votes.facts(natives)
        if new == facts:
            break
        facts = new
    return facts


def argument(fn, pc, reg):
    """The function literal in the register at the call at `pc`, or None."""
    for x in reversed(fn["ins"][:pc]):
        if reg in writes(x):
            return fn["funcs"][x[2]] if x[0] == CLOSURE else None
    return None


def lint_fn(fn, findings, facts, recv_kind):
    ins = fn["ins"]
    for pc, name, (op, a0, a1, a2, a3), recv in fn["_calls"]:
        line = line_of(fn, pc)
        rk = recv_kind.get(pc)
        of = builtin(rk, name, facts)
        used = op == TAILCALL or a0 != DISCARDED
        if name in RETURN_NULL and used and of == "array" or name == "clear" and used and of == "table":
            findings.append((line, "returns-null", f"`{name}()` returns null in 3.0: call it as a statement"))
        elif name in MISSING and a3 == 1 and of is not None:
            findings.append((line, "missing", MISSING[name]))
        elif name == "assert" and recv and a3 > 2 and field(rk, name, facts) is None:
            findings.append((line, "assert-message", "`assert` takes no message in 3.0"))
        elif not recv or field(rk, name, facts) is not None or builtin(rk, name, facts) is None and \
                isinstance(rk, str) and rk.startswith(("instance#", "class#", "native#", "table#")):
            pass
        elif name == "reduce" and a3 == 3:
            findings.append((line, "reduce-init", "`reduce` takes no initial value in 3.0"))
        elif name == "tointeger" and a3 == 2:
            findings.append((line, "tointeger-base", "`tointeger` takes no base in 3.0"))
        elif name in ("tolower", "toupper") and a3 > 1:
            findings.append((line, "case-range", f"`{name}` takes no range in 3.0"))
        elif name in ("filter", "map") and of == "table":
            findings.append((line, "table-method", f"tables have no {name}() in 3.0"))
        elif name in ("map", "apply") and a3 == 2 and (cb := argument(fn, pc, a2 + 1)) and \
                cb["required"] > 2:
            findings.append((line, "map-params", f"`{name}` passes the value only in 3.0: a function "
                             "requiring more parameters throws"))
    if fn["generator"]:
        for pc, (op, a0, a1, a2, a3) in enumerate(ins):
            if op != CLOSURE:
                continue
            got = sorted({o[0] for o in fn["funcs"][a1]["outers"] if o[1] == OT_LOCAL})
            local = next((l for l in fn["locals"] if l[1] == a0 and pc <= l[2] <= pc + 1), None)
            hazard = read_after_yield(fn, pc, a0, local[3]) or passed_to_yield(fn, pc, a0, local[3]) if local else \
                yields_after(fn, pc) and not runs_now(fn, pc) and not replaced_before_yield(fn, pc, a0)
            if got and hazard:
                body = fn["funcs"][a1]["lines"]
                names = ", ".join(f"`{n}`" for n in got)
                findings.append((body[0][1] if body else line_of(fn, pc), "generator-closure",
                                 f"a closure reads {names} of a generator that yields later: null there once it has "
                                 "yielded in 3.0"))


def natives():
    """The engine objects' kinds (natives.json, recorded from the game), if there."""
    p = HERE / "natives.json"
    return json.loads(p.read_text()) if p.exists() else None


def copied_sums(text):
    """Lines of `local a = x * y, b = a`: 3.0 leaves x in a. Its bytecode is that of `a = x, b = a * y`,
    so it's looked for in the source."""
    fill = lambda c: lambda m: re.sub(r"[^\n]", c, m[0])
    text = re.sub(r'//[^\n]*|/\*.*?\*/|(@"(?:[^"]|"")*"|"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\])+\')',
                  lambda m: fill("_" if m[1] else " ")(m), text, flags=re.S)
    # A call's or an index's brackets are a part of the operand, other parentheses only group
    flat = None
    while flat != text:
        flat = text
        text = re.sub(r"(?<=\w)\([^()\[\]{}]*\)|\[[^()\[\]{}]*\]", fill("_"), text)
        text = re.sub(r"(?<!\w)\(([^()\[\]{}]*)\)", r" \1 ", text)
    out = []
    for m in re.finditer(r"\blocal\s[^;{}]*", text):
        for v in re.finditer(r"\b(\w+)\s*=(?!=)([^,=?@<>!]*(?:<<|>>)?[^,=?@<>!]*),\s*\w+\s*=\s*\1\s*(?=[,;\n]|$)",
                             m[0]):
            if re.search(r"\w\s*(?:[-+*/%^]|(?<!&)&(?!&)|(?<!\|)\|(?!\|)|<<|>>)\s*[\w.:-]", v[2]):
                out.append(text.count("\n", 0, m.start() + v.start()) + 1)
    return out


def lint(files):
    """(file, line, rule, message) per finding."""
    out = []
    dumps = sqdump(files)
    facts = analyze(dumps, natives())
    for d in dumps:
        f = d["file"]
        if "compile" in d:
            c = d["compile"]
            out.append((f, c.get("line"), "compile", f"doesn't compile in 3.0: {c['error']}"))
            continue
        findings = []
        visit(d, facts, None, lambda fn, recv_kind: lint_fn(fn, findings, facts, recv_kind))
        text = Path(f).read_text(errors="replace")
        lines = text.splitlines()
        findings += [(line, "copied-sum", "3.0 leaves only the left operand in the first variable here:"
                      " declare its copy on its own") for line in copied_sums(text)]
        for line, rule, msg in sorted(set(findings), key=lambda x: (x[0] or 0, x[1], x[2])):
            if line and line <= len(lines) and re.search(r"//\s*lint:\s*ok\b", lines[line - 1]):
                continue
            out.append((f, line, rule, msg))
    return out


def main():
    files = []
    for a in sys.argv[1:] or ["."]:
        p = Path(a)
        files += sorted(p.rglob("*.nut")) if p.is_dir() else [p]
    found = lint(files)
    for f, line, rule, msg in found:
        print(f"{f}:{line}: {msg} [{rule}]")
    sys.exit(1 if found else 0)


if __name__ == "__main__":
    main()
