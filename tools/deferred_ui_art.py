"""Keep archived PNG pixels out of PackedScene loading; nodes remain scene-owned."""
from pathlib import Path
import gzip
import hashlib
import re
import struct
import json
import os
import shutil
import tempfile
import io
from functools import cache

ROOT = Path(__file__).resolve().parents[1]
PROFILE = "godot-4.8-imported-rgba8-webp-v1"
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


@cache
def check_payload(digest, source):
    prepared = prepared_manifest()
    metadata = prepared.get("images", {}).get(digest)
    payload = ROOT / "Assets/DeferredUI" / f"{digest}.webp.gzip"
    if prepared.get("profile") != PROFILE or metadata is None or metadata["import_sha256"] != import_signature(source) or not payload.exists():
        raise SystemExit(f"Deferred UI preparation is stale: {source}; run deferred_ui_art.py with GODOT_BIN")
    if (metadata["width"], metadata["height"]) != source_size(source):
        # A stale engine import can leave the payload at the previous size while
        # import parameters are unchanged, so parameter freshness is not enough.
        raise SystemExit(
            f"Deferred UI payload {metadata['width']}x{metadata['height']} does not match "
            f"{source} {source_size(source)[0]}x{source_size(source)[1]}; reimport and regenerate with GODOT_BIN"
        )
    webp = gzip.decompress(payload.read_bytes())
    if hashlib.sha256(webp).hexdigest() != metadata["webp_sha256"]:
        raise SystemExit(f"Deferred UI pixels are stale: {source}")


def lossless_webp(png, metadata):
    # Godot's imported PNG is the authority, not the archived source PNG.
    # exact=True retains RGB under zero alpha; libwebp otherwise discards it.
    from PIL import Image
    with Image.open(io.BytesIO(png)) as source:
        image = source.convert("RGBA")
        if image.size != (metadata["width"], metadata["height"]) or hashlib.sha256(image.tobytes()).hexdigest() != metadata["pixels_sha256"]:
            raise ValueError("Imported UI pixels do not match their preparation provenance")
        output = io.BytesIO()
        image.save(output, format="WEBP", lossless=True, exact=True, method=4)
        webp = output.getvalue()
        with Image.open(io.BytesIO(webp)) as decoded:
            if decoded.size != image.size or decoded.convert("RGBA").tobytes() != image.tobytes():
                raise ValueError("Lossless WebP changed imported UI pixels")
    if len(webp) > 16 * 1024 * 1024:
        raise ValueError("Prepared UI WebP exceeds native bounds")
    return webp


def prepare_payloads(sources):
    from check_godot_scripts import run_check
    metadata = prepared_manifest()
    previous = metadata.get("images", {}) if metadata.get("profile") == PROFILE else {}
    images = {}
    pending = {}
    for digest, aliases in sources.items():
        signatures = {import_signature(source) for source in aliases}
        if len(signatures) != 1:
            raise SystemExit(f"Identical PNGs have conflicting import policies: {aliases}")
        signature = signatures.pop()
        entry = previous.get(digest)
        payload = ROOT / "Assets/DeferredUI" / f"{digest}.webp.gzip"
        size = source_size(aliases[0])
        if (entry is not None and entry["import_sha256"] == signature
                and (entry["width"], entry["height"]) == size and payload.exists()
                and hashlib.sha256(gzip.decompress(payload.read_bytes())).hexdigest() == entry["webp_sha256"]):
            images[digest] = entry
        else:
            # Codec-only migration may reuse a verified imported-pixel snapshot.
            # Stale imports still go through the pinned Godot importer below.
            old = metadata.get("images", {}).get(digest)
            old_path = ROOT / "Assets/DeferredUI" / f"{digest}.png.gzip"
            if (metadata.get("profile") == "godot-4.7.2-imported-rgba8-v1" and old is not None
                    and old["import_sha256"] == signature and (old["width"], old["height"]) == size
                    and old_path.exists()):
                with gzip.open(old_path, "rb") as stream:
                    png = stream.read(16 * 1024 * 1024 + 1)
                if len(png) <= 16 * 1024 * 1024 and hashlib.sha256(png).hexdigest() == old["png_sha256"]:
                    webp = lossless_webp(png, old)
                    images[digest] = {key: value for key, value in old.items() if key != "png_sha256"}
                    images[digest]["webp_sha256"] = hashlib.sha256(webp).hexdigest()
                    payload.write_bytes(gzip.compress(webp, mtime=0))
                    continue
            pending[digest] = aliases
    if pending:
        godot = os.environ.get("GODOT_BIN") or shutil.which("godot")
        if not godot:
            raise SystemExit("GODOT_BIN is required to prepare imported UI pixels")
        with tempfile.TemporaryDirectory(prefix="rocoedge-ui-art-") as temporary:
            directory = Path(temporary)
            config = directory / "sources.json"
            config.write_text(json.dumps(pending), encoding="utf-8")
            result = run_check([godot, "--headless", "--path", str(ROOT), "--script",
                                "res://Tools/prepare_deferred_ui_art.gd", "--", str(config), str(directory)],
                               os.environ.copy(), timeout=180)
            log = result.stdout + result.stderr
            if result.returncode or "DEFERRED_UI_PIXELS_OK" not in log or "ERROR:" in log:
                raise SystemExit(log)
            rows = json.loads((directory / "pixels.json").read_text())
            for digest, aliases in pending.items():
                row = rows[digest]
                if (row["width"], row["height"]) != source_size(aliases[0]):
                    raise SystemExit(
                        f"Imported pixels for {aliases[0]} are {row['width']}x{row['height']}, "
                        f"but its PNG is {source_size(aliases[0])[0]}x{source_size(aliases[0])[1]}; "
                        "reimport the source before preparing deferred UI images"
                    )
                png = (directory / f"{digest}.png").read_bytes()
                webp = lossless_webp(png, rows[digest])
                images[digest] = {**rows[digest], "webp_sha256": hashlib.sha256(webp).hexdigest(),
                                  "import_sha256": import_signature(aliases[0])}
                (ROOT / "Assets/DeferredUI" / f"{digest}.webp.gzip").write_bytes(gzip.compress(webp, mtime=0))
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
source = "res://Assets/DeferredUI/{digest}.webp.gzip"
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
    expected_files = {name for digest in used for name in (f"{digest}.tres", f"{digest}.webp.gzip", f"{digest}.tres.uid")}
    for path in (ROOT / "Assets/DeferredUI").iterdir():
        if path.name in ("sources.json", "prepared.json", "retired-imports.json"):
            continue
        if path.name not in expected_files:
            if checking:
                raise SystemExit(f"Unused deferred image projection: {path}")
            path.unlink()
    print(f"DEFERRED_UI_ART_OK changed_scenes={count}")
