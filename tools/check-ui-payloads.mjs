#!/usr/bin/env node
// 校验延迟界面图片的旁路负载在开发树里完整且与来源投影一致。
//
// 业务数据（宠物/技能/道具/装备/服务器/称号）由共享层持有，Edge 不再有归档
// json，也不再需要预压缩负载。仍然保留的是界面图片负载：重型 PNG 以内容寻址
// 的无损 WebP/gzip 旁路文件随包发布，原件靠 `retired-ui-imports.mjs` 的导出
// 排除清单留在源码树里，供生成器与导入像素核对使用。
//
// 这个脚本是导出前的快速闸门：它不生成导出包，只断言负载、来源摘要、导入参数
// 和像素投影仍然一致，并把 UI 导入排除清单同步或校验到源码树。真正的 pck/APK
// 里是否带上了这些负载由 `verify-pack.mjs` / `verify-apk.mjs` 断言。
//
// 用法：
//   node heads/roco_edge/check-ui-payloads.mjs           # 生成/刷新排除清单并校验
//   node heads/roco_edge/check-ui-payloads.mjs --check   # 只校验，不写盘
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { syncBuildOnlyProjection } from "./build-only-assets.mjs";
import { syncUiImportProjection } from "./retired-ui-imports.mjs";
import { uiArtPayloads } from "./ui-art-payloads.mjs";

const here = dirname(fileURLToPath(import.meta.url));

function fail(message) {
  console.error(`[rocoedge] ${message}`);
  process.exit(1);
}

function printHelp() {
  console.log(`用法：
  node heads/roco_edge/check-ui-payloads.mjs           # 生成或刷新排除清单并校验
  node heads/roco_edge/check-ui-payloads.mjs --check   # 只校验，不写盘`);
}

const args = process.argv.slice(2);
for (const argument of args) {
  if (argument === "--help") {
    printHelp();
    process.exit(0);
  }
  if (argument !== "--check") {
    fail(`未知参数：${argument}`);
  }
}
const checking = args.includes("--check");

let count = 0;
let buildOnly = 0;
try {
  count = uiArtPayloads(here, "all").length;
  syncUiImportProjection(here, checking);
  buildOnly = syncBuildOnlyProjection(here, checking).excluded.length;
} catch (error) {
  fail(error.message);
}
console.log(
  `[rocoedge] ${checking ? "校验通过" : "生成完成"}：${count} 个界面图片负载，` +
    `${buildOnly} 个生成器专用图片不进包，` +
    `排除清单已${checking ? "核对" : "同步"}`
);
