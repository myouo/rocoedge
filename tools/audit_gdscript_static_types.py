"""Source-only static-typing audit for the RocoEdge GDScript frontend.

Godot's `untyped_declaration` warning is the primary gate, but it deliberately
treats `Array`, `Dictionary` and `Variant` as typed. This audit closes that gap:

* a bare `Array` or `Dictionary` in a declaration, parameter, return type or loop
  iterator fails the run, because the container's element type is what the
  surrounding code actually relies on;
* the same applies one level down: a typed container whose own argument is still a
  bare `Array` or `Dictionary` (`Array[Dictionary]`, `Dictionary[int, Array]`)
  fails too, because the nested values would stay unchecked;
* an explicit `Variant` is reported (never failed) so every dynamic boundary
  stays a deliberate, reviewable choice.

The one escape hatch is a `# dynamic:` marker on the site or one of the two
lines above it. Use it only where the value genuinely comes from a dynamic
surface -- JSON, archive reflection or the duck-typed host seam -- and say why
in the marker line.

The parser is syntactic: it strips comments and string literals while keeping
line numbers, so it never mistakes text for code. It does not resolve types;
Godot's import remains the authoritative compiler check.
"""

import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SCRIPTS = ROOT / "heads/roco_edge/Scripts"
TESTS = ROOT / "heads/roco_edge/Tests"
SHOWCASES = ROOT / "heads/roco_edge/Tools/Showcases"
EXPERIMENTS = ROOT / "heads/roco_edge/Experiments"

BARE = r"(?:Array|Dictionary)"
BARE_ONLY = rf"{BARE}\b(?!\s*\[)"
BARE_GENERIC = re.compile(rf"\b{BARE}\s*\[")
BARE_DECLARATION = re.compile(rf"\b(?:var|const)\s+\w+\s*:\s*{BARE_ONLY}")
BARE_ITERATOR = re.compile(rf"\bfor\s+\w+\s*:\s*{BARE_ONLY}")
BARE_RETURN = re.compile(rf"->\s*{BARE_ONLY}")
VARIANT = re.compile(r":\s*Variant\b")
DYNAMIC_MARKER = re.compile(r"#\s*dynamic:")


def without_comments(source: str) -> str:
    """Blank out comments and strings, preserving newlines and offsets."""
    result = []
    index = 0
    quote = None
    escaped = False
    while index < len(source):
        char = source[index]
        if quote:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == quote:
                quote = None
            result.append("\n" if char == "\n" else " ")
        else:
            if char in "\"'":
                quote = char
                result.append(" ")
            elif char == "#":
                while index < len(source) and source[index] != "\n":
                    result.append(" ")
                    index += 1
                continue
            else:
                result.append(char)
        index += 1
    return "".join(result)


def function_headers(cleaned: str):
    """Yield (line_number, parameter_text, return_text) for every func header."""
    for match in re.finditer(r"\bfunc\b", cleaned):
        opening = cleaned.find("(", match.end())
        if opening < 0:
            continue
        depth = 0
        closing = -1
        for index in range(opening, len(cleaned)):
            if cleaned[index] == "(":
                depth += 1
            elif cleaned[index] == ")":
                depth -= 1
                if depth == 0:
                    closing = index
                    break
        if closing < 0:
            continue
        tail_end = cleaned.find(":", closing)
        if tail_end < 0:
            continue
        line = cleaned.count("\n", 0, match.start()) + 1
        yield line, cleaned[opening + 1 : closing], cleaned[closing + 1 : tail_end]


def arguments(text: str):
    """Split a generic argument list on top-level commas."""
    depth = 0
    current = []
    for char in text:
        if char in "([":
            depth += 1
        elif char in ")]":
            depth -= 1
        if char == "," and depth == 0:
            yield "".join(current)
            current = []
        else:
            current.append(char)
    yield "".join(current)


def nested_bare(text: str) -> bool:
    """True when a container's generic argument is itself a bare Array/Dictionary."""
    for match in BARE_GENERIC.finditer(text):
        opening = match.end() - 1
        depth = 0
        closing = -1
        for index in range(opening, len(text)):
            if text[index] == "[":
                depth += 1
            elif text[index] == "]":
                depth -= 1
                if depth == 0:
                    closing = index
                    break
        if closing < 0:
            continue
        for argument in arguments(text[opening + 1 : closing]):
            if re.fullmatch(BARE, argument.strip()):
                return True
    return False


def bare_parameter(parameters: str) -> bool:
    depth = 0
    current = []
    parts = []
    for char in parameters:
        if char in "([":
            depth += 1
        elif char in ")]":
            depth -= 1
        if char == "," and depth == 0:
            parts.append("".join(current))
            current = []
        else:
            current.append(char)
    parts.append("".join(current))
    for part in parts:
        if not part.strip():
            continue
        annotation = part.split("=", 1)[0]
        if ":" not in annotation:
            continue
        declared = annotation.split(":", 1)[1].strip()
        if re.fullmatch(BARE, declared):
            return True
    return False


def scan(path: Path):
    source = path.read_text(encoding="utf-8", errors="replace")
    cleaned = without_comments(source)
    lines = source.splitlines()
    findings = []
    variants = []

    def dynamic(line_number: int) -> bool:
        for candidate in range(max(1, line_number - 2), line_number + 1):
            if DYNAMIC_MARKER.search(lines[candidate - 1] if candidate <= len(lines) else ""):
                return True
        return False

    # A header may wrap onto continuation lines; the marker and the nested test live
    # on the `func` line, so those lines are audited here rather than one by one.
    header_continuation = set()
    nested_lines = set()
    for line_number, parameters, tail in function_headers(cleaned):
        header = parameters + tail
        header_continuation.update(
            range(line_number + 1, line_number + header.count("\n") + 1)
        )
        if nested_bare(header) and not dynamic(line_number):
            findings.append((line_number, "nested bare container"))
            nested_lines.add(line_number)
        if BARE_RETURN.search(tail) and not dynamic(line_number):
            findings.append((line_number, "bare container return type"))
        if bare_parameter(parameters) and not dynamic(line_number):
            findings.append((line_number, "bare container parameter"))

    for line_number, text in enumerate(cleaned.splitlines(), 1):
        if line_number not in header_continuation:
            if BARE_DECLARATION.search(text) or BARE_ITERATOR.search(text):
                if not dynamic(line_number):
                    findings.append((line_number, "bare container declaration"))
            if (
                line_number not in nested_lines
                and nested_bare(text)
                and not dynamic(line_number)
            ):
                findings.append((line_number, "nested bare container"))
        if VARIANT.search(text) and not dynamic(line_number):
            variants.append(line_number)

    return findings, variants


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--scope",
        choices=("scripts", "tests", "all"),
        default="scripts",
        help="which GDScript tree to audit (default: the shipped frontend)",
    )
    parser.add_argument(
        "--variants",
        action="store_true",
        help="also list explicit Variant sites as information",
    )
    arguments = parser.parse_args()

    roots = []
    if arguments.scope in ("scripts", "all"):
        roots.append(SCRIPTS)
    if arguments.scope in ("tests", "all"):
        roots.extend([TESTS, SHOWCASES, EXPERIMENTS])

    failures = 0
    variant_count = 0
    for root in roots:
        for path in sorted(root.rglob("*.gd")):
            findings, variants = scan(path)
            variant_count += len(variants)
            for line_number, kind in findings:
                print(f"{path.relative_to(ROOT).as_posix()}:{line_number}: {kind}")
                failures += 1
            if arguments.variants:
                for line_number in variants:
                    print(f"{path.relative_to(ROOT).as_posix()}:{line_number}: explicit Variant")

    if arguments.variants:
        print(f"{variant_count} explicit Variant site(s)")
    if failures:
        print(f"{failures} bare-container site(s) need a type or a '# dynamic:' reason")
        return 1
    print("gdscript static typing: ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
