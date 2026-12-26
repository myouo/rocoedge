import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { inflateSync } from "node:zlib";

const RUIT_MAGIC = "RUIT";
const RUIT_VERSION = 2;
const RUIT_HEADER_LEN = 24;
const RUIT_FLAG_HAS_ALPHA_MASK = 1;
const RUIT_TARGETS = {
  desktop: [{ ext: ".uibc7", formatId: 1, hashKey: "bc7_sha256" }],
  android: [{ ext: ".uiastc", formatId: 2, hashKey: "astc_sha256" }],
  all: [
    { ext: ".uibc7", formatId: 1, hashKey: "bc7_sha256" },
    { ext: ".uiastc", formatId: 2, hashKey: "astc_sha256" },
  ],
};

function pad4(value) {
  return (value + 3) & ~3;
}

// Build-time provenance only. Runtime receives typed resource properties and never JSON.
export function uiArtPayloads(project, target = "desktop") {
  const specs = RUIT_TARGETS[target];
  if (!specs) {
    throw new Error(`Unknown deferred UI payload target: ${target}`);
  }
  const sources = JSON.parse(
    readFileSync(join(project, "Assets/DeferredUI/sources.json"), "utf8")
  );
  const prepared = JSON.parse(
    readFileSync(join(project, "Assets/DeferredUI/prepared.json"), "utf8")
  );
  if (prepared.profile !== "godot-4.8-imported-gpu-compressed-v4") {
    throw new Error("Deferred UI import projection is stale");
  }
  const results = [];
  for (const [digest, aliases] of Object.entries(sources)) {
    if (
      !/^[a-f0-9]{64}$/u.test(digest) ||
      !Array.isArray(aliases) ||
      aliases.length === 0
    ) {
      throw new Error("Invalid deferred UI image provenance");
    }
    const metadata = prepared.images[digest];
    for (const source of aliases) {
      if (
        !(
          source.startsWith("res://Assets/Official/") ||
          source.startsWith("res://Assets/UI/GamePanels/")
        ) ||
        source.includes("..") ||
        !source.endsWith(".png")
      ) {
        throw new Error(`Invalid deferred UI source: ${source}`);
      }
      const raw = readFileSync(join(project, source.slice("res://".length)));
      if (createHash("sha256").update(raw).digest("hex") !== digest) {
        throw new Error(
          `Deferred UI source changed: ${source}; regenerate its owning scenes`
        );
      }
      const settings = readFileSync(
        join(project, source.slice("res://".length) + ".import"),
        "utf8"
      )
        .replace(/\r\n/gu, "\n")
        .split("[params]")[1]
        ?.trim();
      if (
        !metadata ||
        !settings ||
        createHash("sha256").update(settings).digest("hex") !==
          metadata.import_sha256
      ) {
        throw new Error(`Deferred UI import parameters changed: ${source}`);
      }
    }
    const source = aliases[0];
    for (const spec of specs) {
      const key = `Assets/DeferredUI/${digest}${spec.ext}`;
      const path = join(project, key);
      const container = readFileSync(path);
      if (
        container.length <= RUIT_HEADER_LEN ||
        container.length > 16 * 1024 * 1024
      ) {
        throw new Error(`Invalid RUIT payload size: ${source} (${spec.ext})`);
      }
      const magic = container.toString("ascii", 0, 4);
      const version = container.readUInt8(4);
      const formatId = container.readUInt8(5);
      const flags = container.readUInt16LE(6);
      const width = container.readUInt32LE(8);
      const height = container.readUInt32LE(12);
      const expectedLen = container.readUInt32LE(16);
      const compBlocksLen = container.readUInt32LE(20);
      if (
        magic !== RUIT_MAGIC ||
        version !== RUIT_VERSION ||
        formatId !== spec.formatId ||
        flags !== RUIT_FLAG_HAS_ALPHA_MASK
      ) {
        throw new Error(
          `Deferred UI payload must be valid RUIT v2 (${spec.ext}): ${source}`
        );
      }
      if (
        width !== metadata.width ||
        height !== metadata.height ||
        expectedLen !== pad4(width) * pad4(height)
      ) {
        throw new Error(`Deferred UI dimensions mismatch: ${source}`);
      }
      const blocksEnd = RUIT_HEADER_LEN + compBlocksLen;
      if (blocksEnd >= container.length) {
        throw new Error(`Deferred UI block length out of bounds: ${source}`);
      }
      const blocks = inflateSync(
        container.subarray(RUIT_HEADER_LEN, blocksEnd),
        {
          maxOutputLength: 16 * 1024 * 1024,
        }
      );
      if (
        blocks.length !== expectedLen ||
        createHash("sha256").update(blocks).digest("hex") !==
          metadata[spec.hashKey]
      ) {
        throw new Error(
          `Deferred UI GPU block projection changed (${spec.ext}): ${source}`
        );
      }
      const mask = inflateSync(container.subarray(blocksEnd), {
        maxOutputLength: 16 * 1024 * 1024,
      });
      if (
        mask.length !== Math.ceil((width * height) / 8) ||
        createHash("sha256").update(mask).digest("hex") !==
          metadata.alpha_sha256
      ) {
        throw new Error(
          `Deferred UI alpha mask projection changed (${spec.ext}): ${source}`
        );
      }
      results.push({ digest, raw: container, blocks, mask, key, path });
    }
  }
  return results;
}
