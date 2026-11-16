"""lint.py on lint_cases.nut: exactly the findings its `expect:` comments name. Run: python3 -m pytest test_lint.py"""
import re
from pathlib import Path

import lint

HERE = Path(__file__).resolve().parent


def expected(path):
    lines = path.read_text().splitlines()
    return [(i, m[1]) for i, l in enumerate(lines, 1) if (m := re.search(r"expect: ([\w-]+)", l))]


def test_cases():
    # A compile error ends the file's bytecode, so it goes on a copy without it
    src = HERE / "lint_cases.nut"
    text = src.read_text()
    cut = text.index('test("compile"')
    body = HERE / "work/lint_cases_body.nut"
    body.parent.mkdir(exist_ok=True)
    body.write_text(text[:cut])
    found = [(line, rule) for _, line, rule, _ in lint.lint([body, src])]
    want = [e for e in expected(src) if e[0] < text[:cut].count("\n") + 1]
    assert found == want + [(text[:cut].count("\n") + 2, "compile")]
