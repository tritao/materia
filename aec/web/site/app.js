import { loadAecEngine } from "./runtime.js";
import { AecViewport } from "./viewport.js";

const state = {
  engine: null,
  viewport: null,
  presets: [],
  currentPresetId: null,
  snapshot: null,
  activeStage: "3d",
  activeSheetIndex: 0,
  svgZoom: 1.0,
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

function bindUiEvents() {
  // Stage tabs (3D / 2D / HXON)
  for (const btn of document.querySelectorAll(".stage-tab")) {
    btn.addEventListener("click", () => {
      const target = btn.dataset.stage;
      state.activeStage = target;
      for (const b of document.querySelectorAll(".stage-tab")) {
        b.classList.toggle("active", b.dataset.stage === target);
      }
      el("stage-3d").hidden = target !== "3d";
      el("stage-2d").hidden = target !== "2d";
      el("stage-hxon").hidden = target !== "hxon";
      if (target === "3d") state.viewport.resize();
    });
  }

  // Right inspector tabs (Budget / PT Codes / Framing & MEP)
  for (const btn of document.querySelectorAll(".tab-btn")) {
    btn.addEventListener("click", () => {
      const target = btn.dataset.tab;
      for (const b of document.querySelectorAll(".tab-btn")) {
        b.classList.toggle("active", b.dataset.tab === target);
      }
      el("tab-budget").hidden = target !== "budget";
      el("tab-codes").hidden = target !== "codes";
      el("tab-engineering").hidden = target !== "engineering";
    });
  }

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

  // 2D SVG zoom & download
  el("svg-zoom-in").addEventListener("click", () => setSvgZoom(state.svgZoom * 1.2));
  el("svg-zoom-out").addEventListener("click", () => setSvgZoom(state.svgZoom / 1.2));
  el("svg-zoom-reset").addEventListener("click", () => setSvgZoom(1.0));
  el("download-svg-btn").addEventListener("click", downloadActiveSvg);

  // HXON live edit
  el("apply-hxon-btn").addEventListener("click", evaluateEditorSource);
  el("hxon-editor").addEventListener("keydown", (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key === "Enter") {
      e.preventDefault();
      evaluateEditorSource();
    }
  });

  // Reset & Download HXON
  el("reset-btn").addEventListener("click", () => {
    if (state.currentPresetId) openPreset(state.currentPresetId);
  });
  el("download-hxon-btn").addEventListener("click", downloadHxon);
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
  for (const card of document.querySelectorAll(".preset-card")) {
    card.classList.toggle("active", card.dataset.presetId === presetId);
  }
  const t0 = performance.now();
  const res = state.engine.evaluatePreset(presetId);
  const dt = performance.now() - t0;
  applyResult(res, dt, true);
}

function evaluateEditorSource() {
  const source = el("hxon-editor").value;
  const t0 = performance.now();
  const res = state.engine.evaluateSource(state.currentPresetId || "custom", source);
  const dt = performance.now() - t0;
  applyResult(res, dt, false);
}

function applyControlEdit(ctrl, nextValue) {
  const raw = ctrl.unit === "mm" ? `${Math.round(nextValue)}mm` : `${Math.round(nextValue)}`;
  const source = state.snapshot ? state.snapshot.source : el("hxon-editor").value;
  const t0 = performance.now();
  const res = state.engine.setControl(state.currentPresetId || "custom", source, ctrl.blockId, ctrl.field, raw);
  const dt = performance.now() - t0;
  applyResult(res, dt, false);
}

function applyResult(res, elapsedMs, resetCamera) {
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
  el("hxon-editor").value = res.source;

  // Header status badges
  const clashCount = res.engineering.clashes.count;
  const clashBadge = el("status-clashes");
  clashBadge.textContent = clashCount === 0 ? "0 Clashes" : `${clashCount} Clash${clashCount === 1 ? "" : "es"}`;
  clashBadge.className = `badge ${clashCount === 0 ? "ok" : "err"}`;

  const codes = res.engineering.codesPt;
  const codesBadge = el("status-codes");
  codesBadge.textContent = !codes.applicable && codes.totalCount === 0
    ? "PT Codes: N/A (Industrial)"
    : codes.failCount === 0
    ? `PT Codes: ${codes.passCount}/${codes.totalCount} Pass`
    : `PT Codes: ${codes.failCount} Fail`;
  codesBadge.className = `badge ${codes.failCount === 0 ? "ok" : "err"}`;

  const budget = res.engineering.budget;
  el("status-budget").textContent = `${fmtEur(budget.grandTotalIncVat)} inc. VAT`;

  // Storey filter pills
  renderStoreyFilters(res.storeys || []);
  renderQuickControls(res.quickControls || []);

  // 3D viewport
  state.viewport.setStoreyFilter("all");
  state.viewport.setScene(res.scene, resetCamera);
  updateSceneStats();
  el("selection-hud").hidden = true;

  // 2D drawings
  state.activeSheetIndex = 0;
  renderDrawings(res.drawings || []);

  // Right inspector panels
  renderBudgetPanel(res);
  renderCodesPanel(res);
  renderEngineeringPanel(res);
}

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
  hud.hidden = false;
  hud.innerHTML =
    `<div><strong>${escapeHtml(info.label)}</strong></div>` +
    `<div class="muted mono">${escapeHtml(info.id)} · layer=${escapeHtml(info.layer)} · kind=${escapeHtml(info.kind)} · storey=${escapeHtml(info.storey)}</div>` +
    (info.sizeMm ? `<div class="mono" style="margin-top:2px;color:#38bdf8">${escapeHtml(info.sizeMm)}</div>` : "");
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

function downloadHxon() {
  if (!state.snapshot) return;
  const blob = new Blob([state.snapshot.source], { type: "text/plain;charset=utf-8" });
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = `${state.snapshot.presetId || "building"}.hxon`;
  a.click();
  URL.revokeObjectURL(a.href);
}

function downloadActiveSvg() {
  const drawings = (state.snapshot && state.snapshot.drawings) || [];
  const active = drawings[state.activeSheetIndex];
  if (!active) return;
  const blob = new Blob([active.svg], { type: "image/svg+xml;charset=utf-8" });
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = `${state.snapshot.presetId || "building"}-${active.number}.svg`;
  a.click();
  URL.revokeObjectURL(a.href);
}

init();
