/** Offline **Inspect IFC** tab: file upload/drop, spatial tree, element counts, diagnostics, 3D meshes. */

import { el, escapeHtml, fmtNum } from "./format.js";
import { currentDocument, state } from "./state.js";

let hooks = null;
let lastSource = null;
let lastFileName = "model.ifc";

/** Wire the IFC tab. `viewerHooks.showScene(scene, label)` displays report meshes in the 3D viewport. */
export function bindIfcViewer(viewerHooks) {
  hooks = viewerHooks;
  const ifcFileInput = el("ifc-file-input");
  const ifcDropzone = el("ifc-dropzone");
  el("ifc-upload-btn").addEventListener("click", () => ifcFileInput.click());
  el("ifc-current-btn").addEventListener("click", inspectCurrentBuildingIfc);
  el("ifc-strict-toggle").addEventListener("change", () => {
    if (lastSource != null) {
      runInspectIfc(lastSource, lastFileName);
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
  const exported = state.engine.exportIfc(currentDocument());
  if (!exported || !exported.ok) {
    el("ifc-status").textContent = `IFC4 export failed: ${(exported && exported.error) || "unknown error"}`;
    return;
  }
  const exportMs = performance.now() - t0;
  runInspectIfc(exported.content, exported.filename, exportMs);
}

function runInspectIfc(sourceText, fileName, exportMs = 0) {
  if (!state.engine) return;
  lastSource = sourceText;
  lastFileName = fileName;
  const strictWarnings = Boolean(el("ifc-strict-toggle").checked);
  const t0 = performance.now();
  const res = state.engine.inspectIfc({ source: sourceText, fileName, strictWarnings });
  const parseMs = performance.now() - t0;
  const timing = exportMs > 0
    ? `export ${exportMs.toFixed(0)} ms + inspect ${parseMs.toFixed(0)} ms`
    : `inspected in ${parseMs.toFixed(0)} ms`;
  el("ifc-status").textContent = `${fileName} · ${res.ok ? "PASS" : "FAIL"} · ${timing}`;
  renderIfcReport(res);
}

/**
 * Viewport scene for a report's optional `meshes`, or null when it carries no geometry.
 * Meshes use the `AecWebSceneBuilder` shape: flat `positions` (mm, Z-up) and triangle `indices`,
 * with optional `id`, `label`, `kind`, `layer`, `storey`, `color`, and `opacity`.
 */
function meshScene(reportMeshes) {
  const meshes = reportMeshes
    .filter((m) => m.positions && m.positions.length > 0 && m.indices && m.indices.length > 0)
    .map((m, i) => ({
      id: `ifc-${i}`,
      label: m.kind || "IFC element",
      kind: "ifc",
      layer: "architecture",
      color: "#94a3b8",
      ...m,
    }));
  if (meshes.length === 0) return null;
  const min = [Infinity, Infinity, Infinity];
  const max = [-Infinity, -Infinity, -Infinity];
  for (const { positions } of meshes) {
    for (let i = 0; i < positions.length; i++) {
      const axis = i % 3;
      min[axis] = Math.min(min[axis], positions[i]);
      max[axis] = Math.max(max[axis], positions[i]);
    }
  }
  return { boxes: [], meshes, pipes: [], bounds: { min, max } };
}

function renderIfcReport(res) {
  const wrap = el("ifc-report");
  if (!res) {
    wrap.innerHTML = "";
    return;
  }
  const statusColor = res.ok ? "#86efac" : "#fca5a5";
  const schemaLabel = res.schema || "missing";
  const diags = res.diagnostics || [];
  const scene = meshScene(res.meshes || []);

  wrap.innerHTML = `
    ${scene ? `<button id="ifc-view-3d-btn" class="btn primary">View in 3D (${scene.meshes.length} meshes)</button>` : ""}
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
        ${spatialTreeHtml(res)}
      </div>
      <div class="card">
        <div class="card-title">Element Counts</div>
        ${elementCountsHtml(res.elementCounts || [])}
      </div>
    </div>
    <div class="card">
      <div class="card-title">Validation Diagnostics (${diags.length})</div>
      ${diagnosticsHtml(diags)}
    </div>
  `;

  if (scene) {
    el("ifc-view-3d-btn").addEventListener("click", () => hooks.showScene(scene, res.fileName || lastFileName));
  }
}

function spatialTreeHtml(res) {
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
  return spatialNodes.length
    ? `<ul class="ifc-tree">${spatialNodes
        .map(
          (n) => `<li class="ifc-tree-node" style="margin-left:${n.depth * 14}px">
            <span><span class="ifc-tree-kind">${escapeHtml(n.kind)}</span>${escapeHtml(n.name)}</span>
            <span class="mono muted">${escapeHtml(n.meta)}</span>
          </li>`
        )
        .join("")}</ul>`
    : `<div class="muted">No spatial hierarchy entities found.</div>`;
}

function elementCountsHtml(elementCounts) {
  const countsRows = elementCounts
    .map((c) => `<tr><td class="mono">${escapeHtml(c.entityType)}</td><td class="num">${c.count}</td></tr>`)
    .join("");
  return countsRows
    ? `<table class="data-table"><thead><tr><th>IFC Entity Type</th><th class="num">Count</th></tr></thead><tbody>${countsRows}</tbody></table>`
    : `<div class="muted">No building elements found.</div>`;
}

function diagnosticsHtml(diags) {
  return diags.length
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
}
