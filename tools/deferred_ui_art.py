"""Keep archived PNG pixels out of PackedScene loading; nodes remain scene-owned."""
from pathlib import Path
import hashlib
import re
import struct
import json
import os
import shutil
import tempfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from functools import cache

ROOT = Path(__file__).resolve().parents[1]
PROFILE = "godot-4.8-imported-gpu-compressed-v4"
RUIT_MAGIC = b"RUIT"
RUIT_VERSION = 2
RUIT_HEADER_LEN = 24
RUIT_FORMAT_BPTC = 1
RUIT_FORMAT_ASTC = 2
RUIT_FLAG_HAS_ALPHA_MASK = 1
RESOURCE = re.compile(r'^\[ext_resource type="Texture2D"[^\n]*path="(res://Assets/(?:Official|UI/GamePanels)/[^"\n]+\.png)"[^\n]*id="([^"\n]+)"\]$', re.M)
REF = re.compile(r'(ExtResource|SubResource)\("([^"\n]+)"\)')


def import_signature(source):
    settings = (ROOT / (source.removeprefix("res://") + ".import")).read_text(encoding="utf-8")
    if "[params]" not in settings:
        raise SystemExit(f"Missing image import parameters: {source}")
    return hashlib.sha256(settings.split("[params]", 1)[1].strip().encode()).hexdigest()


@cache
def source_size(source):
    # The scene projection and the prepared payload must both use this size:
    # the runtime rejects a decoded image that disagrees with source_size.
    raw = (ROOT / source.removeprefix("res://")).read_bytes()
    if raw[:8] != b"\x89PNG\r\n\x1a\n" or len(raw) < 24:
        raise SystemExit(f"Not a PNG: {source}")
    width, height = struct.unpack(">II", raw[16:24])
    if not width or not height:
        raise SystemExit(f"Invalid PNG size: {source}")
    return width, height


@cache
def prepared_manifest():
    path = ROOT / "Assets/DeferredUI/prepared.json"
    return json.loads(path.read_text()) if path.exists() else {"profile": PROFILE, "images": {}}


def pad4(value):
    return (value + 3) & ~3


def encode_ruit(format_id, width, height, raw_blocks, alpha_mask):
    expected_len = pad4(width) * pad4(height)
    expected_mask_len = (width * height + 7) // 8
    if len(raw_blocks) != expected_len:
        raise ValueError(f"GPU block buffer size {len(raw_blocks)} != expected {expected_len}")
    if len(alpha_mask) != expected_mask_len:
        raise ValueError(f"Alpha mask size {len(alpha_mask)} != expected {expected_mask_len}")
    comp_blocks = zlib.compress(raw_blocks, level=9)
    comp_mask = zlib.compress(alpha_mask, level=9)
    header = struct.pack(
        "<4sBBHIIII",
        RUIT_MAGIC,
        RUIT_VERSION,
        format_id,
        RUIT_FLAG_HAS_ALPHA_MASK,
        width,
        height,
        expected_len,
        len(comp_blocks),
    )
    payload = header + comp_blocks + comp_mask
    if len(payload) > 16 * 1024 * 1024:
        raise ValueError("Prepared RUIT payload exceeds native 16 MiB bound")
    return payload


def decode_ruit(payload, expected_format, expected_size):
    if len(payload) <= RUIT_HEADER_LEN or len(payload) > 16 * 1024 * 1024:
        raise ValueError("Invalid RUIT payload size")
    magic, version, format_id, flags, width, height, expected_len, comp_blocks_len = struct.unpack(
        "<4sBBHIIII", payload[:RUIT_HEADER_LEN]
    )
    if magic != RUIT_MAGIC or version != RUIT_VERSION or format_id != expected_format or flags != RUIT_FLAG_HAS_ALPHA_MASK:
        raise ValueError("Invalid RUIT header")
    if (width, height) != expected_size or expected_len != pad4(width) * pad4(height):
        raise ValueError("RUIT dimensions/length mismatch")
    blocks_end = RUIT_HEADER_LEN + comp_blocks_len
    if blocks_end >= len(payload):
        raise ValueError("RUIT compressed block length out of bounds")
    raw = zlib.decompress(payload[RUIT_HEADER_LEN:blocks_end])
    if len(raw) != expected_len:
        raise ValueError("RUIT decompressed block length mismatch")
    mask = zlib.decompress(payload[blocks_end:])
    if len(mask) != (width * height + 7) // 8:
        raise ValueError("RUIT decompressed alpha mask length mismatch")
    return raw, mask


@cache
def check_payload(digest, source):
    prepared = prepared_manifest()
    metadata = prepared.get("images", {}).get(digest)
    bc7_path = ROOT / "Assets/DeferredUI" / f"{digest}.uibc7"
    astc_path = ROOT / "Assets/DeferredUI" / f"{digest}.uiastc"
    if (prepared.get("profile") != PROFILE or metadata is None
            or metadata["import_sha256"] != import_signature(source)
            or not bc7_path.exists() or not astc_path.exists()):
        raise SystemExit(f"Deferred UI preparation is stale: {source}; run deferred_ui_art.py with GODOT_BIN")
    size = source_size(source)
    if (metadata["width"], metadata["height"]) != size:
        raise SystemExit(
            f"Deferred UI payload {metadata['width']}x{metadata['height']} does not match "
            f"{source} {size[0]}x{size[1]}; reimport and regenerate with GODOT_BIN"
        )
    bc7_raw, bc7_mask = decode_ruit(bc7_path.read_bytes(), RUIT_FORMAT_BPTC, size)
    astc_raw, astc_mask = decode_ruit(astc_path.read_bytes(), RUIT_FORMAT_ASTC, size)
    if (hashlib.sha256(bc7_raw).hexdigest() != metadata["bc7_sha256"]
            or hashlib.sha256(astc_raw).hexdigest() != metadata["astc_sha256"]
            or hashlib.sha256(bc7_mask).hexdigest() != metadata["alpha_sha256"]
            or hashlib.sha256(astc_mask).hexdigest() != metadata["alpha_sha256"]):
        raise SystemExit(f"Deferred UI GPU blocks or alpha mask are stale: {source}")


def _run_godot_shard(godot, shard_items, directory):
    from check_godot_scripts import run_check
    config = directory / "sources.json"
    config.write_text(json.dumps(dict(shard_items)), encoding="utf-8")
    result = run_check([godot, "--headless", "--path", str(ROOT), "--script",
                        "res://Tools/prepare_deferred_ui_art.gd", "--", str(config), str(directory)],
                       os.environ.copy(), timeout=600)
    log = result.stdout + result.stderr
    if result.returncode or "DEFERRED_UI_PIXELS_OK" not in log or "ERROR:" in log:
        raise SystemExit(log)
    rows = json.loads((directory / "pixels.json").read_text())
    out = {}
    for digest, aliases in shard_items:
        row = rows[digest]
        size = source_size(aliases[0])
        if (row["width"], row["height"]) != size:
            raise SystemExit(
                f"Imported pixels for {aliases[0]} are {row['width']}x{row['height']}, "
                f"but its PNG is {size[0]}x{size[1]}; "
                "reimport the source before preparing deferred UI images"
            )
        bc7_raw = (directory / f"{digest}.bc7.raw").read_bytes()
        astc_raw = (directory / f"{digest}.astc.raw").read_bytes()
        alpha_raw = (directory / f"{digest}.alpha.raw").read_bytes()
        (ROOT / "Assets/DeferredUI" / f"{digest}.uibc7").write_bytes(
            encode_ruit(RUIT_FORMAT_BPTC, size[0], size[1], bc7_raw, alpha_raw)
        )
        (ROOT / "Assets/DeferredUI" / f"{digest}.uiastc").write_bytes(
            encode_ruit(RUIT_FORMAT_ASTC, size[0], size[1], astc_raw, alpha_raw)
        )
        out[digest] = {
            **row,
            "bc7_sha256": hashlib.sha256(bc7_raw).hexdigest(),
            "astc_sha256": hashlib.sha256(astc_raw).hexdigest(),
            "alpha_sha256": hashlib.sha256(alpha_raw).hexdigest(),
            "import_sha256": import_signature(aliases[0]),
        }
    return out


def prepare_payloads(sources):
    metadata = prepared_manifest()
    previous = metadata.get("images", {}) if metadata.get("profile") == PROFILE else {}
    images = {}
    pending = []
    for digest, aliases in sources.items():
        signatures = {import_signature(source) for source in aliases}
        if len(signatures) != 1:
            raise SystemExit(f"Identical PNGs have conflicting import policies: {aliases}")
        signature = signatures.pop()
        entry = previous.get(digest)
        bc7_path = ROOT / "Assets/DeferredUI" / f"{digest}.uibc7"
        astc_path = ROOT / "Assets/DeferredUI" / f"{digest}.uiastc"
        size = source_size(aliases[0])
        if (entry is not None and entry["import_sha256"] == signature
                and (entry["width"], entry["height"]) == size
                and bc7_path.exists() and astc_path.exists()):
            try:
                bc7_raw, bc7_mask = decode_ruit(bc7_path.read_bytes(), RUIT_FORMAT_BPTC, size)
                astc_raw, astc_mask = decode_ruit(astc_path.read_bytes(), RUIT_FORMAT_ASTC, size)
                if (hashlib.sha256(bc7_raw).hexdigest() == entry["bc7_sha256"]
                        and hashlib.sha256(astc_raw).hexdigest() == entry["astc_sha256"]
                        and hashlib.sha256(bc7_mask).hexdigest() == entry["alpha_sha256"]
                        and hashlib.sha256(astc_mask).hexdigest() == entry["alpha_sha256"]):
                    images[digest] = entry
                    continue
            except ValueError:
                pass
        pending.append((digest, aliases))
    if pending:
        godot = os.environ.get("GODOT_BIN") or shutil.which("godot")
        if not godot:
            raise SystemExit("GODOT_BIN is required to prepare GPU-compressed UI textures")
        workers = min(max(1, (os.cpu_count() or 4)), len(pending), 8)
        shards = [pending[i::workers] for i in range(workers)]
        with tempfile.TemporaryDirectory(prefix="rocoedge-ui-art-") as temporary:
            root_tmp = Path(temporary)
            with ThreadPoolExecutor(max_workers=workers) as pool:
                futures = []
                for idx, shard in enumerate(shards):
                    sdir = root_tmp / f"shard-{idx}"
                    sdir.mkdir()
                    futures.append(pool.submit(_run_godot_shard, godot, shard, sdir))
                for fut in futures:
                    images.update(fut.result())
    path = ROOT / "Assets/DeferredUI/prepared.json"
    path.write_text(json.dumps({"profile": PROFILE, "images": images}, sort_keys=True, indent=2) + "\n", encoding="utf-8", newline="\n")
    prepared_manifest.cache_clear()
    check_payload.cache_clear()


@cache
def protected_sources():
    # Shader samplers need an image RID, whereas CanvasTexture is a canvas material.
    # Themes also keep their ordinary imported textures until their own binding port exists.
    protected = set()
    for path in sorted((ROOT / "Themes").rglob("*.tres")):
        # `OfficialSeries.tres` is excluded from every export preset and unused in production.
        if path.name == "OfficialSeries.tres":
            continue
        protected.update(source for source, _ in RESOURCE.findall(path.read_text(encoding="utf-8")))
    manifest = ROOT / "Assets/DeferredUI/sources.json"
    aliases = json.loads(manifest.read_text()) if manifest.exists() else {}
    for path in sorted((ROOT / "Scenes").rglob("*.tscn")):
        text = path.read_text(encoding="utf-8")
        sources = {identifier: source for source, identifier in re.findall(
            r'^\[ext_resource type="Texture2D"[^\n]*path="([^"\n]+)"[^\n]*id="([^"\n]+)"\]$', text, re.M)}
        sections = re.split(r'(?=^\[)', text, flags=re.M)
        subs = {}
        for section in sections:
            match = re.match(r'\[sub_resource [^\n]*id="([^"]+)"\]', section)
            if match:
                subs[match[1]] = section
        def protect(refs, visited):
            for kind, identifier in refs:
                if kind == "ExtResource" and identifier in sources:
                    source = sources[identifier]
                    if source.startswith("res://Assets/DeferredUI/"):
                        protected.update(aliases.get(Path(source).stem, []))
                    else:
                        protected.add(source)
                elif kind == "SubResource" and identifier not in visited:
                    visited.add(identifier)
                    protect(REF.findall(subs.get(identifier, "")), visited)
        for section in sections:
            if section.startswith('[sub_resource type="ShaderMaterial"'):
                protect(REF.findall(section), set())
            elif section.startswith("[node ") and re.search(r'^(mask_hole|normalize|region) = ', section, re.M):
                # Authored pixel composition happens in the existing image
                # adapter's _ready, before the root binds deferred consumers.
                protect(REF.findall(section), set())
    return protected


def proxy(source, check=False):
    raw = (ROOT / source.removeprefix("res://")).read_bytes()
    if raw[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Not a PNG: {source}")
    width, height = struct.unpack(">II", raw[16:24])
    if (not width or not height or width > 8192 or height > 8192
            or width * height > 16 * 1024 * 1024 or len(raw) > 16 * 1024 * 1024):
        raise ValueError(f"UI image exceeds native preparation bounds: {source} ({width}x{height})")
    digest = hashlib.sha256(raw).hexdigest()
    target = ROOT / "Assets/DeferredUI" / digest
    resource = target.with_suffix(".tres")
    content = f'''[gd_resource type="CanvasTexture" load_steps=4 format=3]

[ext_resource type="Script" path="res://Scripts/deferred_ui_texture.gd" id="script"]
[ext_resource type="Texture2D" path="res://Assets/UI/DeferredTransparent.tres" id="transparent"]

[sub_resource type="AtlasTexture" id="size"]
atlas = ExtResource("transparent")
region = Rect2(0, 0, {width}, {height})

[resource]
resource_local_to_scene = true
script = ExtResource("script")
diffuse_texture = SubResource("size")
source = "res://Assets/DeferredUI/{digest}"
source_size = Vector2i({width}, {height})
'''
    if check:
        if not resource.exists() or resource.read_text(encoding="utf-8") != content:
            raise SystemExit(f"Deferred UI resource is stale: {resource}")
        check_payload(digest, source)
    else:
        target.parent.mkdir(exist_ok=True)
        if not resource.exists() or resource.read_text(encoding="utf-8") != content:
            resource.write_text(content, encoding="utf-8", newline="\n")
    return "res://" + resource.relative_to(ROOT).as_posix()


def project(text, check=False, protected=None):
    protected = protected_sources() if protected is None else protected
    manifest = ROOT / "Assets/DeferredUI/sources.json"
    aliases = json.loads(manifest.read_text()) if manifest.exists() else {}
    def restore(match):
        source, identifier = match.groups()
        original = aliases.get(Path(source).stem, [])
        if any(path in protected for path in original):
            return f'[ext_resource type="Texture2D" path="{original[0]}" id="{identifier}"]'
        return match.group(0)
    text = re.sub(r'^\[ext_resource type="Texture2D" path="(res://Assets/DeferredUI/[^"\n]+\.tres)" id="([^"\n]+)"\]$', restore, text, flags=re.M)
    deferred = {identifier: source for source, identifier in re.findall(
        r'^\[ext_resource type="Texture2D" path="(res://Assets/DeferredUI/[^"\n]+\.tres)" id="([^"\n]+)"\]$', text, re.M)}
    def replace(match):
        source, identifier = match.groups()
        if source in protected:
            return match.group(0)
        deferred[identifier] = proxy(source, check)
        return f'[ext_resource type="Texture2D" path="{deferred[identifier]}" id="{identifier}"]'
    text = RESOURCE.sub(replace, text)
    # Existing projections are idempotent; their metadata remains the source of bindings.
    text = re.sub(r'^metadata/deferred_ui_(?:textures|properties) = [^\n]+\n', '', text, flags=re.M)
    if not deferred:
        return text
    sections = re.split(r'(?=^\[)', text, flags=re.M)
    dependencies = {}
    for section in sections:
        match = re.match(r'\[sub_resource [^\n]*id="([^"]+)"\]', section)
        if match:
            dependencies[match[1]] = REF.findall(section)
    def resolve(refs, visited=None):
        visited = set() if visited is None else visited
        found = set()
        for kind, identifier in refs:
            if kind == "ExtResource" and identifier in deferred:
                found.add(identifier)
            elif kind == "SubResource" and identifier not in visited:
                visited.add(identifier)
                found.update(resolve(dependencies.get(identifier, []), visited))
        return found
    for index, section in enumerate(sections):
        if section.startswith("[sub_resource ") and resolve(REF.findall(section)):
            # Every containing resource must be scene-local as well. Otherwise
            # an AtlasTexture/Animation can keep a shared mutable child despite
            # the child's local-to-scene flag.
            if "resource_local_to_scene = true" not in section:
                lines = section.splitlines(keepends=True)
                lines.insert(1, "resource_local_to_scene = true\n")
                sections[index] = "".join(lines)
        if not section.startswith("[node "):
            continue
        properties = []
        for line in section.splitlines()[1:]:
            if " = " not in line:
                continue
            name, value = line.split(" = ", 1)
            if resolve(REF.findall(value)):
                properties.append(name)
        if properties:
            values = ", ".join(json.dumps(name) for name in properties)
            sections[index] = section.rstrip() + f'\nmetadata/deferred_ui_properties = PackedStringArray({values})\n\n'
    return "".join(sections).rstrip() + "\n"


if __name__ == "__main__":
    import json
    import sys
    checking = sys.argv[1:] == ["--check"]
    if sys.argv[1:] not in ([], ["--check"]):
        raise SystemExit("Expected --check or no arguments")
    protected = protected_sources()
    count = 0
    for path in sorted((ROOT / "Scenes").rglob("*.tscn")):
        before = path.read_text(encoding="utf-8")
        after = project(before, checking, protected)
        if before != after:
            if checking:
                raise SystemExit(f"Eager UI texture in scene: {path}")
            path.write_text(after, encoding="utf-8", newline="\n")
            count += 1
    used = set()
    for folder in [ROOT / "Scenes", ROOT / "Tests/Godot"]:
        for path in folder.rglob("*.tscn"):
            used.update(re.findall(r'res://Assets/DeferredUI/([a-f0-9]{64})\.tres', path.read_text(encoding="utf-8")))
    sources = {}
    artwork = [path for folder in (ROOT / "Assets/Official", ROOT / "Assets/UI/GamePanels") for path in folder.rglob("*.png")]
    for path in sorted(artwork):
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if digest in used:
            sources.setdefault(digest, []).append("res://" + path.relative_to(ROOT).as_posix())
    if set(sources) != used:
        raise SystemExit(f"Deferred images lost their archived source: {used - set(sources)}")
    for digest, aliases in sources.items():
        proxy(aliases[0], checking)
    manifest = ROOT / "Assets/DeferredUI/sources.json"
    expected = json.dumps(sources, ensure_ascii=False, indent=2, sort_keys=True) + "\n"
    if checking:
        if not manifest.exists() or manifest.read_text(encoding="utf-8") != expected:
            raise SystemExit("Deferred UI source manifest is stale")
    else:
        manifest.write_text(expected, encoding="utf-8", newline="\n")
        prepare_payloads(sources)
    for digest, aliases in sources.items():
        for source in aliases:
            check_payload(digest, source)
    expected_files = {name for digest in used for name in (f"{digest}.tres", f"{digest}.uibc7", f"{digest}.uiastc", f"{digest}.tres.uid")}
    for path in (ROOT / "Assets/DeferredUI").iterdir():
        if path.name in ("sources.json", "prepared.json", "retired-imports.json"):
            continue
        if path.name not in expected_files:
            if checking:
                raise SystemExit(f"Unused deferred image projection: {path}")
            path.unlink()
    print(f"DEFERRED_UI_ART_OK changed_scenes={count}")
