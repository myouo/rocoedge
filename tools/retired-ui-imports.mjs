// Only retire originals already replaced by deferred payloads. Archive PNGs stay
// in the source tree for generators and imported-pixel verification.
import { readFileSync, readdirSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const manifest = "Assets/DeferredUI/retired-imports.json";
const textExtensions = /\.(?:gd|tscn|tres|gdshader|rs)$/u;

function files(directory) {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const path = join(directory, entry.name);
    return entry.isDirectory()
      ? files(path)
      : textExtensions.test(entry.name)
        ? [path]
        : [];
  });
}

export function classifyUiImports(sources, documents) {
  const references = new Map();
  const literalPatterns = [
    /["'](res:\/\/Assets\/[^"'\r\n]*)["']/gu,
    // RichTextLabel BBCode embeds asset paths inside a larger string literal.
    /\[img(?:=[^\]]*)?\](res:\/\/Assets\/[^"'\r\n\[\]]*)\[\/img\]/gu,
  ];
  for (const [file, text] of documents) {
    // A formatted or concatenated path retains its whole known prefix. This
    // intentionally keeps dynamic SkinPicker variants, even if a concrete PNG
    // name never occurs in a scene. Unknown suffixes are not proof of absence.
    for (const pattern of literalPatterns) {
      for (const match of text.matchAll(pattern)) {
        const literal = match[1];
        const prefix = literal.split(/[%{$]/u)[0];
        const exact = prefix === literal && literal.endsWith(".png");
        for (const source of sources) {
          if (exact ? source === literal : source.startsWith(prefix)) {
            if (!references.has(source)) references.set(source, new Set());
            references.get(source).add(file);
          }
        }
      }
    }
  }
  return {
    generator: "heads/roco_edge/retired-ui-imports.mjs; DO NOT EDIT",
    version: 1,
    excluded: sources.filter((source) => !references.has(source)).sort(),
    retained: sources
      .filter((source) => references.has(source))
      .sort()
      .map((source) => ({
        source,
        references: [...references.get(source)].sort(),
      })),
  };
}

// Explicit production roots only. Tests, tools and research JSON do not ship.
// Shared with build-only-assets.mjs so both exclusion manifests classify
// references with exactly the same conservative rules.
export function productionDocuments(project) {
  const paths = ["Scenes", "Scripts", "Themes", "Assets", "crates"].flatMap(
    (root) => files(join(project, root))
  );
  paths.push(join(project, "project.godot"));
  // `combat_control_art.rs` holds compiled H5 frame metadata for scene
  // generators and `check_combat_control_source.gd`; it never loads textures
  // at runtime, while the generated scenes already use DeferredUI payloads.
  const metadataOnly = new Set([
    "crates/rocoedge/src/combat/combat_control_art.rs",
  ]);
  return paths
    .map((path) => relative(project, path).replaceAll("\\", "/"))
    .filter((rel) => !metadataOnly.has(rel))
    .map((rel) => [rel, readFileSync(join(project, rel), "utf8")]);
}

export function uiImportProjection(project) {
  const aliases = JSON.parse(
    readFileSync(join(project, "Assets/DeferredUI/sources.json"), "utf8")
  );
  const sources = [...new Set(Object.values(aliases).flat())];
  if (
    !sources.length ||
    sources.some(
      (source) =>
        !/^res:\/\/Assets\/(?:Official|UI\/GamePanels)\/.+\.png$/u.test(
          source
        ) || source.includes("..")
    )
  ) {
    throw new Error("Invalid deferred UI source inventory");
  }
  return classifyUiImports(sources, productionDocuments(project));
}

export function syncUiImportProjection(project, checking) {
  const projection = uiImportProjection(project);
  const path = join(project, manifest);
  const expected = JSON.stringify(projection, null, 2) + "\n";
  if (checking) {
    if (readFileSync(path, "utf8") !== expected) {
      throw new Error(
        "Deferred UI export exclusions are stale; run node heads/roco_edge/retired-ui-imports.mjs"
      );
    }
  } else {
    const temporary = `${path}.${process.pid}.tmp`;
    writeFileSync(temporary, expected);
    renameSync(temporary, path);
  }
  return projection;
}

function importKeys(project, sources) {
  return sources.flatMap((source) => {
    const key = source.slice("res://".length);
    const settings = readFileSync(join(project, key + ".import"), "utf8");
    const imports = [
      ...settings.matchAll(/"res:\/\/(\.godot\/imported\/[^"\r\n]+)"/gu),
    ].map((match) => match[1]);
    if (!imports.length)
      throw new Error(`Missing imported texture projection: ${source}`);
    return [key, key + ".import", ...new Set(imports)];
  });
}

export function retiredUiImportKeys(project) {
  const { excluded } = JSON.parse(
    readFileSync(join(project, manifest), "utf8")
  );
  return importKeys(project, excluded);
}

export function requiredUiImportKeys(project) {
  const { retained } = JSON.parse(
    readFileSync(join(project, manifest), "utf8")
  );
  // Godot ships the import remap and texture, rather than the source PNG.
  return importKeys(
    project,
    retained.map((entry) => entry.source)
  ).filter((key) => !key.endsWith(".png"));
}

if (
  process.argv[1] &&
  resolve(process.argv[1]) === fileURLToPath(import.meta.url)
) {
  if (process.argv.slice(2).some((argument) => argument !== "--check"))
    throw new Error("Expected --check or no arguments");
  const result = syncUiImportProjection(
    dirname(fileURLToPath(import.meta.url)),
    process.argv.includes("--check")
  );
  console.log(
    `[rocoedge] UI originals: ${result.excluded.length} retired, ${result.retained.length} retained by production references`
  );
}
