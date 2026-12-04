#!/usr/bin/env python3
"""The Codex config.toml templates and command rules of adapters/codex (#1078).

Checks without Codex:
  - both templates are valid TOML (tomllib, Python 3.11+; tomli on older
    Pythons; with neither the TOML cases fail and say what to install);
  - every key is one the Codex configuration reference documents, with a value
    it allows (the table KNOWN_KEYS, each row checked as docs/guides/CODEX.md
    records);
  - the Windows template is the POSIX one plus [windows];
  - rules/default.rules parses as the prefix_rule() calls Codex reads, each
    example matches or misses its rule as declared, and every rule forbids.

The same rules file is put to `codex execpolicy check` and to the guards by
tests/scripts/test-codex-rules.sh. Each case names the defect it catches.

Run: python3 tests/scripts/test_codex_config.py
"""

import ast
import shlex
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
POSIX = REPO / "adapters" / "codex" / "config" / "config.posix.toml"
WINDOWS = REPO / "adapters" / "codex" / "config" / "config.windows.toml"
RULES = REPO / "adapters" / "codex" / "rules" / "default.rules"

# Dotted key -> allowed values (a set) or a Python type. Source: the Codex
# configuration reference (learn.chatgpt.com/docs/config-file/config-reference)
# and codex-cli 0.172.0, which loads each value (docs/guides/CODEX.md, Config
# Templates). A key added to a template without a row here fails.
KNOWN_KEYS = {
    "approval_policy": {"on-request", "never"},
    "sandbox_mode": {"read-only", "workspace-write", "danger-full-access"},
    "sandbox_workspace_write.network_access": bool,
    "features.hooks": bool,
    "windows.sandbox": {"mxc", "elevated", "unelevated"},
}

RULE_ARGS = {"pattern", "decision", "justification", "match", "not_match"}
DECISIONS = {"allow", "prompt", "forbidden"}

PASSED = 0
FAILED = 0


def check(label, ok, detail=""):
    global PASSED, FAILED
    if ok:
        PASSED += 1
        print(f"  PASS: {label}")
    else:
        FAILED += 1
        print(f"  FAIL: {label}" + (f" -- {detail}" if detail else ""))


def load_toml_module():
    try:
        import tomllib  # Python 3.11+

        return tomllib
    except ModuleNotFoundError:
        try:
            import tomli  # the same parser, for Python 3.10 and older

            return tomli
        except ModuleNotFoundError:
            return None


def leaves(table, prefix=""):
    for key, value in table.items():
        dotted = f"{prefix}{key}"
        if isinstance(value, dict):
            yield from leaves(value, dotted + ".")
        else:
            yield dotted, value


def value_ok(rule, value):
    if isinstance(rule, set):
        return value in rule
    return type(value) is rule


def test_templates():
    print("=== config.toml templates ===")
    toml = load_toml_module()
    if toml is None:
        # Defect: the templates go unchecked on a Python without a TOML parser.
        check("a TOML parser is available", False,
              "needs Python 3.11+ (tomllib) or `pip install tomli`")
        return
    docs = {}
    for path in (POSIX, WINDOWS):
        raw = path.read_bytes()
        # Defect: a template with non-ASCII bytes, against the artifact rule.
        check(f"{path.name} is ASCII", all(b < 128 for b in raw))
        try:
            docs[path.name] = toml.loads(raw.decode("utf-8"))
            parsed = True
            err = ""
        except Exception as exc:  # tomllib.TOMLDecodeError and tomli's
            parsed = False
            err = str(exc)
        # Defect: a template Codex cannot parse, so Codex fails to start.
        check(f"{path.name} is valid TOML", parsed, err)
    if len(docs) != 2:
        return
    for name, doc in docs.items():
        unknown = [k for k, _ in leaves(doc) if k not in KNOWN_KEYS]
        # Defect: a key nobody checked against the reference; Codex ignores
        # an unknown key with only a startup warning.
        check(f"{name}: every key is a documented one", not unknown, f"unknown: {unknown}")
        bad = [k for k, v in leaves(doc) if k in KNOWN_KEYS and not value_ok(KNOWN_KEYS[k], v)]
        # Defect: a value Codex rejects, which stops the config from loading.
        check(f"{name}: every value is one Codex accepts", not bad, f"bad: {bad}")
        # Defect: the template registers hooks too, so the guards would run
        # twice or a stale command would run beside hooks.json.
        check(f"{name}: no [hooks] table (the registration is hooks.json)", "hooks" not in doc)
        # Defect: an approval policy or sandbox that turns the sandbox off.
        check(f"{name}: does not turn the sandbox or approvals off",
              doc.get("sandbox_mode") != "danger-full-access" and doc.get("approval_policy") != "never")
    posix, win = docs[POSIX.name], dict(docs[WINDOWS.name])
    win.pop("windows", None)
    # Defect: the two templates drift apart on a shared key.
    check("the Windows template is the POSIX one plus [windows]", posix == win)
    check("the POSIX template has no [windows] table", "windows" not in posix)


def literal(node):
    return ast.literal_eval(node)


def pattern_matches(pattern, words):
    if len(words) < len(pattern):
        return False
    for elem, word in zip(pattern, words):
        if isinstance(elem, str):
            if word != elem:
                return False
        elif word not in elem:
            return False
    return True


def parse_rules(path):
    """Returns a list of dicts, one per prefix_rule() call; raises ValueError."""
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    rules = []
    for stmt in tree.body:
        if not (isinstance(stmt, ast.Expr) and isinstance(stmt.value, ast.Call)
                and isinstance(stmt.value.func, ast.Name) and stmt.value.func.id == "prefix_rule"):
            raise ValueError(f"line {stmt.lineno}: not a prefix_rule() call")
        call = stmt.value
        if call.args:
            raise ValueError(f"line {stmt.lineno}: positional arguments")
        args = {kw.arg: literal(kw.value) for kw in call.keywords}
        extra = set(args) - RULE_ARGS
        if extra:
            raise ValueError(f"line {stmt.lineno}: unknown arguments {sorted(extra)}")
        args["_line"] = stmt.lineno
        rules.append(args)
    return rules


def test_rules():
    print("")
    print("=== rules/default.rules ===")
    raw = RULES.read_bytes()
    check("default.rules is ASCII", all(b < 128 for b in raw))
    try:
        rules = parse_rules(RULES)
        err = ""
    except (SyntaxError, ValueError) as exc:
        rules, err = None, str(exc)
    # Defect: a rules file Codex cannot load; Codex then refuses the policy.
    check("default.rules is only prefix_rule() calls with literal arguments", rules is not None, err)
    if not rules:
        check("default.rules holds at least one rule", False)
        return
    for rule in rules:
        where = f"rule at line {rule['_line']}"
        pattern = rule.get("pattern")
        shape = (isinstance(pattern, list) and pattern and all(
            isinstance(e, str) or (isinstance(e, list) and e and all(isinstance(s, str) for s in e))
            for e in pattern))
        # Defect: an empty or malformed pattern, which Codex rejects.
        check(f"{where}: pattern is a non-empty list of words or word unions", bool(shape))
        # Defect: a rule that allows or only prompts. An allow rule runs the
        # command outside the sandbox without asking; this set only forbids.
        check(f"{where}: decision is forbidden", rule.get("decision") == "forbidden",
              f"decision: {rule.get('decision')}")
        check(f"{where}: has a justification", isinstance(rule.get("justification"), str) and rule["justification"])
        matches = rule.get("match", [])
        misses = rule.get("not_match", [])
        # Defect: a rule without examples, so nothing pins what it forbids.
        check(f"{where}: has match and not_match examples", bool(matches) and bool(misses))
        if not shape:
            continue
        wrong = [m for m in matches if not pattern_matches(pattern, shlex.split(m))]
        # Defect: an example that contradicts its rule (Codex refuses the file).
        check(f"{where}: every match example matches", not wrong, f"{wrong}")
        wrong = [m for m in misses if pattern_matches(pattern, shlex.split(m))]
        check(f"{where}: no not_match example matches", not wrong, f"{wrong}")


def main():
    test_templates()
    test_rules()
    print("")
    print(f"=== Results: {PASSED} passed, {FAILED} failed ===")
    return 0 if FAILED == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
