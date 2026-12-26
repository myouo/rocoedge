#!/usr/bin/env python3
"""Convert a local/public SWF to a verified GAF 5.9 bundle.

Requires Java + FFDec 26.3.0 and resvg 0.48.1. The Rust compiler owns animation
semantics and encoding. This native adapter owns subprocesses and publication.
"""
from __future__ import annotations

import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
MAX_INPUT = 32 * 1024 * 1024
MAX_EXPORT = 256 * 1024 * 1024
TOOLS = json.loads((ROOT / "scripts/swf-bake-tools.json").read_text(encoding="utf-8"))
FFDEC_SHA = TOOLS["ffdec"]["launcherSha256"]
FFDEC_LIBRARY_SHA = TOOLS["ffdec"]["librarySha256"]


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def bounded_read(path: Path, limit: int = MAX_INPUT) -> bytes:
    with path.open("rb") as stream:
        value = stream.read(limit + 1)
    if len(value) > limit:
        raise ValueError(f"{path}: exceeds {limit} bytes")
    return value


class Runner:
    """One active child group, signal-driven stop and bounded TERM/KILL joins."""
    def __init__(self, directory: Path, timeout: float):
        self.directory = directory
        self.timeout = timeout
        self.serial = 0
        self.active: subprocess.Popen | None = None

    def stop(self):
        child = self.active
        if child is None:
            return
        # Retire descendants even when their leader already exited.
        if os.name == "posix":
            with contextlib.suppress(ProcessLookupError):
                os.killpg(child.pid, signal.SIGTERM)
        elif child.poll() is None:
            child.terminate()
        try:
            child.wait(timeout=3)
        except subprocess.TimeoutExpired:
            if os.name == "posix":
                with contextlib.suppress(ProcessLookupError):
                    os.killpg(child.pid, signal.SIGKILL)
            else:
                subprocess.run(["taskkill", "/PID", str(child.pid), "/T", "/F"],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                               timeout=5, check=False)
                child.kill()
            child.wait(timeout=5)
        if os.name == "posix":
            with contextlib.suppress(ProcessLookupError):
                os.killpg(child.pid, signal.SIGKILL)
        self.active = None

    def run(self, command: list[str], *, cwd: Path | None = None,
            capture: bool = False) -> bytes:
        self.serial += 1
        log = self.directory / f"process-{self.serial}.log"
        error_log = self.directory / f"process-{self.serial}.stderr.log"
        with log.open("wb") as output, error_log.open("wb") as diagnostic:
            kwargs = ({"start_new_session": True} if os.name == "posix" else
                      {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP})
            child = subprocess.Popen(command, cwd=cwd, stdin=subprocess.DEVNULL,
                                     stdout=output, stderr=diagnostic, **kwargs)
            self.active = child
            try:
                status = child.wait(timeout=self.timeout)
            finally:
                self.stop()
        body = bounded_read(log, 8 * 1024 * 1024)
        diagnostic = bounded_read(error_log, 8 * 1024 * 1024)
        if status:
            raise ValueError(f"{command[0]} exited {status}; log: {log}\n"
                             + (body[-3000:] + diagnostic[-6000:]).decode("utf-8", errors="replace"))
        if capture:
            return body
        return b""


def inventory(directory: Path, limit: int = MAX_INPUT, max_total: int = MAX_EXPORT,
              max_files: int = 20_000) -> dict[str, str]:
    result = {}
    total = 0
    for path in sorted(directory.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"export contains a symlink: {path}")
        if path.is_file():
            body = bounded_read(path, limit)
            total += len(body)
            if total > max_total or len(result) >= max_files:
                raise ValueError("FFDec export exceeds its file/byte budget")
            result[path.relative_to(directory).as_posix()] = digest(body)
    return result


SVG_NS = "{http://www.w3.org/2000/svg}"
NUMBER = re.compile(r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")


def png_dimensions(body: bytes) -> tuple[int, int]:
    if not body.startswith(b"\x89PNG\r\n\x1a\n") or len(body) < 24:
        raise ValueError("FFDec returned an incomplete sampled PNG")
    return struct.unpack(">II", body[16:24])


def sampled_geometry(svg_path: Path, png_path: Path, density: float) -> dict:
    """Derive the sampled raster's geometry from the FFDec SVG and PNG canvases.

    FFDec exports ``sprite:png`` with ``Timeline.getDisplayRectWithFilters``:
    the display rect grown symmetrically by the summed per-filter delta
    (``FILTER.getDeltaX/Y``, e.g. blurX + blurY). The ``sprite:svg`` export
    keeps the unexpanded display rect and maps local coordinates into it with
    ``translate(-min)``. The two canvases therefore differ only by that
    symmetric margin; deriving it here keeps the raster, its pivot and its
    declared size consistent instead of reimplementing every filter's delta
    (including nested sprite filters) in this adapter.
    """
    svg = svg_geometry(svg_path)
    width, height = png_dimensions(bounded_read(png_path))
    if svg["width"] == 0 or svg["height"] == 0:
        return svg
    margin_x = (width / density - svg["width"]) / 2
    margin_y = (height / density - svg["height"]) / 2
    if margin_x < -0.5 or margin_y < -0.5:
        raise ValueError(f"sampled PNG canvas is smaller than its SVG display rect: {png_path}")
    return {
        "origin": [svg["origin"][0] - margin_x, svg["origin"][1] - margin_y],
        "width": width / density,
        "height": height / density,
    }


def svg_geometry(path: Path) -> dict:
    svg = ET.parse(path).getroot()
    width = float((svg.get("width") or "").removesuffix("px"))
    height = float((svg.get("height") or "").removesuffix("px"))
    origin = [0.0, 0.0]
    group = svg.find(SVG_NS + "g")
    transform = group.get("transform") if group is not None else None
    if transform:
        values = [float(value) for value in NUMBER.findall(transform)]
        if len(values) != 6 or values[:4] != [1.0, 0.0, 0.0, 1.0]:
            raise ValueError(f"sampled SVG registration transform changed: {path}")
        origin = [-values[4], -values[5]]
    if width < 0 or height < 0:
        raise ValueError(f"sampled SVG has invalid size: {path}")
    return {"origin": origin, "width": width, "height": height}


def transparent_png() -> bytes:
    import zlib
    def chunk(kind: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))
    header = struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0)
    pixels = b"\x00\x00\x00\x00\x00"
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))


def cached_phase(directory: Path, produce, *, keep_partial=False, limit=MAX_INPUT,
                 max_total=MAX_EXPORT, max_files=20_000):
    stamp = directory.with_suffix(".inventory.json")
    if stamp.exists() and directory.is_dir():
        try:
            expected = json.loads(bounded_read(stamp, 4 * 1024 * 1024))
        except json.JSONDecodeError as error:
            print(f"Invalid cache inventory {stamp}: {error}; rebuilding this prerequisite.", file=sys.stderr)
            stamp.replace(stamp.with_suffix(".invalid.json"))
        else:
            if expected == inventory(directory, limit, max_total, max_files):
                return
            print(f"Rebuilding changed prerequisite: {directory.name}", flush=True)
    # This cache subdirectory is owned by this source/tool revision and phase.
    if directory.exists() and not keep_partial:
        shutil.rmtree(directory)
    directory.mkdir(parents=True, exist_ok=True)
    produce(directory)
    files = inventory(directory, limit, max_total, max_files)
    if not files:
        raise ValueError(f"export produced no files: {directory}")
    stamp.write_text(json.dumps(files, sort_keys=True) + "\n", encoding="utf-8")


def rust_binary(args, runner: Runner) -> Path:
    if args.binary:
        binary = args.binary.resolve()
        if not binary.is_file():
            raise ValueError(f"Rust compiler binary does not exist: {binary}")
        return binary
    print("Building the Rust GAF compiler…", flush=True)
    command = ["cargo", "build", "--locked", "-p", "roco-swf-bake"]
    runner.run(command, cwd=ROOT)
    metadata = runner.run(["cargo", "metadata", "--no-deps", "--format-version", "1"],
                          cwd=ROOT, capture=True)
    target = Path(json.loads(metadata)["target_directory"])
    return target / "debug" / ("roco-swf-bake.exe" if os.name == "nt" else "roco-swf-bake")


def run(args):
    output = args.output.resolve()
    if output.exists():
        raise ValueError(f"Output already exists: {output}; use the compiler's verify command or a new output directory")
    output.parent.mkdir(parents=True, exist_ok=True)
    ffdec = args.ffdec.resolve()
    jar_hash = digest(bounded_read(ffdec, 128 * 1024 * 1024))
    if jar_hash != FFDEC_SHA:
        raise ValueError("Unsupported FFDec revision: use the unmodified ffdec.jar from FFDec 26.3.0; "
                         f"expected {FFDEC_SHA}, got {jar_hash}")
    library_hash = digest(bounded_read(ffdec.parent / "lib" / "ffdec_lib.jar", 128 * 1024 * 1024))
    if library_hash != FFDEC_LIBRARY_SHA:
        raise ValueError(f"Unsupported FFDec library revision: expected {FFDEC_LIBRARY_SHA}, got {library_hash}")
    work = (args.work_dir or output.parent / ".swf-bake-cache").resolve()
    work.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="swf-bake-", dir=work) as temporary:
        temporary = Path(temporary)
        runner = Runner(temporary, args.timeout)
        def interrupted(signum, _frame):
            raise KeyboardInterrupt(f"received signal {signum}")
        previous = {sig: signal.signal(sig, interrupted) for sig in (signal.SIGINT, signal.SIGTERM)}
        try:
            if args.url:
                request = urllib.request.Request(args.url, headers={"User-Agent": "RocoEdge-SwfBake/0.1"})
                deadline = time.monotonic() + args.timeout
                with urllib.request.urlopen(request, timeout=min(args.timeout, 30)) as response:
                    chunks = []
                    size = 0
                    while size <= MAX_INPUT:
                        if time.monotonic() >= deadline:
                            raise TimeoutError("SWF download deadline exceeded")
                        chunk = response.read1(min(65536, MAX_INPUT + 1 - size))
                        if not chunk:
                            break
                        chunks.append(chunk)
                        size += len(chunk)
                    swf = b"".join(chunks)
                if len(swf) > MAX_INPUT:
                    raise ValueError("downloaded SWF exceeds 32 MiB")
            else:
                swf = bounded_read(args.input)
            if len(swf) < 8 or swf[:3] not in (b"FWS", b"CWS", b"ZWS"):
                raise ValueError("input is not an FWS/CWS/ZWS Flash movie")
            source_hash = digest(swf)
            cache = work / digest(f"ffdec-xml-2.2:{source_hash}:{jar_hash}:{library_hash}".encode())
            cache.mkdir(exist_ok=True)
            lock = cache / "conversion.lock"
            try:
                fd = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            except FileExistsError as exc:
                raise ValueError(f"Source conversion is busy, or a previous process was interrupted: {lock}; "
                                 "retry after the owner exits; remove a stale lock only after checking its recorded PID") from exc
            with os.fdopen(fd, "w") as stream:
                stream.write(str(os.getpid()) + "\n")
            try:
                source_path = cache / "source.swf"
                source_path.write_bytes(swf)
                java_home = cache / "java-home"
                ffdec_command = [args.java, "-Xmx512m", f"-Duser.home={java_home}", "-Djava.awt.headless=true", "-jar", str(ffdec)]
                xml_dir = cache / "xml"
                print("Reading SWF definitions and ActionScript…", flush=True)
                cached_phase(xml_dir, lambda path: runner.run(ffdec_command + ["-swf2xml", str(source_path), str(path / "source.xml")]),
                             limit=args.max_xml_bytes)
                export = cache / "export"
                cached_phase(export,
                             lambda path: runner.run(ffdec_command + ["-format", "shape:svg,image:png", "-export", "script,shape,image", str(path), str(source_path)]),
                             limit=args.max_export_bytes, max_total=args.max_export_bytes)
                binary = rust_binary(args, runner)
                proxy_limit = min(256 * 1024 * 1024, max(64 * 1024 * 1024, args.max_xml_bytes * 2))
                options = ["--xml", str(xml_dir / "source.xml"), "--scripts", str(export / "scripts"),
                           "--linkage", args.linkage, "--scale", str(args.scale), "--density", str(args.density),
                           "--atlas-size", str(args.atlas_size), "--pixel-budget-mib", str(args.pixel_budget_mib),
                           "--max-xml-bytes", str(args.max_xml_bytes)]
                options += ["--filter-policy", args.filter_policy]
                if args.precompose_source_blends:
                    options += ["--precompose-source-blends"]
                if args.full_timeline_sequence:
                    options += ["--full-timeline-sequence", args.full_timeline_sequence]
                proxy_xml = temporary / "filter-proxies.xml"
                plan = json.loads(runner.run([str(binary), "plan"] + options + ["--proxy-xml", str(proxy_xml)], capture=True))
                if plan["notices"]:
                    print(f"Native GAF filter projection: {len(plan['notices'])} source differences will be recorded in manifest.json.", flush=True)
                version = runner.run([args.resvg, "--version"], capture=True).decode().strip()
                if version != TOOLS["resvg"]["version"]:
                    raise ValueError(f"Unsupported resvg revision {version!r}; use resvg 0.48.1")
                sampled = [request for request in plan["rasters"] if request["kind"] == "sampled_frame"]
                filtered = [request for request in plan["rasters"] if request["kind"] == "filtered_shape"]
                proxy_requests = filtered + sampled
                proxy_hash = None
                proxy_directory = None
                if proxy_requests:
                    for request in filtered:
                        if max(request["width"], request["height"]) * args.density + 4 > args.atlas_size:
                            raise ValueError(
                                f"Filtered part {request['character']} ({request['width']}x{request['height']} source "
                                f"at density {args.density}) exceeds the atlas budget {args.atlas_size}")
                    proxy_hash = digest(bounded_read(proxy_xml, proxy_limit))
                    proxy_key = digest(json.dumps({
                        "xml": proxy_hash,
                        "density": args.density,
                        "filtered": [request["proxy_character"] for request in filtered],
                        "sampled": [[request["proxy_character"], request["frame"]] for request in sampled],
                    }, sort_keys=True).encode())
                    proxy_directory = cache / ("proxy-" + proxy_key)
                    def render_proxy(path):
                        local_xml = path / "proxy.xml"
                        local_xml.write_bytes(bounded_read(proxy_xml, proxy_limit))
                        runner.run(ffdec_command + ["-xml2swf", str(local_xml), str(path / "proxy.swf")])
                        ids = ",".join(sorted({str(request["proxy_character"]) for request in proxy_requests}))
                        runner.run(ffdec_command + ["-format", "sprite:png", "-selectid", ids,
                            "-zoom", str(args.density), "-export", "sprite", str(path / "frames"), str(path / "proxy.swf")])
                        if sampled:
                            runner.run(ffdec_command + ["-format", "sprite:svg", "-selectid", ids,
                                "-export", "sprite", str(path / "svg"), str(path / "proxy.swf")])
                        for request in filtered:
                            file = path / "frames" / f"DefineSprite_{request['proxy_character']}" / "1.png"
                            data = bounded_read(file)
                            if not data.startswith(b"\x89PNG\r\n\x1a\n") or not data.endswith(b"IEND\xaeB`\x82"):
                                raise ValueError(f"FFDec returned an incomplete filtered PNG: {file}")
                        for request in sampled:
                            file = path / "frames" / f"DefineSprite_{request['proxy_character']}" / f"{request['frame']}.png"
                            width, height = png_dimensions(bounded_read(file))
                            if width > args.atlas_size - 4 or height > args.atlas_size - 4:
                                raise ValueError(
                                    f"Sampled frame {request['character']} ({width}x{height} px "
                                    f"at density {args.density}) exceeds atlas {args.atlas_size}")
                            svg = path / "svg" / f"DefineSprite_{request['proxy_character']}" / f"{request['frame']}.svg"
                            if not svg.is_file():
                                raise ValueError(f"FFDec returned no sampled SVG: {svg}")
                            sampled_geometry(svg, file, args.density)
                    print(f"Materializing {len(proxy_requests)} proxy parts with their source quality settings…", flush=True)
                    cached_phase(
                        proxy_directory, render_proxy, limit=proxy_limit,
                        max_total=max(MAX_EXPORT, args.max_export_bytes),
                        max_files=max(20_000, len(proxy_requests) * 2 + 64))
                raster_key = digest(json.dumps({"version": version, "density": args.density,
                    "sampler": "ffdec-symmetric-filter-margin-1",
                    "requests": plan["rasters"], "export": inventory(export), "proxy": proxy_hash,
                    "proxy_inventory": inventory(
                        proxy_directory, proxy_limit,
                        max(MAX_EXPORT, args.max_export_bytes),
                        max(20_000, len(proxy_requests) * 2 + 64))
                        if proxy_directory else {}}, sort_keys=True).encode())
                raster_dir = cache / ("raster-" + raster_key)
                print(f"Rasterizing {len(plan['rasters'])} unique parts; {plan['timeline_count']} nested timelines…", flush=True)
                def render(path):
                    geometries = {}
                    for request in plan["rasters"]:
                        ident = request["character"]
                        target = path / f"{ident}.png"
                        marker = path / f"{ident}.sha256"
                        if request["kind"] != "sampled_frame" and target.is_file() and marker.is_file():
                            if digest(bounded_read(target)) == marker.read_text(encoding="ascii").strip():
                                continue
                        if request["kind"] == "shape":
                            svg = export / "shapes" / f"{ident}.svg"
                            if not svg.is_file():
                                raise ValueError(f"Missing exported vector: {svg}")
                            # Per-part source dimensions bound resvg allocation before rendering.
                            if max(request["width"], request["height"]) * args.density + 4 > args.atlas_size:
                                raise ValueError(
                                    f"Part {ident} ({request['width']}x{request['height']} source "
                                    f"at density {args.density}) exceeds atlas {args.atlas_size}; "
                                    "select --atlas-size or --density explicitly")
                            runner.run([args.resvg, "--zoom", str(args.density), str(svg), str(target)])
                        elif request["kind"] == "filtered_shape":
                            source = proxy_directory / "frames" / f"DefineSprite_{request['proxy_character']}" / "1.png"
                            target.write_bytes(bounded_read(source))
                        elif request["kind"] == "sampled_frame":
                            source = proxy_directory / "frames" / f"DefineSprite_{request['proxy_character']}" / f"{request['frame']}.png"
                            svg = proxy_directory / "svg" / f"DefineSprite_{request['proxy_character']}" / f"{request['frame']}.svg"
                            geometry = sampled_geometry(svg, source, args.density)
                            if geometry["width"] == 0 or geometry["height"] == 0:
                                target.write_bytes(transparent_png())
                            else:
                                target.write_bytes(bounded_read(source))
                            geometries[str(ident)] = geometry
                        else:
                            candidates = sorted((export / "images").glob(f"{ident}.png"))
                            if len(candidates) != 1:
                                raise ValueError(f"Expected exactly one PNG for bitmap {ident}")
                            target.write_bytes(bounded_read(candidates[0]))
                        marker.write_text(digest(bounded_read(target)) + "\n", encoding="ascii")
                    if sampled:
                        (path / "geometry.json").write_text(
                            json.dumps(geometries, sort_keys=True) + "\n", encoding="utf-8")
                cached_phase(
                    raster_dir, render, keep_partial=True,
                    max_total=max(MAX_EXPORT, args.max_export_bytes),
                    max_files=max(20_000, len(plan["rasters"]) * 2 + 64))
                staging = temporary / "bundle"
                pack_options = ["--rasters", str(raster_dir)]
                if sampled:
                    pack_options += ["--geometry", str(raster_dir / "geometry.json")]
                result = json.loads(runner.run([str(binary), "pack"] + options + pack_options + [
                    "--output", str(staging), "--name", args.name,
                    "--swf-sha256", source_hash, "--ffdec-sha256", jar_hash,
                    "--ffdec-library-sha256", library_hash,
                    "--compiler-sha256", digest(bounded_read(binary, 128 * 1024 * 1024)),
                    "--rasterizer", "resvg/" + version + ("+ffdec-png/26.3.0" if proxy_requests else "")], capture=True))
                if output.exists():
                    raise ValueError(f"Output appeared during conversion: {output}")
                staging.rename(output)
                print(json.dumps({"output": str(output), "files": result["files"],
                                  "decoded_atlas_bytes": result["decoded_atlas_bytes"]}, ensure_ascii=False, indent=2))
            finally:
                lock.unlink()
        except BaseException:
            # Preserve failed-command evidence outside the task-owned temp tree.
            logs = work / "last-failure"
            logs.mkdir(exist_ok=True)
            for path in temporary.glob("process-*.log"):
                shutil.copy2(path, logs / path.name)
            raise
        finally:
            cleanup_errors = []
            try:
                runner.stop()
            except BaseException as error:
                cleanup_errors.append(error)
            for sig, handler in previous.items():
                try:
                    signal.signal(sig, handler)
                except BaseException as error:
                    cleanup_errors.append(error)
            if cleanup_errors:
                raise BaseExceptionGroup("Conversion cleanup failed", cleanup_errors)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--input", type=Path)
    source.add_argument("--url", help="public HTTP(S) SWF URL")
    parser.add_argument("--ffdec", type=Path, required=True, help="FFDec 26.3.0 ffdec.jar")
    parser.add_argument("--resvg", default="resvg")
    parser.add_argument("--java", default="java")
    parser.add_argument("--binary", type=Path, help="use an already built roco-swf-bake executable")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--work-dir", type=Path)
    parser.add_argument("--name", default="animation")
    parser.add_argument("--linkage", default="Spirit")
    parser.add_argument("--scale", type=float, default=1.667)
    parser.add_argument("--density", type=float, default=2.0)
    parser.add_argument("--atlas-size", type=int, default=2048)
    parser.add_argument("--pixel-budget-mib", type=int, default=128)
    parser.add_argument("--max-export-bytes", type=int, default=MAX_EXPORT,
                        help="FFDec export inventory ceiling (per-file read limit and total bytes)")
    parser.add_argument("--max-xml-bytes", type=int, default=32 * 1024 * 1024,
                        help="FFDec XML input bound; raise only for a measured oversized source")
    parser.add_argument("--full-timeline-sequence",
                        help="add this sequence over the whole linked root timeline when it has no authored frame labels")
    parser.add_argument("--filter-policy", choices=["strict", "contextual", "native-gaf"], default="strict",
                        help="strict rejects unrepresented/group filter semantics; contextual rasterizes them per frame; native-gaf records explicit runtime approximations")
    parser.add_argument("--precompose-source-blends", action="store_true",
                        help="in contextual mode, precompose frames with source blend modes into normal-blend flipbooks")
    parser.add_argument("--timeout", type=float, default=180, help="deadline in seconds per external operation")
    args = parser.parse_args()
    if not 1 <= args.timeout <= 3600:
        parser.error("--timeout must be between 1 and 3600 seconds")
    if args.url and not args.url.startswith(("http://", "https://")):
        parser.error("--url must use HTTP or HTTPS")
    try:
        run(args)
    except KeyboardInterrupt:
        print("Conversion cancelled; validated prerequisites remain cached.", file=sys.stderr)
        return 130
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"Conversion failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
