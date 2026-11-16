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
# Builtins 3.0 lacks for any type, so a call is a custom object's or an error: an error unless the receiver may be an
# object whose class has such a method (one without parameters in the linted files or LIBS).
MISSING = {"keys": "tables have no keys() in 3.0", "values": "tables have no values() in 3.0",
           "getroot": "closures have no getroot() in 3.0", "setroot": "closures have no setroot() in 3.0"}
# Calling the closure before the generator yields again: these methods run it right away (`::BBT.with` among them),
# as `t.battle` does its `setup`.
RUNS_NOW = {"map", "filter", "apply", "reduce", "sort", "call", "acall", "pcall", "pacall", "with"}
RUN_NOW_KEYS = {"setup"}


def LIBS():
    """Where mods' calls may lead: method names defined there make a call of an unknown receiver a custom one."""
    from config import BBM, STDLIB
    return [d for d in (STDLIB, BBM / "3rdparty/msu") if d.is_dir()]


def methods(dumps):
    """Names of the functions without parameters but `this`."""
    out = set()
    def walk(fn):
        if fn["nparams"] == 1 and isinstance(fn["name"], str):
            out.add(fn["name"])
        for f in fn["funcs"]:
            walk(f)
    for d in dumps:
        if "fn" in d:
            walk(d["fn"])
    return out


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
    if op in (JMP, JZ, JCMP, POSTFOREACH):
        return pc + 1 + a1
    return None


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
    """(pc of the call, method name or None, the call's instruction, (pc, register) of the receiver or None) per call: a
    call's function register pairs with the latest PREPCALLK (PREPCALL with a key register loaded from a literal)."""
    lits, prep, loaded = fn["lits"], {}, {}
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
            name, recv = prep.pop(a1, (None, None))
            yield pc, name, x, recv
        loaded.pop(a0, None)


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


def kinds(fn, outer_kinds=()):
    """pc -> {register: "table" | "array"} right before it: a literal, `vargv`, an array method's array, an outer
    variable of a known kind (`outer_kinds`, by index), moved along; lost where a jump lands, but a local set once keeps
    its kind for its whole scope. And {slot: kind} of such locals."""
    ins, known, out, at_write = fn["ins"], {}, {}, {}
    targets = {t for pc, x in enumerate(ins) if (t := jump_target(pc, x)) is not None}
    method = {pc: (name, recv) for pc, name, _, recv in calls(fn)}
    varargs = {l[1]: "array" for l in fn["locals"] if l[0] == "vargv"}
    known.update(varargs)
    for pc, x in enumerate(ins):
        op, a0, a1, a2, a3 = x
        if pc in targets:
            known = dict(varargs)
        out[pc] = dict(known)
        kind = None
        if op == NEWOBJ and a3 in (NOT_TABLE, NOT_ARRAY):
            kind = "table" if a3 == NOT_TABLE else "array"
        elif op in (MOVE, CLONE):
            kind = known.get(a1)
        elif op == GETOUTER and a1 < len(outer_kinds):
            kind = outer_kinds[a1]
        elif op == CALL and pc in method:
            name, recv = method[pc]
            if recv and out[recv[0]].get(recv[1]) == "array" and name in ("map", "filter", "slice"):
                kind = "array"
        for r in writes(x):
            known.pop(r, None)
            at_write.setdefault(r, []).append((pc, kind))
        if kind:
            known[a0] = kind
    once = {}
    for l in fn["locals"]:
        name, slot, start, end = l
        ws = at_write.get(slot, [])
        init = [k for wpc, k in ws if wpc < start][-1:]
        if init and init[0] and not any(start <= wpc <= end for wpc, _ in ws):
            once[slot] = init[0]
            for pc in range(start, min(end, len(ins) - 1) + 1):
                out[pc].setdefault(slot, init[0])
    return out, once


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


def lint_fn(fn, findings, custom, outer_kinds=()):
    ins = fn["ins"]
    kind, once = kinds(fn, outer_kinds)
    for child in fn["funcs"]:
        lint_fn(child, findings, custom, [once.get(src) if t == OT_LOCAL else outer_kinds[src] if 0 <= src < len(outer_kinds)
                                  else None for _, t, src in child["outers"]])
    for pc, name, (op, a0, a1, a2, a3), recv in calls(fn):
        line = line_of(fn, pc)
        of = kind[recv[0]].get(recv[1]) if recv else None
        if name in RETURN_NULL and (op == TAILCALL or a0 != DISCARDED) and of == "array" or \
                name == "clear" and (op == TAILCALL or a0 != DISCARDED) and of == "table":
            findings.append((line, "returns-null", f"`{name}()` returns null in 3.0: call it as a statement"))
        elif name in MISSING and a3 == 1 and (of is not None or name not in custom):
            findings.append((line, "missing", MISSING[name]))
        elif name == "reduce" and a3 == 3:
            findings.append((line, "reduce-init", "`reduce` takes no initial value in 3.0"))
        elif name == "tointeger" and a3 == 2:
            findings.append((line, "tointeger-base", "`tointeger` takes no base in 3.0"))
        elif name in ("tolower", "toupper") and a3 > 1:
            findings.append((line, "case-range", f"`{name}` takes no range in 3.0"))
        elif name in ("filter", "map") and of == "table":
            findings.append((line, "table-method", f"tables have no {name}() in 3.0"))
    if fn["generator"]:
        for pc, (op, a0, a1, a2, a3) in enumerate(ins):
            if op != CLOSURE:
                continue
            got = sorted({o[0] for o in fn["funcs"][a1]["outers"] if o[1] == OT_LOCAL})
            local = next((l for l in fn["locals"] if l[1] == a0 and pc <= l[2] <= pc + 1), None)
            hazard = read_after_yield(fn, pc, a0, local[3]) if local else \
                yields_after(fn, pc) and not runs_now(fn, pc) and not replaced_before_yield(fn, pc, a0)
            if got and hazard:
                body = fn["funcs"][a1]["lines"]
                names = ", ".join(f"`{n}`" for n in got)
                findings.append((body[0][1] if body else line_of(fn, pc), "generator-closure",
                                 f"a closure reads {names} of a generator that yields later: null there once it has "
                                 "yielded in 3.0"))


def lint(files, libs=None):
    """(file, line, rule, message) per finding. `libs`: dirs whose methods count as custom ones (default LIBS())."""
    out = []
    dumps = sqdump(files)
    custom = methods(dumps) | methods(sqdump([p for d in (LIBS() if libs is None else libs) for p in sorted(d.rglob("*.nut"))]))
    for d in dumps:
        f = d["file"]
        if "compile" in d:
            c = d["compile"]
            out.append((f, c.get("line"), "compile", f"doesn't compile in 3.0: {c['error']}"))
            continue
        findings = []
        lint_fn(d["fn"], findings, custom)
        lines = Path(f).read_text(errors="replace").splitlines()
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
