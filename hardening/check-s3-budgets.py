#!/usr/bin/env python3
"""Static S3 fail-closed budget audit for Pleb's front-end, checkers, and proof kernel.

Every bounded loop (`for <var> := 0; <var> < <cap>`) in the checked compiler
pipeline must either:
  1. drain its worklist and return E203/error if work remains (fail-closed), or
  2. be explicitly classified in ALLOWLIST with a proof/justification that its
     cap cannot be silently exhausted on valid parsed inputs (e.g., parser depth
     limit 48, graph-size bound, or fixed constant table length).

Exit code is non-zero if an unclassified bounded loop is added or if a
fail-closed loop loses its post-loop drain/E203 guard.
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
TARGET_FILES = (
    "compiler/lexer.pleb",
    "compiler/parser.pleb",
    "compiler/signatures.pleb",
    "compiler/defaults.pleb",
    "compiler/checker.pleb",
    "compiler/control.pleb",
    "compiler/ownership.pleb",
    "compiler/proofs.pleb",
    "compiler/vm.pleb",
)

LOOP_RE = re.compile(r"^\s*for\s+([A-Za-z_][A-Za-z0-9_]*)\s*:=\s*0;\s*(.+?);\s*\1\s*=\s*\1\s*\+\s*1\s*\{")
LARGE_CAP_RE = re.compile(r"\b(?:[1-9][0-9]{3,})\b")

# Maps (rel_path, enclosing_func_name) -> (kind, rationale)
# kind == "fail_closed": verify loop body or post-loop code checks drain / returns E203/error.
# kind == "bounded_input": justified by a structural bound smaller than the cap.
ALLOWLIST = {
    ("compiler/parser.pleb", "expression"): (
        "fail_closed",
        "Checks tasks.len() != 0 after loop exit and returns nesting_error (E302).",
    ),
    ("compiler/parser.pleb", "expression_list"): (
        "fail_closed",
        "Checks complete flag after loop exit and returns expected_error on exhaustion.",
    ),
    ("compiler/parser.pleb", "ordinary_loop_header"): (
        "bounded_input",
        "Each iteration consumes a clause/separator token; max 3 clauses << tokens.len().",
    ),
    ("compiler/parser.pleb", "function_body_state"): (
        "fail_closed",
        "Checks frames.len() == 0 after loop exit and returns error otherwise.",
    ),
    ("compiler/parser.pleb", "type_state"): (
        "fail_closed",
        "Checks tasks.len() != 0 after loop exit and returns nesting_error.",
    ),
    ("compiler/parser.pleb", "record_declaration"): (
        "fail_closed",
        "Checks complete flag after loop exit and returns expected_error otherwise.",
    ),
    ("compiler/parser.pleb", "proof_block"): (
        "fail_closed",
        "Checks frames.len() == 0 after loop exit and returns error otherwise.",
    ),
    ("compiler/parser.pleb", "law_binders"): (
        "bounded_input",
        "Each iteration consumes binder+colon+type+comma >= 3 tokens << tokens.len() + 1.",
    ),
    ("compiler/parser.pleb", "declarations"): (
        "fail_closed",
        "Checks !complete after loop exit and returns E302.",
    ),
    ("compiler/checker.pleb", "place_root"): (
        "bounded_input",
        "Unwraps place base chain; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "indexed_place"): (
        "bounded_input",
        "Unwraps indexed place chain; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "literal_is_zero"): (
        "bounded_input",
        "Unwraps grouping parens / unary neg; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "is_nonzero"): (
        "bounded_input",
        "Unwraps grouping parens / unary neg; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "assume_presence"): (
        "bounded_input",
        "Unwraps grouping parens / condition chain; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/control.pleb", "fallible"): (
        "bounded_input",
        "Unwraps nested tuple types; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/control.pleb", "check"): (
        "fail_closed",
        "Checks tasks.len() > 0 after loop exit and returns E203.",
    ),
    ("compiler/control.pleb", "cycle"): (
        "bounded_input",
        "DFS stack bound edges.len() * count + count * 2 + 4 strictly covers DAG/cycle traversal.",
    ),
    ("compiler/ownership.pleb", "place"): (
        "bounded_input",
        "Unwraps place chain; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/ownership.pleb", "known_root"): (
        "bounded_input",
        "Unwraps place base chain; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/ownership.pleb", "lower"): (
        "fail_closed",
        "Checks b.tasks.len() > 0 after loop exit and returns E203.",
    ),
    ("compiler/ownership.pleb", "analyze"): (
        "fail_closed",
        "Both liveness and forward worklists return budget_exceeded(a) (E203) when head < len().",
    ),
    ("compiler/proofs.pleb", "trim_member"): (
        "bounded_input",
        "Trims member path components; parser nesting <= 48 << 64.",
    ),
    ("compiler/proofs.pleb", "magnitude_mul"): (
        "bounded_input",
        "Carry propagation over base-10000 limbs; integers <= 2467 digits << 1M.",
    ),
    ("compiler/proofs.pleb", "magnitude_small"): (
        "bounded_input",
        "Single-limb carry propagation (bounded by 2 limbs << 64).",
    ),
    ("compiler/proofs.pleb", "magnitude_divrem"): (
        "bounded_input",
        "Binary search over quotient digit 0..9999 (<= 14 iterations << 64).",
    ),
    ("compiler/proofs.pleb", "too_wide"): (
        "bounded_input",
        "Computes 2^8192 via exactly 13 squarings.",
    ),
    ("compiler/proofs.pleb", "truth"): (
        "bounded_input",
        "Returns (false, false) = unknown if cap reached (sound over-approximation).",
    ),
    ("compiler/proofs.pleb", "term_bound"): (
        "fail_closed",
        "Decrements remaining from 8192 << 100000 and returns E203 at 0 or depth > 64.",
    ),
    ("compiler/proofs.pleb", "check"): (
        "bounded_input",
        "Initializes fixed 4096 hash buckets.",
    ),
    ("compiler/proofs.pleb", "check_with_types"): (
        "bounded_input",
        "Initializes fixed 4096 hash buckets.",
    ),
    ("compiler/defaults.pleb", "plan"): (
        "fail_closed",
        "Checks tasks.len() == 0 && results.len() == 1 && results[0] >= 0 after loop exit.",
    ),
    ("compiler/checker.pleb", "fallible"): (
        "bounded_input",
        "Unwraps nested tuple types; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "stripped"): (
        "bounded_input",
        "Strips grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "span_of"): (
        "bounded_input",
        "Walks grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "target_of"): (
        "bounded_input",
        "Follows reference/alias chain; parser nesting / alias budget bounds chain << 4096.",
    ),
    ("compiler/checker.pleb", "type_of"): (
        "bounded_input",
        "Unwraps type grouping; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "base_place"): (
        "bounded_input",
        "Unwraps grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "is_value_place"): (
        "bounded_input",
        "Unwraps grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "is_constant_expr"): (
        "bounded_input",
        "Unwraps grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/checker.pleb", "check_graph"): (
        "bounded_input",
        "Graph visit bound count * count + 1 exceeds maximum pushed edge entries.",
    ),
    ("compiler/control.pleb", "stripped"): (
        "bounded_input",
        "Strips grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/control.pleb", "span_of"): (
        "bounded_input",
        "Walks grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/control.pleb", "target_of"): (
        "bounded_input",
        "Walks grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/control.pleb", "check_cycles"): (
        "bounded_input",
        "DFS stack bound edges.len() * count + count * 2 + 4 strictly covers DAG/cycle traversal.",
    ),
    ("compiler/ownership.pleb", "stripped"): (
        "bounded_input",
        "Strips grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/ownership.pleb", "span_of"): (
        "bounded_input",
        "Walks grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/ownership.pleb", "place_root"): (
        "bounded_input",
        "Walks place base chain; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/ownership.pleb", "place_of"): (
        "bounded_input",
        "Walks place base chain; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/ownership.pleb", "analyze"): (
        "fail_closed",
        "Both liveness and forward worklists return E203 when stopped with head < len().",
    ),
    ("compiler/proofs.pleb", "stripped"): (
        "bounded_input",
        "Strips grouping parens; parser enforces nesting depth <= 48 << 4096.",
    ),
    ("compiler/proofs.pleb", "require_sort"): (
        "fail_closed",
        "Checks work.len() != 0 after 1M-step loop and rejects with E203.",
    ),
    ("compiler/proofs.pleb", "trimmed"): (
        "bounded_input",
        "Trims leading zero limbs; proof arithmetic rejects integers > 2467 digits << 1M limbs.",
    ),
    ("compiler/proofs.pleb", "magnitude_add"): (
        "bounded_input",
        "Carry propagation over base-10000 limbs; integers <= 2467 digits << 1M.",
    ),
    ("compiler/proofs.pleb", "magnitude_sub"): (
        "bounded_input",
        "Borrow propagation over base-10000 limbs; integers <= 2467 digits << 1M.",
    ),
    ("compiler/proofs.pleb", "intern"): (
        "bounded_input",
        "Hash-table bucket / chain traversal bounded by term count; allocates 4096 buckets.",
    ),
    ("compiler/proofs.pleb", "term_height"): (
        "fail_closed",
        "Checks cap exhaustion and returns E203 ('symbolic term exceeded the proof budget').",
    ),
    ("compiler/proofs.pleb", "term_size"): (
        "fail_closed",
        "Checks cap exhaustion and returns E203 ('symbolic term exceeded the proof budget').",
    ),
    ("compiler/proofs.pleb", "flow_loop"): (
        "fail_closed",
        "Every iteration ticks fuel (120000) << 10M cap; kernel_ticking_loops proves termination.",
    ),
    ("compiler/proofs.pleb", "sort_ints"): (
        "fail_closed",
        "Every iteration ticks fuel (120000) << 10M cap; kernel_ticking_loops proves termination.",
    ),
    ("compiler/proofs.pleb", "equal_terms"): (
        "fail_closed",
        "Every iteration ticks fuel (120000) << 10M cap; kernel_ticking_loops proves termination.",
    ),
    ("compiler/proofs.pleb", "preflight"): (
        "fail_closed",
        "Every iteration ticks fuel (120000) << 10M cap; kernel_ticking_loops proves termination.",
    ),
    ("compiler/proofs.pleb", "run"): (
        "fail_closed",
        "Checks k.tasks.len() != 0 after 1B-step loop and returns E203.",
    ),
    ("compiler/proofs.pleb", "check_laws"): (
        "bounded_input",
        "Initializes fixed 4096 hash buckets.",
    ),
    ("compiler/proofs.pleb", "auto_has_node"): (
        "bounded_input",
        "Scans proof AST bounded by 4096 nodes; returns false cleanly on exhaustion.",
    ),
    ("compiler/proofs.pleb", "auto_strip"): (
        "bounded_input",
        "Unwraps grouping parens; parser enforces nesting depth <= 48 << 64.",
    ),
    ("compiler/vm.pleb", "run_state_loop"): (
        "fail_closed",
        "Fuel-bounded VM dispatch loop; calls tick_fuel() and traps fail-closed with fuel exhausted if loop ends.",
    ),
    ("compiler/proofs.pleb", "auto_strip_mut"): (
        "bounded_input",
        "Unwraps grouping parens; parser enforces nesting depth <= 48 << 64.",
    ),
    ("compiler/proofs.pleb", "auto_clone_subst"): (
        "fail_closed",
        "Iterative post-order AST substitution capped at 512 steps; returns false when tasks.len() != 0.",
    ),
    ("compiler/proofs.pleb", "auto_expr_key"): (
        "bounded_input",
        "Iterative pre-order AST serialization capped at 512 steps (dedup key only).",
    ),
    ("compiler/proofs.pleb", "auto_expr_has_only_binders"): (
        "bounded_input",
        "Checks AST binders bounded by 256 nodes; returns stack.len() == 0 (fail-closed false).",
    ),
    ("compiler/proofs.pleb", "auto_add_guard"): (
        "bounded_input",
        "Splits boolean connectives bounded by 32 steps and caps collected guards at 16.",
    ),
    ("compiler/proofs.pleb", "auto_collect_guards"): (
        "bounded_input",
        "Collects candidate guards up to call depth 3, bounded by 256 steps and 16 guards.",
    ),
}


def find_loops(path: Path):
    lines = path.read_text(encoding="utf-8").splitlines()
    current_fn = "<top>"
    func_re = re.compile(r"^func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(")
    results = []
    for idx, line in enumerate(lines, start=1):
        m_fn = func_re.match(line)
        if m_fn:
            current_fn = m_fn.group(1)
        m_loop = LOOP_RE.match(line)
        if not m_loop:
            continue
        cond = m_loop.group(2)
        if "step" in m_loop.group(1) or LARGE_CAP_RE.search(cond) or "count * count" in cond:
            results.append((idx, current_fn, line.strip(), lines))
    return results


def has_fail_closed_guard(func_name: str, lines, start_line: int) -> bool:
    """Heuristic check that the enclosing function checks drain/E203/tick."""
    end_idx = len(lines)
    for idx in range(start_line, len(lines)):
        if idx > start_line and lines[idx].startswith("func "):
            end_idx = idx
            break
    body = "\n".join(lines[max(0, start_line - 1):end_idx])
    return (
        "E203" in body
        or "budget_exceeded(" in body
        or "tick(" in body
        or "tick_fuel(" in body
        or "nesting_error(" in body
        or "expected_error(" in body
        or "if complete {" in body
        or "if !complete {" in body
        or "if frames.len() == 0 {" in body
        or "if tasks.len() != 0 {" in body
        or "if tasks.len() > 0 {" in body
        or "if b.tasks.len() > 0 {" in body
        or "if tasks.len() == 0" in body
        or "if work.len() != 0" in body
    )


def main():
    failures = []
    checked = 0
    seen_funcs = set()
    for rel in TARGET_FILES:
        path = ROOT / rel
        if not path.is_file():
            failures.append(f"missing target file: {rel}")
            continue
        for lineno, fn, text, lines in find_loops(path):
            checked += 1
            key = (rel, fn)
            seen_funcs.add(key)
            entry = ALLOWLIST.get(key)
            if entry is None:
                # Auto-allow explicit E203/tick loops? No: require conscious review.
                failures.append(f"{rel}:{lineno} ({fn}): unclassified bounded loop: {text}")
                continue
            kind, _ = entry
            if kind == "fail_closed" and not has_fail_closed_guard(fn, lines, lineno):
                failures.append(
                    f"{rel}:{lineno} ({fn}): marked fail_closed but no E203/tick/drain guard found in function"
                )
    if failures:
        print("S3 budget audit FAILED:", file=sys.stderr)
        for item in failures:
            print(f"  - {item}", file=sys.stderr)
        return 1
    print(f"S3 budget audit OK: {checked} bounded loops verified across {len(TARGET_FILES)} files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
