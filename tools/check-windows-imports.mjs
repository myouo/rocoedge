#!/usr/bin/env node
// Reject shipped PE binaries that still depend on the Visual C++ runtime.
//
// Static-CRT linking (`target-feature=+crt-static`) removes VCRUNTIME/MSVCP and
// the api-ms-win-crt-* forwarders. If a future dependency or build flag brings
// the dynamic runtime back, the DLL still builds and tests still pass on a
// developer machine; only an end user without the VC++ Redistributable fails.
// Check the import table of every artifact we actually distribute.
//
// The inspection and forbidden-import contract live in scripts/lib so the
// desktop release pipeline enforces the same rule.
import { assertWindowsBinaries } from "../../scripts/lib/windows-imports.mjs";

function fail(message) {
  console.error(`[rocoedge-windows-imports] ${message}`);
  process.exit(1);
}

const files = process.argv.slice(2);
if (!files.length) {
  fail("usage: node heads/roco_edge/check-windows-imports.mjs <pe-file>...");
}
try {
  for (const { file, imports } of assertWindowsBinaries(files)) {
    console.log(
      `[rocoedge-windows-imports] ${file}: ${imports.length} imports, no dynamic CRT`
    );
  }
} catch (error) {
  fail(error.message);
}
