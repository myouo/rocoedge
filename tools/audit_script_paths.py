"""Check that every authored Scripts/ path still resolves after a file move.

Godot's importer catches a broken scene path only when that scene loads. Many
scenes and test scripts are not part of every headless run, so a stale
`res://Scripts/...gd` reference can survive a directory move unnoticed. This
audit scans the authored scene/script/tool sources and the `.gd`/`.gd.uid`
pairing without loading the engine.
"""

import argparse
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PROJECT = ROOT / "heads/roco_edge"
SCRIPTS = PROJECT / "Scripts"
PATH_REFERENCE = re.compile(r"res://Scripts/[^\"'\s)]+?\.gd")
REGEX_METACHARACTERS = set("()|?*[]{}\\^$+")


def source_files():
    # Authored sources include new, nonignored files. Build output and archived
    # checkouts are not another source tree, and may contain dangling symlinks.
    inventory = subprocess.check_output(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z", "--",
         "heads/roco_edge", "scripts"], cwd=ROOT, timeout=30,
    ).decode("utf-8").split("\0")
    files = []
    for name in inventory:
        if not name:
            continue
        path = ROOT / name
        if not path.is_file() or path.resolve() == Path(__file__).resolve():
            continue
        if path.is_relative_to(PROJECT):
            if path.suffix in (".tscn", ".gd") or (
                path.is_relative_to(PROJECT / "Tools") and path.suffix == ".py"
            ):
                files.append(path)
        elif path.suffix == ".mjs" and not path.name.endswith(".node-test.mjs"):
            files.append(path)
    return sorted(set(files))


def references(path):
    text = path.read_text(encoding="utf-8", errors="ignore")
    for match in PATH_REFERENCE.finditer(text):
        reference = match.group(0)
        # `Tools/authored_animation.py` holds a combined regex, not a literal path.
        if any(character in REGEX_METACHARACTERS for character in reference):
            continue
        if "${" in reference:
            continue
        line = text.count("\n", 0, match.start()) + 1
        line_start = text.rfind("\n", 0, match.start()) + 1
        line_end = text.find("\n", match.start())
        line_text = text[line_start : line_end if line_end >= 0 else len(text)]
        # Existence probes are allowed to assert that a legacy path no longer exists.
        if re.search(r"\b(?:FileAccess\.file_exists|ResourceLoader\.exists)\s*\(", line_text):
            continue
        yield line, reference


def missing_uid_files():
    scripts = {
        path.relative_to(SCRIPTS).as_posix() for path in SCRIPTS.rglob("*.gd")
    }
    uids = {
        path.relative_to(SCRIPTS).as_posix()[:-4]
        for path in SCRIPTS.rglob("*.gd.uid")
    }
    return sorted(scripts - uids), sorted(uids - scripts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="Emit the inventory as JSON")
    options = parser.parse_args()

    files = source_files()
    missing = []
    seen_targets = set()
    reference_count = 0
    for path in files:
        for line, reference in references(path):
            reference_count += 1
            target = PROJECT / reference.removeprefix("res://")
            seen_targets.add(reference)
            if not target.exists():
                missing.append(
                    {
                        "file": str(path.relative_to(ROOT)).replace("\\", "/"),
                        "line": line,
                        "reference": reference,
                    }
                )

    scripts_without_uid, uid_without_script = missing_uid_files()
    summary = {
        "files": len(files),
        "references": reference_count,
        "unique_targets": len(seen_targets),
        "missing": missing,
        "scripts_without_uid": scripts_without_uid,
        "uid_without_script": uid_without_script,
    }
    if options.json:
        print(json.dumps(summary, ensure_ascii=False, indent=2))
    else:
        print(
            "[rocoedge-script-paths] "
            + json.dumps(
                {
                    "files": summary["files"],
                    "references": summary["references"],
                    "unique_targets": summary["unique_targets"],
                    "missing": len(missing),
                    "scripts_without_uid": len(scripts_without_uid),
                    "uid_without_script": len(uid_without_script),
                },
                ensure_ascii=False,
            )
        )
    for error in missing:
        print(f"{error['file']}:{error['line']}: missing {error['reference']}")
    for path in scripts_without_uid:
        print(f"{SCRIPTS / path}: missing the sibling .gd.uid")
    for path in uid_without_script:
        print(f"{SCRIPTS / path}.uid: no matching .gd")
    if missing or scripts_without_uid or uid_without_script:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
