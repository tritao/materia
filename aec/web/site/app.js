/** Studio boot, stage switching, evaluation flow, and wiring between the feature modules. */

import { bindDrawings, renderDrawings } from "./drawings.js";
import { el, escapeHtml, fmtKb, fmtNum, triggerDownload } from "./format.js";
import { bindEditor, closeCompletions, jumpToLine, refreshAssist } from "./hxon-editor.js";
import { bindIfcViewer } from "./ifc-viewer.js";
import { renderInspector, switchInspectorTab } from "./inspector.js";
import { loadAecEngine } from "./runtime.js";
import { currentDocument, state } from "./state.js";
import { AecViewport } from "./viewport.js";

async function init() {
  try {
    state.viewport = new AecViewport(el("viewport"), onElementSelected);
    state.engine = await loadAecEngine(fetch("./aec-web.wasm"));
    const listRes = state.engine.listPresets();
    if (!listRes.ok) throw new Error(listRes.error || "Failed to list AEC presets");
    state.presets = listRes.presets || [];
    renderPresetList();
    bindUiEvents();

    el("loading").classList.add("hidden");
    if (state.presets.length > 0) {
      openPreset(state.presets[0].id);
    }
  } catch (err) {
    el("loading").textContent = `Error loading AEC Wasm-GC engine: ${err.message}`;
    console.error(err);
  }
}

function switchStage(target) {
  state.activeStage = target;
  for (const b of document.querySelectorAll(".stage-tab")) {
    b.classList.toggle("active", b.dataset.stage === target);
  }
  el("stage-3d").hidden = target !== "3d";
  el("stage-2d").hidden = target !== "2d";
  el("stage-hxon").hidden = target !== "hxon";
  el("stage-ifc").hidden = target !== "ifc";
  if (target === "3d") state.viewport.resize();
  if (target === "hxon") refreshAssist(false);
}

function bindUiEvents() {
  // Stage tabs (3D / 2D / HXON)
  for (const btn of document.querySelectorAll(".stage-tab")) {
    btn.addEventListener("click", () => switchStage(btn.dataset.stage));
  }

  // Right inspector tabs (Verify / Budget / PT Codes / Millwork / Framing)
  for (const btn of document.querySelectorAll(".tab-btn")) {
    btn.addEventListener("click", () => switchInspectorTab(btn.dataset.tab));
  }
  el("status-verify").addEventListener("click", () => switchInspectorTab("verify"));

  // 3D Layer checkboxes
  for (const cb of document.querySelectorAll('#layer-toggles input[data-layer]')) {
    cb.addEventListener("change", () => {
      state.viewport.setLayer(cb.dataset.layer, cb.checked);
      updateSceneStats();
    });
  }
  el("cut-roof-toggle").addEventListener("change", (e) => {
    state.viewport.setCutRoof(e.target.checked);
    updateSceneStats();
  });

  // Camera buttons
  for (const btn of document.querySelectorAll(".viewport-controls button[data-view]")) {
    btn.addEventListener("click", () => state.viewport.setViewPreset(btn.dataset.view));
  }
  el("wireframe-btn").addEventListener("click", (e) => {
    const active = e.currentTarget.classList.toggle("active");
    state.viewport.setWireframe(active);
  });

  // Reset & Download Handover (.zip) / IFC4 / HXON
  el("reset-btn").addEventListener("click", () => {
    if (state.currentPresetId) openPreset(state.currentPresetId);
  });
  el("download-bundle-btn").addEventListener("click", downloadBundle);
  el("download-ifc-btn").addEventListener("click", downloadIfc);
  el("download-hxon-btn").addEventListener("click", downloadHxon);

  bindDrawings();
  bindEditor({
    evaluate: () => evaluateEditorSource(true),
    scheduleEval: scheduleLiveEval,
    focusSymbol: focusSymbolIn3d,
    switchStage,
  });
  bindIfcViewer({ showScene: showIfcScene });
}

function renderPresetList() {
  const container = el("preset-list");
  container.innerHTML = "";
  for (const p of state.presets) {
    const btn = document.createElement("button");
    btn.className = "preset-card";
    btn.dataset.presetId = p.id;
    btn.innerHTML = `<div class="preset-name">${escapeHtml(p.name)}</div><div class="preset-sub">${escapeHtml(p.summary)}</div>`;
    btn.addEventListener("click", () => openPreset(p.id));
    container.appendChild(btn);
  }
}

// ---- Evaluation ----

function openPreset(presetId) {
  state.currentPresetId = presetId;
  closeCompletions();
  for (const card of document.querySelectorAll(".preset-card")) {
    card.classList.toggle("active", card.dataset.presetId === presetId);
  }
  const t0 = performance.now();
  const res = state.engine.evaluatePreset(presetId);
  const dt = performance.now() - t0;
  applyResult(res, dt, true, true);
}

function scheduleLiveEval(delayMs) {
  if (state.evalTimer) clearTimeout(state.evalTimer);
  el("editor-status").textContent = "Pending…";
  state.evalTimer = setTimeout(() => {
    state.evalTimer = null;
    evaluateEditorSource(false);
  }, delayMs);
}

function evaluateEditorSource(syncEditorText = false) {
  if (state.evalTimer) {
    clearTimeout(state.evalTimer);
    state.evalTimer = null;
  }
  const source = el("hxon-editor").value;
  const t0 = performance.now();
  const res = state.engine.evaluateSource(state.currentPresetId || "custom", source);
  const dt = performance.now() - t0;
  applyResult(res, dt, false, syncEditorText);
}

function applyControlEdit(ctrl, nextValue) {
  const raw = ctrl.unit === "mm" ? `${Math.round(nextValue)}mm` : `${Math.round(nextValue)}`;
  const source = state.snapshot ? state.snapshot.source : el("hxon-editor").value;
  const t0 = performance.now();
  const res = state.engine.setControl(state.currentPresetId || "custom", source, ctrl.blockId, ctrl.field, raw);
  const dt = performance.now() - t0;
  applyResult(res, dt, false, true);
}

function applyResult(res, elapsedMs, resetCamera, overwriteEditor = true) {
  const errBox = el("editor-error");
  if (!res || !res.ok) {
    errBox.hidden = false;
    errBox.textContent = (res && res.error) || "Evaluation failed";
    el("editor-status").textContent = "Error";
    return;
  }
  errBox.hidden = true;
  el("editor-status").textContent = `Evaluated in ${elapsedMs.toFixed(0)} ms`;
  el("eval-timing").textContent = `Wasm-GC: ${elapsedMs.toFixed(0)} ms · ${fmtNum(res.summary.grossAreaM2, 1)} m²`;

  state.snapshot = res;
  el("building-title").textContent = res.label;
  el("building-category").textContent = res.category;
  el("editor-path").textContent = res.sourcePath;
  if (overwriteEditor || el("hxon-editor").value !== res.source) {
    if (overwriteEditor) el("hxon-editor").value = res.source;
  }

  renderQuickControls(res.quickControls || []);
  showBuildingScene(resetCamera);

  // 2D drawings
  const drawings = res.drawings || [];
  if (state.activeSheetIndex >= drawings.length) state.activeSheetIndex = 0;
  renderDrawings(drawings);
  el("export-status").textContent = "";

  renderInspector(res);

  // Keep HXON diagnostics, hover, and #id symbol outline fresh
  if (res.kind !== "site") refreshAssist(false);
}

// ---- 3D Viewport & Sidebar ----

function showBuildingScene(resetCamera) {
  showScene(state.snapshot.scene, state.snapshot.storeys || [], null, resetCamera);
}

/** Replace the building in the 3D viewport with inspected IFC meshes until the next evaluation. */
function showIfcScene(scene, label) {
  switchStage("3d");
  showScene(scene, [], label, true);
}

function showScene(scene, storeys, ifcSceneLabel, resetCamera) {
  // Coming back from an IFC model, the camera still frames that model.
  const refit = resetCamera || (state.ifcSceneLabel != null && ifcSceneLabel == null);
  state.ifcSceneLabel = ifcSceneLabel;
  renderStoreyFilters(storeys);
  state.viewport.setStoreyFilter("all");
  state.viewport.setScene(scene, refit);
  updateSceneStats();
  el("selection-hud").hidden = true;
}

function updateSceneStats() {
  if (!state.snapshot || !state.viewport) return;
  if (state.ifcSceneLabel != null) {
    el("scene-stats").textContent = `IFC: ${state.ifcSceneLabel}`;
    return;
  }
  const counts = state.snapshot.scene.counts || {};
  const eng = state.snapshot.engineering;
  el("scene-stats").textContent =
    `${counts.boxes || 0} boxes · ${counts.meshes || 0} meshes · ${counts.pipes || 0} MEP · ${eng.framing.totalMembers} steel`;
}

function resolveBlockIdFrom3d(rawId) {
  if (!rawId) return null;
  const known = new Set((state.symbols || []).map((s) => s.id));
  const text = String(rawId).replace(/^#/, "");
  if (known.has(text)) return text;
  for (const part of text.split(":")) {
    if (known.has(part)) return part;
  }
  return null;
}

function onElementSelected(info) {
  const hud = el("selection-hud");
  if (!info) {
    hud.hidden = true;
    return;
  }
  const blockId = state.ifcSceneLabel == null ? resolveBlockIdFrom3d(info.id) : null;
  const sym = blockId ? state.symbols.find((s) => s.id === blockId) : null;
  hud.hidden = false;
  hud.innerHTML =
    `<div><strong>${escapeHtml(info.label)}</strong></div>` +
    `<div class="muted mono">${escapeHtml(info.id)} · layer=${escapeHtml(info.layer)} · kind=${escapeHtml(info.kind)} · storey=${escapeHtml(info.storey)}</div>` +
    (info.sizeMm ? `<div class="mono" style="margin-top:2px;color:#38bdf8">${escapeHtml(info.sizeMm)}</div>` : "") +
    (sym
      ? `<div class="selection-hud-actions"><button id="jump-to-hxon-btn" class="btn sm primary">Jump to HXON (#${escapeHtml(sym.id)} · L${sym.line})</button></div>`
      : "");
  const jumpBtn = el("jump-to-hxon-btn");
  if (jumpBtn && sym) {
    jumpBtn.addEventListener("click", () => jumpToLine(sym.line, 1));
  }
}

function focusSymbolIn3d(blockId) {
  switchStage("3d");
  if (state.ifcSceneLabel != null) showBuildingScene(true);
  const info = state.viewport ? state.viewport.selectByBlockId(blockId) : null;
  if (info) onElementSelected(info);
}

function renderStoreyFilters(storeys) {
  const wrap = el("storey-filters");
  wrap.innerHTML = "";
  const makePill = (id, label, active) => {
    const btn = document.createElement("button");
    btn.className = `btn ${active ? "active" : ""}`;
    btn.textContent = label;
    btn.addEventListener("click", () => {
      for (const b of wrap.querySelectorAll("button")) b.classList.remove("active");
      btn.classList.add("active");
      state.viewport.setStoreyFilter(id);
    });
    wrap.appendChild(btn);
  };
  makePill("all", "All Storeys", true);
  for (const s of storeys) {
    makePill(s.id, `${s.label} (${fmtNum(s.areaM2, 0)} m²)`, false);
  }
}

function renderQuickControls(controls) {
  const wrap = el("quick-controls");
  wrap.innerHTML = "";
  if (controls.length === 0) {
    wrap.innerHTML = `<div class="muted">Edit this building directly in the Live HXON Editor tab.</div>`;
    return;
  }
  for (const ctrl of controls) {
    const row = document.createElement("div");
    row.className = "control-row";
    row.innerHTML =
      `<div class="control-head"><span>${escapeHtml(ctrl.label)}</span>` +
      `<span class="control-val">${Math.round(ctrl.value)} ${escapeHtml(ctrl.unit)}</span></div>`;
    const input = document.createElement("input");
    input.type = "range";
    input.min = ctrl.min;
    input.max = ctrl.max;
    input.step = ctrl.step;
    input.value = ctrl.value;
    const valSpan = row.querySelector(".control-val");
    input.addEventListener("input", () => {
      valSpan.textContent = `${Math.round(Number(input.value))} ${ctrl.unit}`;
    });
    input.addEventListener("change", () => applyControlEdit(ctrl, Number(input.value)));
    row.appendChild(input);
    wrap.appendChild(row);
  }
}

// ---- Client-Side Downloads (Zero Server Round-Trip) ----

function downloadBundle() {
  if (!state.snapshot || !state.engine) return;
  const t0 = performance.now();
  const res = state.engine.exportBundle({
    ...currentDocument(),
    cncDialect: state.cncDialect || null,
    cncBores: Boolean(state.cncDialect && state.cncBores),
    cncHoldDown: state.cncHoldDown || "tabs",
  });
  const dt = performance.now() - t0;
  if (!res || !res.ok) {
    el("eval-timing").textContent = `Handover ZIP failed: ${(res && res.error) || "unknown error"}`;
    return;
  }
  const byteSize = triggerDownload(res.content, res.mimeType, res.filename, res.encoding || "base64");
  el("eval-timing").textContent = `Exported ${res.filename} (${res.fileCount} files · ${fmtKb(byteSize)} · ${dt.toFixed(0)} ms)`;
}

function downloadHxon() {
  if (!state.snapshot) return;
  triggerDownload(state.snapshot.source, "text/plain", `${state.snapshot.presetId || "building"}.hxon`);
}

function downloadIfc() {
  if (!state.snapshot || !state.engine) return;
  const t0 = performance.now();
  const res = state.engine.exportIfc(currentDocument());
  const dt = performance.now() - t0;
  if (!res || !res.ok) {
    el("eval-timing").textContent = `IFC4 export failed: ${(res && res.error) || "unknown error"}`;
    return;
  }
  const byteSize = triggerDownload(res.content, res.mimeType, res.filename, res.encoding || "utf-8");
  el("eval-timing").textContent = `Exported ${res.filename} (${fmtKb(byteSize)} · ${dt.toFixed(0)} ms)`;
}

init();
