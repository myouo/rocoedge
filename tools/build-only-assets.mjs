// 只给生成器/研究用的官方图片：产品代码从不引用，导出时整份跳过。
//
// 这些 PNG/ICO 是拆件、调研和安装包构建的输入，留在源码树里供再生成和比对，
// 但不该进任何发布包。
// 清单由本脚本对生产源码重算：候选集合里的每张图只有在 `Scenes`、`Scripts`、
// `Themes`、`Assets`、`crates/rocoedge/src` 与 `project.godot` 都没有引用它时才被
// 排除；带 `%`/`{`/`$` 的拼接路径按已知前缀保守保留，与延迟界面原件的判定规则
// 完全相同（复用 `classifyUiImports`）。新引用一旦出现，`--check` 就会失败。
//
// 用法：
//   node heads/roco_edge/build-only-assets.mjs           # 生成/刷新清单并校验
//   node heads/roco_edge/build-only-assets.mjs --check   # 只校验，不写盘
import {
  existsSync,
  readFileSync,
  readdirSync,
  renameSync,
  writeFileSync,
} from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import {
  classifyUiImports,
  productionDocuments,
} from "./retired-ui-imports.mjs";

const manifest = "build-only-assets.json";

// 这些目录已经有自己的排除规则，不重复登记：
// - GafFixes/Bag/TrainingSources 由 export_presets.cfg 排除；
// - CombatMusic、FallbackD9999 带 .gdignore，Godot 本来就不导出。
const governedTrees = [
  "res://Assets/Official/GafFixes/",
  "res://Assets/Official/Bag/TrainingSources/",
  "res://Assets/Official/CombatMusic/",
  "res://Assets/Official/FallbackD9999/",
];

function images(directory) {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const path = join(directory, entry.name);
    return entry.isDirectory()
      ? images(path)
      : /\.(?:png|ico)$/u.test(entry.name)
        ? [path]
        : [];
  });
}

function deferredInventory(project) {
  const aliases = JSON.parse(
    readFileSync(join(project, "Assets/DeferredUI/sources.json"), "utf8")
  );
  // 延迟界面原件已由 retired-imports.json 处置，这里不再重复登记。
  return new Set(Object.values(aliases).flat());
}

export function buildOnlyProjection(project) {
  const inventory = deferredInventory(project);
  const candidates = [
    ...images(join(project, "Assets/Official")),
    ...images(join(project, "Assets/UI")),
    ...images(join(project, "Assets/Brand")),
  ]
    .map((path) => "res://" + relative(project, path).replaceAll("\\", "/"))
    .filter(
      (source) =>
        !inventory.has(source) &&
        !governedTrees.some((tree) => source.startsWith(tree))
    )
    .sort();
  const { excluded } = classifyUiImports(
    candidates,
    productionDocuments(project)
  );
  return {
    generator: "heads/roco_edge/build-only-assets.mjs; DO NOT EDIT",
    version: 1,
    excluded,
  };
}

export function syncBuildOnlyProjection(project, checking) {
  const projection = buildOnlyProjection(project);
  const path = join(project, manifest);
  const expected = JSON.stringify(projection, null, 2) + "\n";
  if (checking) {
    if (readFileSync(path, "utf8") !== expected) {
      throw new Error(
        "Build-only asset exclusions are stale; run node heads/roco_edge/build-only-assets.mjs"
      );
    }
  } else {
    const temporary = `${path}.${process.pid}.tmp`;
    writeFileSync(temporary, expected);
    renameSync(temporary, path);
  }
  return projection;
}

// Godot ships the import remap sidecar and the imported texture for a source PNG
// unless the export plugin skips the source; assert all of them stayed out.
export function buildOnlyImportKeys(project) {
  const { excluded } = JSON.parse(
    readFileSync(join(project, manifest), "utf8")
  );
  return excluded.flatMap((source) => {
    const key = source.slice("res://".length);
    const settings = join(project, key + ".import");
    if (!existsSync(settings)) return [key];
    const imports = [
      ...readFileSync(settings, "utf8").matchAll(
        /"res:\/\/(\.godot\/imported\/[^"\r\n]+)"/gu
      ),
    ].map((match) => match[1]);
    if (!imports.length)
      throw new Error(`Missing imported texture projection: ${source}`);
    return [key, key + ".import", ...new Set(imports)];
  });
}

if (
  process.argv[1] &&
  resolve(process.argv[1]) === fileURLToPath(import.meta.url)
) {
  if (process.argv.slice(2).some((argument) => argument !== "--check"))
    throw new Error("Expected --check or no arguments");
  const result = syncBuildOnlyProjection(
    dirname(fileURLToPath(import.meta.url)),
    process.argv.includes("--check")
  );
  console.log(
    `[rocoedge] Build-only assets: ${result.excluded.length} excluded from every export`
  );
}
