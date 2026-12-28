import { loadAecEngine } from "./runtime.js";
import { AecViewport } from "./viewport.js";

const utf8Encoder = new TextEncoder();

const state = {
  engine: null,
  viewport: null,
  presets: [],
  currentPresetId: null,
  snapshot: null,
  activeStage: "3d",
  activeSheetIndex: 0,
  svgZoom: 1.0,
  autoEval: true,
  lastAssist: null,
  symbols: [],
  symbolFilter: "",
  completionOpen: false,
  completionItems: [],
  completionIndex: 0,
  assistTimer: null,
  evalTimer: null,
  lastIfcSource: null,
  lastIfcFileName: null,
  lastIfcReport: null,
};

const el = (id) => document.getElementById(id);

function fmtEur(v) {
  return `€${Math.round(v || 0).toLocaleString("en-US")}`;
}

function fmtNum(v, digits = 1) {
  return Number(v || 0).toFixed(digits);
}

function escapeHtml(s) {
  return String(s ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

/** 1-based line and 1-based Unicode code-point column from a textarea's UTF-16 selectionStart. */
function getCursorLineCol(text, utf16Offset) {
  const before = text.slice(0, Math.max(0, utf16Offset));
  const lines = before.split("\n");
  const line = lines.length;
  const currentLine = lines[lines.length - 1] || "";
  const column = Array.from(currentLine).length + 1;
  return { line, column };
}

/** Convert 1-based (line, code-point column) into a JS UTF-16 string offset. */
function lineColToUtf16(text, line, column = 1) {
  const targetLine = Math.max(1, line || 1);
  const targetCol = Math.max(1, column || 1);
  let curLine = 1;
  let i = 0;
  while (curLine < targetLine && i < text.length) {
    const nl = text.indexOf("\n", i);
    if (nl < 0) return text.length;
    i = nl + 1;
    curLine++;
  }
  const lineEnd = text.indexOf("\n", i);
  const lineText = lineEnd < 0 ? text.slice(i) : text.slice(i, lineEnd);
  let col = 1;
  let offset = i;
  for (const ch of lineText) {
    if (col >= targetCol) break;
    offset += ch.length;
    col++;
  }
  return offset;
}

/** Convert a UTF-8 byte offset (from HxonAssist) into a JS UTF-16 string index. */
function byteOffsetToUtf16(text, byteOffset) {
  if (byteOffset <= 0) return 0;
  let bytes = 0;
  let utf16 = 0;
  for (const ch of text) {
    const chBytes = utf8Encoder.encode(ch).length;
    if (bytes + chBytes > byteOffset) break;
    bytes += chBytes;
    utf16 += ch.length;
    if (bytes === byteOffset) break;
  }
  return utf16;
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

  // 2D SVG zoom & sheet exports (SVG + DXF R12 + PDF/A-2b)
  el("svg-zoom-in").addEventListener("click", () => setSvgZoom(state.svgZoom * 1.2));
  el("svg-zoom-out").addEventListener("click", () => setSvgZoom(state.svgZoom / 1.2));
  el("svg-zoom-reset").addEventListener("click", () => setSvgZoom(1.0));
  el("download-svg-btn").addEventListener("click", () => downloadActiveSheet("svg"));
  el("download-dxf-btn").addEventListener("click", () => downloadActiveSheet("dxf"));
  el("download-pdf-btn").addEventListener("click", () => downloadActiveSheet("pdf"));

  // HXON live editing & HxonAssist intelligence
  const editor = el("hxon-editor");
  el("apply-hxon-btn").addEventListener("click", () => evaluateEditorSource(true));
  el("assist-complete-btn").addEventListener("click", () => {
    editor.focus();
    refreshAssist(true);
  });
  el("auto-eval-toggle").addEventListener("change", (e) => {
    state.autoEval = e.target.checked;
  });
  el("symbol-filter").addEventListener("input", (e) => {
    state.symbolFilter = e.target.value.trim().toLowerCase();
    renderSymbolOutline();
  });
  el("editor-symbol-pill").addEventListener("click", () => {
    const sym = state.lastAssist && state.lastAssist.symbolAtCursor;
    if (!sym || !sym.id) return;
    focusSymbolIn3d(sym.id);
  });

  editor.addEventListener("input", () => {
    updateCursorChip();
    scheduleAssist(140, state.completionOpen);
    if (state.autoEval) scheduleLiveEval(450);
  });
  editor.addEventListener("click", () => {
    closeCompletions();
    updateCursorChip();
    scheduleAssist(80, false);
  });
  editor.addEventListener("keyup", (e) => {
    if (["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown"].includes(e.key)) {
      if (!state.completionOpen) {
        updateCursorChip();
        scheduleAssist(100, false);
      }
    }
  });
  editor.addEventListener("keydown", (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
      e.preventDefault();
      closeCompletions();
      evaluateEditorSource(true);
      return;
    }
    if ((e.ctrlKey || e.metaKey) && e.code === "Space") {
      e.preventDefault();
      refreshAssist(true);
      return;
    }
    if (state.completionOpen) {
      if (e.key === "ArrowDown") {
        e.preventDefault();
        moveCompletionSelection(1);
        return;
      }
      if (e.key === "ArrowUp") {
        e.preventDefault();
        moveCompletionSelection(-1);
        return;
      }
      if (e.key === "Enter" || e.key === "Tab") {
        e.preventDefault();
        acceptCompletion(state.completionIndex);
        return;
      }
      if (e.key === "Escape") {
        e.preventDefault();
        closeCompletions();
        return;
      }
    }
  });

  // Reset & Download Handover (.zip) / IFC4 / HXON
  el("reset-btn").addEventListener("click", () => {
    if (state.currentPresetId) openPreset(state.currentPresetId);
  });
  el("download-bundle-btn").addEventListener("click", downloadBundle);
  el("download-ifc-btn").addEventListener("click", downloadIfc);
  el("download-hxon-btn").addEventListener("click", downloadHxon);

  // Offline Wasm-GC Inspect IFC upload / drag-and-drop workflow
  const ifcFileInput = el("ifc-file-input");
  const ifcDropzone = el("ifc-dropzone");
  el("ifc-upload-btn").addEventListener("click", () => ifcFileInput.click());
  el("ifc-current-btn").addEventListener("click", inspectCurrentBuildingIfc);
  el("ifc-strict-toggle").addEventListener("change", () => {
    if (state.lastIfcSource != null) {
      runInspectIfc(state.lastIfcSource, state.lastIfcFileName || "model.ifc");
    }
  });
  ifcFileInput.addEventListener("change", async (e) => {
    const file = e.target.files && e.target.files[0];
    if (file) await loadIfcFile(file);
    ifcFileInput.value = "";
  });
  ifcDropzone.addEventListener("click", () => ifcFileInput.click());
  ifcDropzone.addEventListener("keydown", (e) => {
    if (e.key === "Enter" || e.key === " ") {
      e.preventDefault();
      ifcFileInput.click();
    }
  });
  ifcDropzone.addEventListener("dragover", (e) => {
    e.preventDefault();
    ifcDropzone.classList.add("dragover");
  });
  ifcDropzone.addEventListener("dragleave", () => {
    ifcDropzone.classList.remove("dragover");
  });
  ifcDropzone.addEventListener("drop", async (e) => {
    e.preventDefault();
    ifcDropzone.classList.remove("dragover");
    const file = e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0];
    if (file) await loadIfcFile(file);
  });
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

function scheduleAssist(delayMs, openPopup) {
  if (state.assistTimer) clearTimeout(state.assistTimer);
  state.assistTimer = setTimeout(() => {
    state.assistTimer = null;
    refreshAssist(openPopup);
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

  // Header status badges
  const verify = res.engineering.verification;
  const verifyBadge = el("status-verify");
  if (verify) {
    const passChecks = (verify.checks || []).filter((c) => c.status !== "fail").length;
    const totalChecks = (verify.checks || []).length;
    verifyBadge.textContent = verify.passed
      ? `Verify: PASS ${passChecks}/${totalChecks}`
      : `Verify: FAIL ${passChecks}/${totalChecks}`;
    verifyBadge.className = `badge btn-badge ${verify.passed ? "ok" : "err"}`;
  } else {
    verifyBadge.textContent = "Verify: —";
    verifyBadge.className = "badge btn-badge neutral";
  }

  const clashCount = res.engineering.clashes.count;
  const clashBadge = el("status-clashes");
  clashBadge.textContent = res.kind === "site"
    ? (clashCount === 0 ? "Site OK" : `${clashCount} Site Issue${clashCount === 1 ? "" : "s"}`)
    : (clashCount === 0 ? "0 Clashes" : `${clashCount} Clash${clashCount === 1 ? "" : "es"}`);
  clashBadge.className = `badge ${clashCount === 0 ? "ok" : "err"}`;

  const codes = res.engineering.codesPt;
  const codesBadge = el("status-codes");
  codesBadge.textContent = res.kind === "site"
    ? `Site: ${codes.passCount}/${codes.totalCount} Rules`
    : !codes.applicable && codes.totalCount === 0
    ? "PT Codes: N/A (Industrial)"
    : codes.failCount === 0
    ? `PT Codes: ${codes.passCount}/${codes.totalCount} Pass`
    : `PT Codes: ${codes.failCount} Fail`;
  codesBadge.className = `badge ${codes.failCount === 0 ? "ok" : "err"}`;

  const budget = res.engineering.budget;
  el("status-budget").textContent = `${fmtEur(budget.grandTotalIncVat)} inc. VAT`;

  // Storey / Building filter pills & quick controls
  renderStoreyFilters(res.storeys || []);
  renderQuickControls(res.quickControls || []);

  // 3D viewport
  state.viewport.setStoreyFilter("all");
  state.viewport.setScene(res.scene, resetCamera);
  updateSceneStats();
  el("selection-hud").hidden = true;

  // 2D drawings
  const drawings = res.drawings || [];
  if (state.activeSheetIndex >= drawings.length) state.activeSheetIndex = 0;
  renderDrawings(drawings);
  el("export-status").textContent = "";

  // Right inspector panels
  renderVerifyPanel(res);
  renderBudgetPanel(res);
  renderCodesPanel(res);
  renderMillworkPanel(res);
  renderEngineeringPanel(res);

  // Keep HXON diagnostics, hover, and #id symbol outline fresh
  if (res.kind !== "site") refreshAssist(false);
}

// ---- HxonAssist Language Intelligence ----

function updateCursorChip() {
  const editor = el("hxon-editor");
  const pos = getCursorLineCol(editor.value, editor.selectionStart || 0);
  el("editor-cursor").textContent = `Ln ${pos.line}, Col ${pos.column}`;
  return pos;
}

function refreshAssist(openPopup = false) {
  if (!state.engine) return;
  const editor = el("hxon-editor");
  const source = editor.value || (state.snapshot && state.snapshot.source) || "";
  if (!source) return;
  const pos = updateCursorChip();
  const res = state.engine.assist(state.currentPresetId || "custom", source, pos.line, pos.column);
  if (!res || !res.ok) return;

  state.lastAssist = res;
  state.symbols = res.symbols || [];
  renderHoverBar(res.hover, res.symbolAtCursor);
  renderDiagnostics(res.diagnostics || []);
  renderSymbolOutline();

  if (openPopup) {
    const items = res.completions || [];
    if (items.length > 0) {
      state.completionItems = items;
      state.completionIndex = 0;
      state.completionOpen = true;
      renderCompletionPopup();
    } else {
      closeCompletions();
    }
  } else if (state.completionOpen) {
    const items = res.completions || [];
    if (items.length > 0) {
      state.completionItems = items;
      state.completionIndex = Math.min(state.completionIndex, items.length - 1);
      renderCompletionPopup();
    } else {
      closeCompletions();
    }
  }
}

function renderHoverBar(hover, symbolAtCursor) {
  const bar = el("editor-hover");
  const pill = el("editor-symbol-pill");
  if (symbolAtCursor && symbolAtCursor.id) {
    pill.hidden = false;
    pill.textContent = `#${symbolAtCursor.id} · ${symbolAtCursor.kind}${symbolAtCursor.label ? " " + symbolAtCursor.label : ""} → 3D`;
  } else {
    pill.hidden = true;
  }

  if (!hover) {
    bar.innerHTML = `<span class="muted">Move cursor onto a field, block, or #id for schema docs · Ctrl+Space for completions.</span>`;
    return;
  }
  const summaryDoc = String(hover.doc || "")
    .replace(/```[a-z]*\n?/g, "")
    .replaceAll("```", "")
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => l.length > 0)
    .slice(0, 3)
    .join(" · ");
  bar.innerHTML =
    `<span class="hover-title">${escapeHtml(hover.title)}</span>` +
    (hover.detail ? `<span class="hover-detail">${escapeHtml(hover.detail)}</span>` : "") +
    (summaryDoc ? `<span class="hover-doc">${escapeHtml(summaryDoc)}</span>` : "");
}

function renderDiagnostics(diagnostics) {
  const countChip = el("editor-diag-count");
  const wrap = el("editor-diagnostics");
  countChip.textContent = String(diagnostics.length);
  wrap.innerHTML = "";
  if (diagnostics.length === 0) {
    wrap.innerHTML = `<div class="badge ok" style="justify-content:center">0 schema diagnostics</div>`;
    return;
  }
  for (const d of diagnostics) {
    const btn = document.createElement("button");
    btn.className = `diag-item ${d.severity === "warning" ? "warning" : "error"}`;
    btn.innerHTML =
      `<div class="diag-loc">Ln ${d.line}:${d.column} · ${escapeHtml(d.severity)}</div>` +
      `<div>${escapeHtml(d.message)}</div>`;
    btn.addEventListener("click", () => jumpToLine(d.line, d.column));
    wrap.appendChild(btn);
  }
}

function renderSymbolOutline() {
  const wrap = el("editor-symbols");
  const symbols = state.symbols || [];
  const activeId = state.lastAssist && state.lastAssist.symbolAtCursor ? state.lastAssist.symbolAtCursor.id : null;
  const q = state.symbolFilter;
  const filtered = q
    ? symbols.filter(
        (s) =>
          s.id.toLowerCase().includes(q) ||
          s.kind.toLowerCase().includes(q) ||
          (s.label || "").toLowerCase().includes(q)
      )
    : symbols;
  el("editor-symbol-count").textContent = String(filtered.length);
  wrap.innerHTML = "";
  if (filtered.length === 0) {
    wrap.innerHTML = `<div class="muted" style="padding:6px">No matching #id symbols.</div>`;
    return;
  }
  for (const sym of filtered) {
    const btn = document.createElement("button");
    btn.className = `symbol-item ${sym.id === activeId ? "active" : ""}`;
    const indent = Math.min(4, sym.depth || 0) * 10;
    btn.style.paddingLeft = `${6 + indent}px`;
    btn.innerHTML =
      `<span class="symbol-main">` +
      `<span class="symbol-id">#${escapeHtml(sym.id)}</span>` +
      `<span class="symbol-kind">${escapeHtml(sym.kind)}</span>` +
      `${escapeHtml(sym.label || "")}</span>` +
      `<span class="symbol-line">L${sym.line}</span>`;
    btn.addEventListener("click", () => {
      jumpToLine(sym.line, 1);
      if (state.viewport) state.viewport.selectByBlockId(sym.id);
    });
    wrap.appendChild(btn);
  }
}

function renderCompletionPopup() {
  const popup = el("completion-popup");
  const list = el("completion-list");
  if (!state.completionOpen || state.completionItems.length === 0) {
    popup.hidden = true;
    return;
  }
  popup.hidden = false;
  el("completion-title").textContent = `Schema Completions (${state.completionItems.length})`;
  list.innerHTML = "";
  state.completionItems.forEach((item, idx) => {
    const btn = document.createElement("button");
    btn.className = `completion-item ${idx === state.completionIndex ? "active" : ""}`;
    btn.innerHTML =
      `<span class="completion-left">` +
      `<span class="completion-kind ${escapeHtml(item.kind)}">${escapeHtml(item.kind)}</span>` +
      `<span class="mono">${escapeHtml(item.label)}</span>` +
      `</span>` +
      (item.detail ? `<span class="completion-detail">${escapeHtml(item.detail)}</span>` : "");
    btn.addEventListener("mousedown", (e) => {
      e.preventDefault();
      acceptCompletion(idx);
    });
    list.appendChild(btn);
  });
  const active = list.children[state.completionIndex];
  if (active) active.scrollIntoView({ block: "nearest" });
}

function moveCompletionSelection(delta) {
  const len = state.completionItems.length;
  if (len === 0) return;
  state.completionIndex = (state.completionIndex + delta + len) % len;
  renderCompletionPopup();
}

function closeCompletions() {
  state.completionOpen = false;
  state.completionItems = [];
  state.completionIndex = 0;
  const popup = el("completion-popup");
  if (popup) popup.hidden = true;
}

function acceptCompletion(index) {
  const item = state.completionItems[index];
  if (!item) return;
  const editor = el("hxon-editor");
  const text = editor.value;
  const start = byteOffsetToUtf16(text, item.replaceStart);
  const end = byteOffsetToUtf16(text, item.replaceEnd);
  const nextText = text.slice(0, start) + item.insertText + text.slice(end);
  const nextCursor = start + item.insertText.length;
  editor.value = nextText;
  editor.focus();
  editor.setSelectionRange(nextCursor, nextCursor);
  closeCompletions();
  updateCursorChip();
  scheduleAssist(80, false);
  if (state.autoEval) scheduleLiveEval(400);
}

function jumpToLine(line, column = 1) {
  if (state.activeStage !== "hxon") switchStage("hxon");
  const editor = el("hxon-editor");
  const text = editor.value;
  const start = lineColToUtf16(text, line, column);
  const lineEndIdx = text.indexOf("\n", start);
  const end = lineEndIdx < 0 ? text.length : lineEndIdx;
  editor.focus();
  editor.setSelectionRange(start, column > 1 ? start : end);
  // Scroll textarea smoothly to bring target line into view.
  const lineHeight = 18;
  editor.scrollTop = Math.max(0, (line - 6) * lineHeight);
  updateCursorChip();
  refreshAssist(false);
}

function focusSymbolIn3d(blockId) {
  switchStage("3d");
  const info = state.viewport ? state.viewport.selectByBlockId(blockId) : null;
  if (info) onElementSelected(info);
}

// ---- 3D Viewport & Inspector ----

function updateSceneStats() {
  if (!state.snapshot || !state.viewport) return;
  const counts = state.snapshot.scene.counts || {};
  const eng = state.snapshot.engineering;
  el("scene-stats").textContent =
    `${counts.boxes || 0} boxes · ${counts.meshes || 0} meshes · ${counts.pipes || 0} MEP · ${eng.framing.totalMembers} steel`;
}

function onElementSelected(info) {
  const hud = el("selection-hud");
  if (!info) {
    hud.hidden = true;
    return;
  }
  const blockId = resolveBlockIdFrom3d(info.id);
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

function renderDrawings(drawings) {
  el("drawings-count").textContent = `(${drawings.length})`;
  const tabs = el("sheet-tabs");
  tabs.innerHTML = "";
  drawings.forEach((d, idx) => {
    const btn = document.createElement("button");
    btn.className = `btn ${idx === state.activeSheetIndex ? "active" : ""}`;
    btn.textContent = `${d.number} · ${d.title}`;
    btn.addEventListener("click", () => {
      state.activeSheetIndex = idx;
      for (const b of tabs.querySelectorAll("button")) b.classList.remove("active");
      btn.classList.add("active");
      showActiveSvg();
    });
    tabs.appendChild(btn);
  });
  showActiveSvg();
}

function setSvgZoom(z) {
  state.svgZoom = Math.max(0.4, Math.min(3.0, z));
  const paper = el("svg-stage").querySelector(".svg-paper");
  if (paper) paper.style.transform = `scale(${state.svgZoom.toFixed(2)})`;
}

function showActiveSvg() {
  const stage = el("svg-stage");
  const drawings = (state.snapshot && state.snapshot.drawings) || [];
  const active = drawings[state.activeSheetIndex];
  if (!active) {
    stage.innerHTML = `<div class="muted">No drawings generated.</div>`;
    return;
  }
  stage.innerHTML = `<div class="svg-paper" style="transform: scale(${state.svgZoom.toFixed(2)})">${active.svg}</div>`;
}

function renderBudgetPanel(res) {
  const b = res.engineering.budget;
  const q = b.quantities;
  const acc = b.account;
  const rateHtml = b.hasRateSheet
    ? `<div class="kpi-grid">
        <div class="kpi-card">
          <div class="kpi-label">Team Assembled (inc. VAT)</div>
          <div class="kpi-value">${fmtEur(b.teamTotalIncVat)}</div>
          <div class="kpi-sub">Residential LGS rate sheet</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-label">Hired Crew (inc. VAT)</div>
          <div class="kpi-value">${fmtEur(b.hiredTotalIncVat)}</div>
          <div class="kpi-sub">Turnkey assembly option</div>
        </div>
      </div>`
    : "";

  const catRows = (b.categories || [])
    .map(
      (c) => `<tr>
        <td>${escapeHtml(c.title)}</td>
        <td class="num">${fmtEur(c.materialsExVat)}</td>
        <td class="num">${fmtEur(c.labourExVat)}</td>
        <td class="num"><strong>${fmtEur(c.totalIncVat)}</strong></td>
      </tr>`
    )
    .join("");

  el("tab-budget").innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">BuildingBudget (inc. VAT)</div>
        <div class="kpi-value">${fmtEur(b.grandTotalIncVat)}</div>
        <div class="kpi-sub">${fmtEur(b.eurPerM2)}/m² · ${fmtNum(q.floorAreaM2, 1)} m²</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Quantity Account</div>
        <div class="kpi-value" style="color:${acc.verified && acc.unresolvedCount === 0 ? "#86efac" : "#fca5a5"}">
          ${acc.totalItems} items
        </div>
        <div class="kpi-sub">${acc.unresolvedCount} unresolved · ${acc.verified ? "verified" : "unverified"}</div>
      </div>
    </div>
    ${rateHtml}
    <div class="card">
      <div class="card-title">Chapter Breakdown</div>
      <table class="data-table">
        <thead><tr><th>Chapter</th><th class="num">Mat. ex</th><th class="num">Lab. ex</th><th class="num">Inc. VAT</th></tr></thead>
        <tbody>${catRows}</tbody>
      </table>
    </div>
    <div class="card">
      <div class="card-title">Reconciled Quantities</div>
      <table class="data-table">
        <tbody>
          <tr><td>Structural steel</td><td class="num">${fmtNum(q.totalSteelKg, 1)} kg</td></tr>
          <tr><td>Concrete (raft/slabs)</td><td class="num">${fmtNum(q.totalConcreteM3, 2)} m³</td></tr>
          <tr><td>Roof area</td><td class="num">${fmtNum(q.totalRoofAreaM2, 1)} m²</td></tr>
          <tr><td>Exterior cladding</td><td class="num">${fmtNum(q.totalWallCladdingM2, 1)} m²</td></tr>
          <tr><td>Floor finishes</td><td class="num">${fmtNum(q.totalFloorFinishM2, 1)} m²</td></tr>
          <tr><td>Doors &amp; windows</td><td class="num">${q.totalOpenings} units</td></tr>
        </tbody>
      </table>
    </div>
  `;
}

function renderCodesPanel(res) {
  const c = res.engineering.codesPt;
  el("codes-count").textContent = `(${c.passCount}/${c.totalCount})`;
  const itemsHtml = (c.items || [])
    .map((r) => {
      const cls = r.status === "NÃO CUMPRE" ? "fail" : r.status === "A VERIFICAR" ? "review" : "pass";
      const badgeCls = cls === "fail" ? "err" : cls === "review" ? "warn" : "ok";
      return `<div class="rule-item ${cls}">
        <div class="rule-head">
          <span>${escapeHtml(r.rule)} — ${escapeHtml(r.subject)}</span>
          <span class="badge ${badgeCls}">${escapeHtml(r.status)}</span>
        </div>
        <div class="rule-meta">Found: <strong>${escapeHtml(r.found)}</strong> · Required: ${escapeHtml(r.required)}</div>
        <div class="rule-meta">${escapeHtml(r.law)} · art. ${escapeHtml(r.article)}</div>
      </div>`;
    })
    .join("");

  el("tab-codes").innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Pass / Review / Fail</div>
        <div class="kpi-value">${c.passCount} / ${c.reviewCount} / ${c.failCount}</div>
        <div class="kpi-sub">Scope: ${escapeHtml(c.scope)}</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Total Checks</div>
        <div class="kpi-value">${c.totalCount}</div>
        <div class="kpi-sub">codes-pt (RGEU / RTIEBT / ITED)</div>
      </div>
    </div>
    ${itemsHtml}
  `;
}

function renderEngineeringPanel(res) {
  const f = res.engineering.framing;
  const cl = res.engineering.clashes;
  const s = res.summary;
  const clashHtml =
    cl.count === 0
      ? `<div class="badge ok">0 MEP / Framing clashes detected</div>`
      : cl.items
          .map(
            (x) =>
              `<div class="rule-item fail"><div class="rule-head"><span>${escapeHtml(x.run)} #${x.segment}</span>` +
              `<span class="mono">${fmtNum(x.overlapMm, 1)} mm</span></div><div class="rule-meta">Clashes with ${escapeHtml(x.other)}</div></div>`
          )
          .join("");

  el("tab-engineering").innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Steel Members</div>
        <div class="kpi-value">${f.totalMembers}</div>
        <div class="kpi-sub">${f.shopMembers} shop · ${f.roofMembers} roof</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Total Steel Mass</div>
        <div class="kpi-value">${fmtNum(f.totalKg, 1)} kg</div>
        <div class="kpi-sub">${fmtNum(f.shopKg, 1)} shop · ${fmtNum(f.roofKg, 1)} roof</div>
      </div>
    </div>
    <div class="card">
      <div class="card-title">Resolved Framing Hosts</div>
      <table class="data-table">
        <tbody>
          <tr><td>Framed wall hosts</td><td class="num">${f.wallHosts}</td></tr>
          <tr><td>Framed floor / ceiling hosts</td><td class="num">${f.floorHosts}</td></tr>
          <tr><td>Framed roof hosts (cassettes / general)</td><td class="num">${f.cassetteHosts} / ${f.generalRoofHosts}</td></tr>
          <tr><td>Connection audit errors / warnings</td><td class="num">${f.connectionErrors} / ${f.connectionWarnings}</td></tr>
          <tr><td>MEP routed segments</td><td class="num">${s.serviceSegmentCount}</td></tr>
          <tr><td>Gross / usable floor area</td><td class="num">${fmtNum(s.grossAreaM2, 1)} / ${fmtNum(s.usableAreaM2, 1)} m²</td></tr>
        </tbody>
      </table>
    </div>
    <div class="card">
      <div class="card-title">ServiceReview Clash Check</div>
      ${clashHtml}
    </div>
  `;
}

// ---- Client-Side Downloads (Zero Server Round-Trip) ----

function triggerDownload(content, mimeType, filename, encoding = "utf-8") {
  let blob;
  if (encoding === "base64") {
    const raw = atob(content);
    const bytes = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
    blob = new Blob([bytes], { type: mimeType });
  } else {
    blob = new Blob([content], { type: `${mimeType};charset=utf-8` });
  }
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = filename;
  a.click();
  URL.revokeObjectURL(a.href);
  return blob.size;
}

function switchInspectorTab(target) {
  for (const b of document.querySelectorAll(".tab-btn")) {
    b.classList.toggle("active", b.dataset.tab === target);
  }
  el("tab-verify").hidden = target !== "verify";
  el("tab-budget").hidden = target !== "budget";
  el("tab-codes").hidden = target !== "codes";
  el("tab-millwork").hidden = target !== "millwork";
  el("tab-engineering").hidden = target !== "engineering";
}

function renderVerifyPanel(res) {
  const v = res.engineering.verification;
  const wrap = el("tab-verify");
  if (!v) {
    wrap.innerHTML = `<div class="muted">No verification report available.</div>`;
    return;
  }
  const m = v.metrics || {};
  const checksHtml = (v.checks || [])
    .map((c) => {
      const badgeCls =
        c.status === "fail" ? "err" : c.status === "warn" ? "warn" : c.status === "skip" ? "skip" : "ok";
      const issuesHtml = (c.issues || []).length
        ? `<ul class="verify-issue-list">${c.issues
            .map((line) => `<li class="${line.startsWith("error:") ? "err" : "warn"}">${escapeHtml(line)}</li>`)
            .join("")}</ul>`
        : `<div style="margin-top:6px">No findings.</div>`;
      const openAttr = c.status === "fail" || c.status === "warn" ? " open" : "";
      return `<details class="verify-details"${openAttr}>
        <summary>
          <span>${escapeHtml(c.name)}</span>
          <span class="badge ${badgeCls}">${escapeHtml(String(c.status).toUpperCase())}</span>
        </summary>
        <div class="verify-details-body">
          <div style="margin-top:6px;color:var(--text)">${escapeHtml(c.summary)}</div>
          ${issuesHtml}
        </div>
      </details>`;
    })
    .join("");

  const siteHtml =
    res.kind === "site" && res.site
      ? `<div class="card">
          <div class="card-title">Site Masterplan Summary</div>
          <table class="data-table">
            <tbody>
              <tr><td>Placed buildings</td><td class="num">${res.site.buildingCount}</td></tr>
              <tr><td>Plot area</td><td class="num">${res.site.plotAreaM2 != null ? fmtNum(res.site.plotAreaM2, 0) + " m²" : "n/a"}</td></tr>
              <tr><td>Coverage / FAR</td><td class="num">${res.site.coveragePercent != null ? fmtNum(res.site.coveragePercent, 1) + "%" : "n/a"} / ${res.site.floorAreaRatio != null ? fmtNum(res.site.floorAreaRatio, 2) : "n/a"}</td></tr>
              <tr><td>Earthworks (cut / fill)</td><td class="num">${fmtNum(res.site.earthworks.excavationM3, 1)} / ${fmtNum(res.site.earthworks.fillM3, 1)} m³</td></tr>
              <tr><td>Truck access routes</td><td class="num">${(res.site.accessChecks || []).filter((a) => a.compliant).length}/${(res.site.accessChecks || []).length} clear</td></tr>
            </tbody>
          </table>
        </div>`
      : "";

  wrap.innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Engineering Gate</div>
        <div class="kpi-value" style="color:${v.passed ? "#86efac" : "#fca5a5"}">${v.passed ? "PASS" : "FAIL"}</div>
        <div class="kpi-sub">${escapeHtml(v.summary)}</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Measured Totals</div>
        <div class="kpi-value">${fmtNum(m.floorAreaM2, 1)} m²</div>
        <div class="kpi-sub">${fmtNum(m.steelKg, 0)} kg steel · ${m.millworkSheets || 0} MW sheets</div>
      </div>
    </div>
    ${siteHtml}
    ${checksHtml}
  `;
}

function renderMillworkPanel(res) {
  const mw = res.engineering.millwork;
  const chip = el("millwork-count");
  const wrap = el("tab-millwork");
  if (!mw || !mw.hasMillwork) {
    chip.textContent = "(0)";
    wrap.innerHTML = `<div class="card"><div class="muted">${escapeHtml((mw && mw.summary) || "No millwork units in this model.")}</div></div>`;
    return;
  }
  chip.textContent = `(${mw.sheetCount})`;
  const hwRows = (mw.hardware || [])
    .map(
      (item) => `<tr>
        <td>${escapeHtml(item.label)}</td>
        <td class="num">${item.quantity} ${escapeHtml(item.unit)}</td>
      </tr>`
    )
    .join("");
  const issueHtml = (mw.mepIssues || []).length
    ? (mw.mepIssues || [])
        .map(
          (i) => `<div class="rule-item ${i.severity === "error" ? "fail" : "review"}">
            <div class="rule-head"><span>${escapeHtml(i.code)}</span><span class="badge ${i.severity === "error" ? "err" : "warn"}">${escapeHtml(i.severity)}</span></div>
            <div class="rule-meta">${escapeHtml(i.message)}</div>
          </div>`
        )
        .join("")
    : `<div class="badge ok">0 millwork MEP clearance issues</div>`;

  const actionsHtml =
    res.kind === "site"
      ? `<div class="muted" style="margin-top:8px">Open an individual building preset to download CNC cut lists and DXFs.</div>`
      : `<div class="mw-file-grid">
          <button id="mw-export-all-btn" class="btn primary sm">Load &amp; Download Cut List + DXFs</button>
        </div>
        <div id="mw-files-list" class="mw-file-grid"></div>`;

  wrap.innerHTML = `
    <div class="kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Units / Panels</div>
        <div class="kpi-value">${mw.unitCount} / ${mw.panelCount}</div>
        <div class="kpi-sub">${fmtNum(mw.totalEdgeBandingM, 1)} m edge banding</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Nested CNC Sheets</div>
        <div class="kpi-value">${mw.sheetCount}</div>
        <div class="kpi-sub">${fmtNum(mw.utilizationPercent, 1)}% utilization</div>
      </div>
    </div>
    <div class="card">
      <div class="card-title">MEP Clearance Audit</div>
      ${issueHtml}
      ${actionsHtml}
    </div>
    ${
      hwRows
        ? `<div class="card">
            <div class="card-title">Hardware BOM</div>
            <table class="data-table"><tbody>${hwRows}</tbody></table>
          </div>`
        : ""
    }
  `;

  const btn = el("mw-export-all-btn");
  if (btn) {
    btn.addEventListener("click", () => loadAndRenderMillworkFiles());
  }
}

function loadAndRenderMillworkFiles() {
  if (!state.snapshot || !state.engine) return;
  const t0 = performance.now();
  const res = state.engine.exportMillwork({
    presetId: state.currentPresetId || "custom",
    source: state.snapshot.source,
  });
  const dt = performance.now() - t0;
  const list = el("mw-files-list");
  if (!list) return;
  if (!res || !res.ok) {
    list.innerHTML = `<span class="muted">Millwork export failed: ${escapeHtml((res && res.error) || "unknown error")}</span>`;
    return;
  }
  list.innerHTML = "";
  for (const f of res.files || []) {
    const b = document.createElement("button");
    b.className = "btn sm";
    b.textContent = f.name;
    b.addEventListener("click", () => {
      triggerDownload(f.content, f.mimeType, f.name, f.encoding || "utf-8");
    });
    list.appendChild(b);
  }
  el("eval-timing").textContent = `Prepared ${(res.files || []).length} millwork files (${dt.toFixed(0)} ms)`;
}

function downloadBundle() {
  if (!state.snapshot || !state.engine) return;
  const t0 = performance.now();
  const res = state.engine.exportBundle({
    presetId: state.currentPresetId || "custom",
    source: state.snapshot.source,
  });
  const dt = performance.now() - t0;
  if (!res || !res.ok) {
    el("eval-timing").textContent = `Handover ZIP failed: ${(res && res.error) || "unknown error"}`;
    return;
  }
  const byteSize = triggerDownload(res.content, res.mimeType, res.filename, res.encoding || "base64");
  const kb = (byteSize / 1024).toFixed(1);
  el("eval-timing").textContent = `Exported ${res.filename} (${res.fileCount} files · ${kb} KB · ${dt.toFixed(0)} ms)`;
}

function downloadHxon() {
  if (!state.snapshot) return;
  triggerDownload(state.snapshot.source, "text/plain", `${state.snapshot.presetId || "building"}.hxon`);
}

function downloadIfc() {
  if (!state.snapshot || !state.engine) return;
  const t0 = performance.now();
  const res = state.engine.exportIfc({
    presetId: state.currentPresetId || "custom",
    source: state.snapshot.source,
  });
  const dt = performance.now() - t0;
  if (!res || !res.ok) {
    el("eval-timing").textContent = `IFC4 export failed: ${(res && res.error) || "unknown error"}`;
    return;
  }
  const byteSize = triggerDownload(res.content, res.mimeType, res.filename, res.encoding || "utf-8");
  const kb = (byteSize / 1024).toFixed(1);
  el("eval-timing").textContent = `Exported ${res.filename} (${kb} KB · ${dt.toFixed(0)} ms)`;
}

function downloadActiveSheet(format) {
  const drawings = (state.snapshot && state.snapshot.drawings) || [];
  const active = drawings[state.activeSheetIndex];
  const statusEl = el("export-status");
  if (!active || !state.engine) return;
  const t0 = performance.now();
  const res = state.engine.exportSheet({
    presetId: state.currentPresetId || "custom",
    source: state.snapshot.source,
    sheetId: active.id,
    sheetNumber: active.number,
    format,
  });
  const dt = performance.now() - t0;
  if (!res || !res.ok) {
    statusEl.textContent = `Export failed: ${(res && res.error) || "unknown error"}`;
    return;
  }
  const byteSize = triggerDownload(res.content, res.mimeType, res.filename, res.encoding || "utf-8");
  const kb = (byteSize / 1024).toFixed(1);
  statusEl.textContent = `Exported ${res.filename} (${kb} KB · ${dt.toFixed(0)} ms)`;
}

// ---- Offline Wasm-GC Inspect IFC Workflow ----

async function loadIfcFile(file) {
  try {
    const text = await file.text();
    runInspectIfc(text, file.name || "model.ifc");
  } catch (err) {
    el("ifc-status").textContent = `Read failed: ${err.message}`;
  }
}

function inspectCurrentBuildingIfc() {
  if (!state.snapshot || !state.engine) return;
  if (state.snapshot.kind === "site") {
    el("ifc-status").textContent = "Select a single building preset to export and inspect IFC4.";
    return;
  }
  const t0 = performance.now();
  const exported = state.engine.exportIfc({
    presetId: state.currentPresetId || "custom",
    source: state.snapshot.source,
  });
  if (!exported || !exported.ok) {
    el("ifc-status").textContent = `IFC4 export failed: ${(exported && exported.error) || "unknown error"}`;
    return;
  }
  const exportMs = performance.now() - t0;
  runInspectIfc(exported.content, exported.filename, exportMs);
}

function runInspectIfc(sourceText, fileName, exportMs = 0) {
  if (!state.engine) return;
  state.lastIfcSource = sourceText;
  state.lastIfcFileName = fileName;
  const strictWarnings = Boolean(el("ifc-strict-toggle").checked);
  const t0 = performance.now();
  const res = state.engine.inspectIfc({ source: sourceText, fileName, strictWarnings });
  const parseMs = performance.now() - t0;
  state.lastIfcReport = res;
  const timing = exportMs > 0
    ? `export ${exportMs.toFixed(0)} ms + inspect ${parseMs.toFixed(0)} ms`
    : `inspected in ${parseMs.toFixed(0)} ms`;
  el("ifc-status").textContent = `${fileName} · ${res.ok ? "PASS" : "FAIL"} · ${timing}`;
  renderIfcReport(res);
}

function renderIfcReport(res) {
  const wrap = el("ifc-report");
  if (!res) {
    wrap.innerHTML = "";
    return;
  }
  const statusColor = res.ok ? "#86efac" : "#fca5a5";
  const schemaLabel = res.schema || "missing";
  const spatialNodes = [];
  if (res.project) {
    spatialNodes.push({ kind: "Project", name: res.project.name || "(unnamed)", meta: `#${res.project.entityId}`, depth: 0 });
  }
  for (const s of res.sites || []) {
    spatialNodes.push({ kind: "Site", name: s.name || "(unnamed)", meta: `#${s.entityId}`, depth: 1 });
  }
  for (const b of res.buildings || []) {
    spatialNodes.push({ kind: "Building", name: b.name || "(unnamed)", meta: `#${b.entityId}`, depth: 2 });
  }
  for (const st of res.storeys || []) {
    const elev = st.elevation != null ? `${fmtNum(st.elevation, 2)} m · ` : "";
    spatialNodes.push({
      kind: "Storey",
      name: st.name || "(unnamed)",
      meta: `${elev}${st.elementCount} el · #${st.entityId}`,
      depth: 3,
    });
  }
  const treeHtml = spatialNodes.length
    ? `<ul class="ifc-tree">${spatialNodes
        .map(
          (n) => `<li class="ifc-tree-node" style="margin-left:${n.depth * 14}px">
            <span><span class="ifc-tree-kind">${escapeHtml(n.kind)}</span>${escapeHtml(n.name)}</span>
            <span class="mono muted">${escapeHtml(n.meta)}</span>
          </li>`
        )
        .join("")}</ul>`
    : `<div class="muted">No spatial hierarchy entities found.</div>`;

  const countsRows = (res.elementCounts || [])
    .map((c) => `<tr><td class="mono">${escapeHtml(c.entityType)}</td><td class="num">${c.count}</td></tr>`)
    .join("");
  const countsHtml = countsRows
    ? `<table class="data-table"><thead><tr><th>IFC Entity Type</th><th class="num">Count</th></tr></thead><tbody>${countsRows}</tbody></table>`
    : `<div class="muted">No building elements found.</div>`;

  const diags = res.diagnostics || [];
  const diagsHtml = diags.length
    ? diags
        .map((d) => {
          const isWarn = d.severity === "warning";
          const ref = d.entityId != null ? ` · #${d.entityId}` : "";
          return `<div class="rule-item ${isWarn ? "review" : "fail"}">
            <div class="rule-head">
              <span class="mono">${escapeHtml(d.kind)}${escapeHtml(ref)}</span>
              <span class="badge ${isWarn ? "warn" : "err"}">${escapeHtml(d.severity)}</span>
            </div>
            <div class="rule-meta">${escapeHtml(d.message)}</div>
          </div>`;
        })
        .join("")
    : `<div class="badge ok">0 errors · 0 warnings</div>`;

  wrap.innerHTML = `
    <div class="ifc-kpi-grid">
      <div class="kpi-card">
        <div class="kpi-label">Validation</div>
        <div class="kpi-value" style="color:${statusColor}">${res.ok ? "PASS" : "FAIL"}</div>
        <div class="kpi-sub">${res.errorCount} error(s) · ${res.warningCount} warning(s)</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Schema / Entities</div>
        <div class="kpi-value">${escapeHtml(schemaLabel)}</div>
        <div class="kpi-sub">${res.entityCount} STEP entities</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Spatial Hierarchy</div>
        <div class="kpi-value">${(res.storeys || []).length} storey${(res.storeys || []).length === 1 ? "" : "s"}</div>
        <div class="kpi-sub">${(res.sites || []).length} site · ${(res.buildings || []).length} building</div>
      </div>
      <div class="kpi-card">
        <div class="kpi-label">Elements &amp; Metadata</div>
        <div class="kpi-value">${res.elementCount}</div>
        <div class="kpi-sub">${res.propertySetCount} PSet · ${res.quantitySetCount} Qto</div>
      </div>
    </div>
    <div class="card">
      <div class="card-title">STEP Header</div>
      <table class="data-table">
        <tbody>
          <tr><td>File name</td><td class="mono">${escapeHtml(res.fileName || "n/a")}</td></tr>
          <tr><td>Timestamp</td><td class="mono">${escapeHtml(res.timestamp || "n/a")}</td></tr>
          <tr><td>Author</td><td>${escapeHtml(res.author || "n/a")}</td></tr>
          <tr><td>Organization</td><td>${escapeHtml(res.organization || "n/a")}</td></tr>
          <tr><td>Originating system</td><td>${escapeHtml(res.originatingSystem || "n/a")}</td></tr>
        </tbody>
      </table>
    </div>
    <div class="ifc-grid">
      <div class="card">
        <div class="card-title">Spatial Tree</div>
        ${treeHtml}
      </div>
      <div class="card">
        <div class="card-title">Element Counts</div>
        ${countsHtml}
      </div>
    </div>
    <div class="card">
      <div class="card-title">Validation Diagnostics (${diags.length})</div>
      ${diagsHtml}
    </div>
  `;
}

init();
