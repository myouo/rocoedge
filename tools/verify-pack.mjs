#!/usr/bin/env node
// 对着**真实出包的 pck** 断言资源处置结果。
//
// 业务数据由共享层持有，Edge 不再打包归档 json；这里守住的是剩下两类资源：
// 明文 json 一条都不能进包，延迟界面图片的旁路负载必须进包且与源树逐字节一致。
// `exclude_filter` 写错了、预设选错了、或者 `include_filter` 漏了 `*.uibc7`，
// 只有拿到导出产物才暴露。
//
// 它同时是 pck 读取器的自我检验：目录里每条条目都带自己的 md5，全量核对等于拿
// 产物自身的完整性数据验证"我们对 pck 布局的理解是对的"。偏移算错一个字节，
// 这里就全红——这不是多余的保险，那个约定真的被写错过一次。
//
// 用法：
//   node heads/roco_edge/verify-pack.mjs dist/rocoedge/windows/rocoedge.pck
//   node heads/roco_edge/verify-pack.mjs <pck> --json        # 机器可读
//   node heads/roco_edge/verify-pack.mjs <pck> --skip-md5    # 跳过全量 md5（慢）
import { createHash } from "node:crypto";
import { existsSync, statSync } from "node:fs";
import { dirname, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { readPck } from "../../scripts/lib/godot-pck.mjs";
import {
  buildOnlyImportKeys,
  syncBuildOnlyProjection,
} from "./build-only-assets.mjs";
import {
  requiredUiImportKeys,
  retiredUiImportKeys,
  syncUiImportProjection,
} from "./retired-ui-imports.mjs";
import { uiArtPayloads } from "./ui-art-payloads.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repositoryRoot = resolve(here, "..", "..");

function fail(message) {
  console.error(`[rocoedge] ${message}`);
  process.exit(1);
}

function printHelp() {
  console.log(`用法：
  node heads/roco_edge/verify-pack.mjs <pck> [--json] [--skip-md5]

断言：
  1. 目录里每一条条目的 md5 与内容相符（证明本次解析没有错位）
  2. 包里一条明文 .json 都不剩（被 exclude_filter 排干净）
  3. 延迟界面图片负载都在包里，且解压后与源树的像素投影逐字节相同
  4. 生成器专用图片一个都不在包里（build-only-assets.json 与源树引用一致）

< pck> 是导出产物的路径，例如 dist/rocoedge/windows/rocoedge.pck。`);
}

const args = process.argv.slice(2);
let pckPath = null;
let asJson = false;
let skipMd5 = false;
for (const argument of args) {
  if (argument === "--help") {
    printHelp();
    process.exit(0);
  }
  if (argument === "--json") {
    asJson = true;
    continue;
  }
  if (argument === "--skip-md5") {
    skipMd5 = true;
    continue;
  }
  if (argument.startsWith("-")) {
    fail(`未知参数：${argument}`);
  }
  if (pckPath !== null) {
    fail(`只接受一个 pck 路径，多给了：${argument}`);
  }
  pckPath = argument;
}
if (pckPath === null) {
  fail("没给 pck 路径。用法：node heads/roco_edge/verify-pack.mjs <pck>");
}
if (!existsSync(pckPath)) {
  fail(`找不到 pck：${pckPath}`);
}

let pck;
try {
  pck = readPck(pckPath);
} catch (error) {
  fail(error.message);
}

// 树内的产物按仓库相对路径显示；树外的（比如临时目录里的冒烟包）就报绝对路径，
// 免得屏幕上出现一串 `../../..`。
const resolvedPck = resolve(pckPath);
const withinRepository = relative(repositoryRoot, resolvedPck);
const label = (
  withinRepository.startsWith("..") ? resolvedPck : withinRepository
)
  .split("\\")
  .join("/");
const findings = [];

// 1. 全量 md5。这是本脚本"解析没写错"的唯一硬证据：布局理解错一字节，这里就全红。
let md5Checked = 0;
let md5Mismatched = 0;
if (!skipMd5) {
  for (const entry of pck.list) {
    const digest = createHash("md5").update(pck.read(entry)).digest();
    md5Checked += 1;
    if (Buffer.compare(digest, entry.md5) !== 0) {
      md5Mismatched += 1;
      if (md5Mismatched <= 5) {
        findings.push(`条目 ${entry.path} 的 md5 与内容不符，偏移解析可能错位`);
      }
    }
  }
  if (md5Mismatched > 5) {
    findings.push(`……另有 ${md5Mismatched - 5} 条同样不符`);
  }
}

// 2. 原件必须排干净。留一条就是白压一条，还会把归档数据按明文发出去。
const raw = pck.list.filter((entry) => entry.path.endsWith(".json"));
for (const entry of raw.slice(0, 5)) {
  findings.push(`包里还有明文 json：${entry.path}`);
}
if (raw.length > 5) {
  findings.push(`……另有 ${raw.length - 5} 条明文 json`);
}
if (raw.length > 0) {
  findings.push("检查 export_presets.cfg 的 exclude_filter 是否含 *.json");
}

// 3. 延迟界面图片负载必须在包里，而且解出来的像素投影要和源树里的归档一致——
//    只证明"在"是不够的，"在但内容不对"才是最坏的情况：界面会静默画错。
let uiImageCount = 0;
let buildOnlyCount = 0;
try {
  syncUiImportProjection(here, true);
  buildOnlyCount = syncBuildOnlyProjection(here, true).excluded.length;
  const buildOnlyLeaks = buildOnlyImportKeys(here).filter((key) =>
    pck.entries.has(key)
  );
  for (const key of buildOnlyLeaks.slice(0, 5)) {
    findings.push(`Build-only asset still exported: ${key}`);
  }
  if (buildOnlyLeaks.length > 5) {
    findings.push(`……另有 ${buildOnlyLeaks.length - 5} 条生成器专用图片`);
  }
  for (const key of retiredUiImportKeys(here)) {
    if (pck.entries.has(key))
      findings.push(`Retired UI texture still exported: ${key}`);
  }
  for (const key of requiredUiImportKeys(here)) {
    if (!pck.entries.has(key))
      findings.push(`Required UI texture missing: ${key}`);
  }
  for (const key of pck.entries.keys()) {
    if (/^Assets\/DeferredUI\/.+\.(?:gzip|uiwebp|uiastc)$/u.test(key))
      findings.push(
        `Obsolete or wrong-platform UI payload still exported: ${key}`
      );
  }
  for (const image of uiArtPayloads(here, "desktop")) {
    const entry = pck.entries.get(image.key);
    if (entry === undefined || !pck.read(entry).equals(image.raw)) {
      findings.push(`界面图片负载缺失或与归档不一致：${image.key}`);
    } else {
      uiImageCount += 1;
    }
  }
} catch (error) {
  findings.push(`界面图片负载核验失败：${error.message}`);
}

if (findings.length > 0) {
  if (asJson) {
    console.log(
      JSON.stringify({ pck: label, passed: false, findings }, null, 2)
    );
  } else {
    console.error(`[rocoedge] ${label} 没有通过 pck 断言：`);
    for (const finding of findings) {
      console.error(`  ${finding}`);
    }
  }
  process.exit(1);
}

const summary = {
  pck: label,
  passed: true,
  byteLength: statSync(pckPath).size,
  godotVersion: pck.godotVersion,
  entries: pck.list.length,
  md5: { checked: md5Checked, mismatched: md5Mismatched },
  plainJson: raw.length,
  deferredUiImages: uiImageCount,
  buildOnlyAssets: buildOnlyCount,
};

if (asJson) {
  console.log(JSON.stringify(summary, null, 2));
} else {
  console.log(
    `[rocoedge] ${label}  ${(summary.byteLength / 1048576).toFixed(1)} MiB，` +
      `${summary.entries} 个条目（Godot ${pck.godotVersion}）`
  );
  if (!skipMd5) {
    console.log(
      `[rocoedge] 全量 md5 核对通过：${md5Checked}/${pck.list.length}`
    );
  }
  console.log(`[rocoedge] 明文 .json 条目：0`);
  console.log(
    `[rocoedge] 延迟界面图片负载：${uiImageCount} 份，且与源树像素投影逐字节一致`
  );
  console.log(`[rocoedge] 生成器专用图片：${buildOnlyCount} 份，均不在包内`);
}
