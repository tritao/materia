#!/usr/bin/env node
/**
 * Headless Node V8 verification for `aec/web/dist/aec-web.wasm` (Wasm-GC).
 *
 * Loads the built Wasm-GC bundle, evaluates all 5 canonical buildings, verifies 3D geometry
 * (architecture + openings + framing + MEP), 2D floor & roof plan SVGs, 0 MEP service clashes,
 * 0 PT code failures, positive verified BuildingBudget, and live HXON editing (both AST quick
 * control edit and raw source edit).
 */
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { loadAecEngine } from "./site/runtime.js";

const here = dirname(fileURLToPath(import.meta.url));
const wasmPath = process.argv[2] ? resolve(process.argv[2]) : resolve(here, "dist/aec-web.wasm");

const wasmBytes = readFileSync(wasmPath);
const engine = await loadAecEngine(wasmBytes);

const listRes = engine.listPresets();
assert.equal(listRes.ok, true, "listPresets should succeed");
assert.equal(listRes.count, 5, "Expected 5 canonical AEC buildings");

const expectedIds = [
  "housing-t1",
  "housing-t2",
  "housing-t3",
  "housing-two-storey-hip",
  "warehouse-500",
];
assert.deepEqual(
  listRes.presets.map((p) => p.id),
  expectedIds,
  "Canonical preset order mismatch"
);

console.log(`Loaded ${wasmPath} (${wasmBytes.length} bytes)`);

for (const preset of listRes.presets) {
  const t0 = performance.now();
  const res = engine.evaluatePreset(preset.id);
  const ms = performance.now() - t0;
  assert.equal(res.ok, true, `Preset ${preset.id} failed: ${res.error || ""}`);

  const { summary, scene, drawings, engineering } = res;
  assert.ok(summary.grossAreaM2 > 40, `${preset.id}: grossAreaM2 > 40`);
  assert.ok(summary.wallCount >= 4, `${preset.id}: wallCount >= 4`);
  assert.ok(summary.openingCount >= 4, `${preset.id}: openingCount >= 4`);

  // 3D geometry layers
  const layers = new Set(scene.boxes.map((b) => b.layer));
  assert.ok(layers.has("architecture"), `${preset.id}: architecture layer present`);
  assert.ok(layers.has("openings"), `${preset.id}: openings layer present`);
  assert.ok(layers.has("framing"), `${preset.id}: framing layer present`);
  assert.ok(scene.meshes.length >= 2, `${preset.id}: roof/gable/stair meshes present`);
  assert.ok(scene.pipes.length >= 5, `${preset.id}: MEP pipes present`);

  // 2D Floor Plan & Roof Plan SVGs
  const floorSvgs = drawings.filter((d) => d.kind === "floor");
  const roofSvgs = drawings.filter((d) => d.kind === "roof");
  assert.equal(floorSvgs.length, summary.storeyCount, `${preset.id}: 1 floor plan SVG per storey`);
  assert.equal(roofSvgs.length, 1, `${preset.id}: 1 roof plan SVG`);
  for (const d of drawings) {
    assert.ok(d.svg.startsWith("<svg ") && d.svg.includes("</svg>"), `${preset.id}: valid SVG for ${d.number}`);
  }

  // Engineering & compliance
  assert.ok(engineering.framing.totalMembers > 100, `${preset.id}: steel framing members > 100`);
  assert.ok(engineering.framing.totalKg > 500, `${preset.id}: steel mass > 500 kg`);
  assert.equal(engineering.framing.connectionErrors, 0, `${preset.id}: 0 framing connection errors`);
  assert.equal(engineering.clashes.count, 0, `${preset.id}: 0 MEP service clashes`);
  assert.equal(engineering.codesPt.failCount, 0, `${preset.id}: 0 PT code failures`);
  if (res.isResidential) {
    assert.ok(engineering.codesPt.passCount > 0, `${preset.id}: positive PT code pass count`);
  }

  // Budget & QuantityAccount
  assert.ok(engineering.budget.grandTotalIncVat > 10000, `${preset.id}: positive budget`);
  assert.equal(engineering.budget.account.verified, true, `${preset.id}: QuantityAccount verified`);
  assert.equal(engineering.budget.account.unresolvedCount, 0, `${preset.id}: 0 unresolved items`);
  if (res.isResidential) {
    assert.equal(engineering.budget.hasRateSheet, true, `${preset.id}: residential rate sheet`);
    assert.ok(engineering.budget.hiredTotalIncVat > engineering.budget.teamTotalIncVat, `${preset.id}: hired > team`);
  }

  console.log(
    `  [OK] ${preset.id.padEnd(24)} ${summary.grossAreaM2.toFixed(1).padStart(5)} m² | ` +
      `${String(engineering.framing.totalMembers).padStart(4)} steel (${engineering.framing.totalKg.toFixed(0)} kg) | ` +
      `${String(scene.pipes.length).padStart(3)} MEP | ${drawings.length} SVGs | ` +
      `PT ${engineering.codesPt.passCount}/${engineering.codesPt.totalCount} | ` +
      `€${Math.round(engineering.budget.grandTotalIncVat).toLocaleString("en-US")} | ${ms.toFixed(0)} ms`
  );
}

// Test live HXON edit (pitch quick-control + room dimension edit)
const base = engine.evaluatePreset("housing-t1");
const baseRoof = base.engineering.budget.quantities.totalRoofAreaM2;
const baseBudget = base.engineering.budget.grandTotalIncVat;

const pitched = engine.setControl("housing-t1", base.source, "f9", "pitch", "35");
assert.equal(pitched.ok, true, `Pitch edit failed: ${pitched.error || ""}`);
assert.ok(
  pitched.engineering.budget.quantities.totalRoofAreaM2 > baseRoof,
  "Steeper roof pitch should increase roof surface area"
);
assert.ok(
  pitched.engineering.budget.grandTotalIncVat > baseBudget,
  "Steeper roof pitch should increase budget"
);

const editedSrc = base.source.replace(
  'use = "living"\n      width = #a2.width + #a3.width\n      depth = 4200mm',
  'use = "living"\n      width = #a2.width + #a3.width\n      depth = 4600mm'
);
assert.notEqual(editedSrc, base.source, "Expected room depth replacement");
const deeper = engine.evaluateSource("housing-t1", editedSrc);
assert.equal(deeper.ok, true, `Live HXON room edit failed: ${deeper.error || ""}`);
assert.ok(deeper.summary.grossAreaM2 > base.summary.grossAreaM2 + 2.5, "Deeper Living room should increase area");
assert.ok(deeper.engineering.budget.grandTotalIncVat > baseBudget, "Deeper Living room should increase budget");

const wider = engine.setControl("housing-t1", base.source, "a2", "width", "4200mm");
assert.equal(wider.ok, true, `Bedroom width control failed: ${wider.error || ""}`);
assert.ok(wider.summary.grossAreaM2 > base.summary.grossAreaM2 + 4.0, "Wider Bedroom 1 should increase area");
assert.ok(wider.engineering.budget.grandTotalIncVat > baseBudget, "Wider Bedroom 1 should increase budget");

const broken = engine.evaluateSource("housing-t1", 'Building "Broken" { invalid');
assert.equal(broken.ok, false, "Invalid HXON should return ok=false");
assert.ok(broken.error && broken.error.length > 0, "Invalid HXON should include error message");

console.log(
  `  [OK] live-edit                pitch 20%->35% (roof ${baseRoof.toFixed(1)}->${pitched.engineering.budget.quantities.totalRoofAreaM2.toFixed(1)} m²) & ` +
    `room width +600mm (${base.summary.grossAreaM2.toFixed(1)}->${wider.summary.grossAreaM2.toFixed(1)} m², ` +
    `€${Math.round(baseBudget).toLocaleString("en-US")}->€${Math.round(wider.engineering.budget.grandTotalIncVat).toLocaleString("en-US")})`
);
console.log("All 5 canonical buildings + live HXON edits verified in Wasm-GC.");
