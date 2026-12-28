import { FEATURE_GRAPH_FLAGS, loadConfigurator, loadManifoldEngine } from "./runtime.js";
import { PreviewViewport } from "./viewport.js";
import { buildBinaryStl, computeMeshWorldBounds, matchesOccurrenceId } from "./stl.js";
import { featureBadgeText } from "./inspect.js";
import { applyShareState, decodeShareHash, encodeShareHash, extractShareState } from "./share.js";

const state = {
  runtime: null,
  manifold: null,
  viewport: null,
  machines: [],
  activeMachineId: null,
  snapshot: null,
  defaultSnapshots: new Map(), // machineId -> clean default snapshot
  meshes: [],
  meshStats: null,
  selectedOccId: null,
  wireframe: false,
  dragMode: false,
  dragStatus: null,
  drawingSvg: null,
  drawingFilename: null,
  partPresets: [],
  partActivePresetId: null,
  partSource: "",
  partParams: {},
  partEval: null,
  partPreviewActive: false,
  partMesh: null,
  partEvalTimer: null,
  partSettleTimer: null,
  partBuild: null,
  partBuildError: null,
  partDirty: false, // edits not yet meshed at quality detail
  xray: false,
  jobOverlayVisible: true,
  jobProgress: 1.0,
  jobPlaying: false,
  jobAnimFrame: null,
  jobAnimLastMs: 0,
  unitSystem: "metric", // "metric" | "imperial"
  filterText: "",
  activeTab: "params",
  fieldErrors: new Map(), // `${target}:${param}` -> string
  collapsedCards: new Set(),
  toastTimer: null,
  copyBtnTimer: null,
  applyingHash: false,
};

const IMPERIAL_CONVERSIONS = {
  length: { suffix: "in", factor: 1 / 25.4, decimals: 3 },
  mass: { suffix: "lb", factor: 1 / 0.45359237, decimals: 2 },
  force: { suffix: "lbf", factor: 1 / 4.4482216152605, decimals: 2 },
  torque: { suffix: "lbf_ft", factor: 1 / 1.3558179483314004, decimals: 2 },
  pressure: { suffix: "psi", factor: 1 / 6.894757293168361, decimals: 2 },
};

function formatNumber(n, decimals = 3) {
  if (typeof n !== "number" || !Number.isFinite(n)) return "";
  const fixed = n.toFixed(decimals);
  return fixed.replace(/\.?0+$/, "") || "0";
}

function formatDimensionsMm(dx, dy, dz) {
  if (state.unitSystem === "imperial") {
    return `${formatNumber(dx / 25.4, 2)} × ${formatNumber(dy / 25.4, 2)} × ${formatNumber(dz / 25.4, 2)} in`;
  }
  return `${formatNumber(dx, 1)} × ${formatNumber(dy, 1)} × ${formatNumber(dz, 1)} mm`;
}

function formatVolumeMm3(mm3) {
  if (typeof mm3 !== "number" || !Number.isFinite(mm3) || mm3 <= 0) return "—";
  const cm3 = mm3 / 1000;
  return `${formatNumber(cm3, 2)} cm³ (${Math.round(mm3).toLocaleString()} mm³)`;
}

function formatParamValue(param) {
  const val = param.value;
  if (val === null || val === undefined) return "";
  if (typeof val === "boolean") return val ? "true" : "false";
  if (typeof val === "string") return val;
  if (typeof val === "number") {
    const dim = param.dimension || "";
    if (state.unitSystem === "imperial" && IMPERIAL_CONVERSIONS[dim]) {
      const conv = IMPERIAL_CONVERSIONS[dim];
      return `${formatNumber(val * conv.factor, conv.decimals)}${conv.suffix}`;
    }
    return `${formatNumber(val, 3)}${param.unit || ""}`;
  }
  return String(val);
}

function formatJointValue(joint, value) {
  if (joint.kind === "prismatic" && state.unitSystem === "imperial") {
    return `${formatNumber(value / 25.4, 3)} in`;
  }
  return `${formatNumber(value, 2)} ${joint.unit}`;
}

function escapeHtml(text) {
  return String(text)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function sanitizeFileSlug(text) {
  return String(text || "part")
    .replace(/[^a-zA-Z0-9._-]+/g, "-")
    .replace(/^-+|-+$/g, "") || "part";
}

function showToast(message, durationMs = 2000) {
  const el = document.getElementById("toast");
  if (!el) return;
  el.textContent = message;
  el.hidden = false;
  if (state.toastTimer) clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => {
    el.hidden = true;
    state.toastTimer = null;
  }, durationMs);
}

function syncUrlHash() {
  if (state.applyingHash || !state.snapshot) return;
  const machineId = state.snapshot.machine.id;
  const defaultSnap = state.defaultSnapshots.get(machineId) || null;
  const shareState = extractShareState(state.snapshot, defaultSnap, state.unitSystem, {
    jobOverlayVisible: state.jobOverlayVisible,
  });
  const hash = encodeShareHash(shareState);
  if (hash && window.location.hash !== hash) {
    try {
      window.history.replaceState(null, "", hash);
    } catch (_) {
      // Ignore history errors in restricted origins (e.g., sandboxed iframe).
    }
  }
}

function stopJobPlayback() {
  state.jobPlaying = false;
  if (state.jobAnimFrame !== null) {
    cancelAnimationFrame(state.jobAnimFrame);
    state.jobAnimFrame = null;
  }
  state.jobAnimLastMs = 0;
}

function startJobPlayback() {
  if (!state.snapshot?.jobOverlay) return;
  if (state.jobProgress >= 0.999) state.jobProgress = 0.0;
  state.jobPlaying = true;
  state.jobAnimLastMs = performance.now();
  const step = (now) => {
    if (!state.jobPlaying || !state.snapshot?.jobOverlay) {
      state.jobAnimFrame = null;
      return;
    }
    const dt = Math.min(0.1, Math.max(0, (now - state.jobAnimLastMs) / 1000));
    state.jobAnimLastMs = now;
    state.jobProgress += dt * 0.18;
    if (state.jobProgress >= 1.0) {
      state.jobProgress = 0.0;
    }
    if (state.viewport) {
      state.viewport.setJobOverlayProgress(state.jobProgress);
    }
    updateJobProgressReadout();
    state.jobAnimFrame = requestAnimationFrame(step);
  };
  state.jobAnimFrame = requestAnimationFrame(step);
}

function updateJobProgressReadout() {
  const slider = document.getElementById("job-progress-slider");
  if (slider) slider.value = String(Math.round(state.jobProgress * 100));
  const pct = document.getElementById("job-progress-pct");
  if (pct) pct.textContent = `${Math.round(state.jobProgress * 100)}%`;
  const activeEl = document.getElementById("job-progress-step");
  if (activeEl && state.viewport) {
    const sample = state.viewport.getJobProgressSample(state.jobProgress);
    activeEl.textContent = sample ? `${sample.kind}: ${sample.label}` : "";
  }
}

function renderJobPanel() {
  const panel = document.getElementById("job-panel");
  const overlayBtn = document.getElementById("job-overlay-btn");
  const snap = state.snapshot;
  const pv = snap?.projectVariants;
  const hasVariants = Boolean(pv && Array.isArray(pv.variants) && pv.variants.length > 1);

  if (!panel) return;
  if (!hasVariants) {
    stopJobPlayback();
    panel.hidden = true;
    panel.innerHTML = "";
    if (overlayBtn) overlayBtn.hidden = true;
    return;
  }

  const overlay = snap.jobOverlay || null;
  if (overlayBtn) {
    overlayBtn.hidden = !overlay;
    overlayBtn.classList.toggle("active", Boolean(overlay && state.jobOverlayVisible));
  }

  const optionsHtml = pv.variants
    .map((v) => {
      const selected = v.id === pv.activeVariant ? "selected" : "";
      const tag = v.hasJob && v.jobKind ? ` [${v.jobKind}]` : "";
      return `<option value="${escapeHtml(v.id)}" ${selected}>${escapeHtml(v.label)}${escapeHtml(tag)}</option>`;
    })
    .join("");

  let bodyHtml = "";
  if (overlay) {
    const statusClass = overlay.valid ? "valid" : "invalid";
    const statusText = overlay.valid ? "Envelope Valid ✓" : `Out of Envelope (${overlay.errors.length})`;
    const metricsHtml = (overlay.summaryMetrics || [])
      .map(
        (m) => `
        <div class="job-metric-row">
          <span class="job-metric-label">${escapeHtml(m.label)}</span>
          <span class="job-metric-val">${escapeHtml(m.value)}</span>
        </div>
      `
      )
      .join("");
    const errorsHtml = (overlay.errors || [])
      .map((e) => `<div class="diag-item error">${escapeHtml(e)}</div>`)
      .join("");
    const warningsHtml = (overlay.warnings || [])
      .map((w) => `<div class="diag-item warning">${escapeHtml(w)}</div>`)
      .join("");
    const sample = state.viewport ? state.viewport.getJobProgressSample(state.jobProgress) : null;
    const stepText = sample ? `${sample.kind}: ${sample.label}` : "";
    const camExt = overlay.defaultCamExtension ? `.${overlay.defaultCamExtension}` : "";
    const camFmt = overlay.defaultCamFormat || "CAM";
    const camDisabled = !overlay.valid || !overlay.defaultCamFormat;
    const camTitle = overlay.valid
      ? `Generate and download ${camFmt} (${camExt || "CAM"}) directly in browser Wasm-GC`
      : "Fix out-of-envelope job diagnostics before exporting CAM";

    bodyHtml = `
      <div class="job-meta-row">
        <span class="job-kind-pill">${escapeHtml(overlay.kind || "job")}</span>
        <span class="job-status-pill ${statusClass}">${escapeHtml(statusText)}</span>
      </div>
      <div class="job-title" title="${escapeHtml(overlay.sourcePath || "")}">${escapeHtml(overlay.title || overlay.variantLabel)}</div>
      ${errorsHtml}
      ${warningsHtml}
      <div class="job-metrics">${metricsHtml}</div>
      <div class="job-actions">
        <button type="button" id="download-cam-btn" class="btn btn-sm primary" ${camDisabled ? "disabled" : ""} title="${escapeHtml(camTitle)}">
          Download CAM${camExt ? ` (${escapeHtml(camExt)})` : ""}
        </button>
      </div>
      <div class="job-playback">
        <div class="job-playback-top">
          <button type="button" id="job-play-btn" class="btn btn-sm${state.jobPlaying ? " active" : ""}">
            ${state.jobPlaying ? "Pause" : "Play Path"}
          </button>
          <span id="job-progress-pct" class="mono">${Math.round(state.jobProgress * 100)}%</span>
        </div>
        <input id="job-progress-slider" class="joint-slider" type="range" min="0" max="100" step="1" value="${Math.round(state.jobProgress * 100)}" />
        <div id="job-progress-step" class="job-progress-step" title="${escapeHtml(stepText)}">${escapeHtml(stepText)}</div>
      </div>
      <div class="job-legend">
        <span><i class="legend-swatch cut"></i>Cut / Weld / Bend</span>
        <span><i class="legend-swatch deposit"></i>Deposit / Wire</span>
        <span><i class="legend-swatch travel"></i>Rapid / Travel</span>
      </div>
    `;
  } else {
    bodyHtml = `<div class="job-bare-note">Bare assembly selected — choose a project variant above to inspect its <code>.job.hxon</code> toolpath, waypoints, and live envelope checks.</div>`;
  }

  panel.innerHTML = `
    <div class="job-panel-head">
      <label class="job-panel-label" for="variant-select">Project Variant</label>
      ${overlay ? `<label class="job-overlay-toggle"><input id="job-overlay-checkbox" type="checkbox" ${state.jobOverlayVisible ? "checked" : ""} /> Overlay</label>` : ""}
    </div>
    <select id="variant-select" class="param-select">${optionsHtml}</select>
    ${bodyHtml}
  `;

  panel.querySelector("#variant-select")?.addEventListener("change", (e) => {
    selectVariant(e.target.value);
  });

  panel.querySelector("#job-overlay-checkbox")?.addEventListener("change", (e) => {
    setJobOverlayVisible(Boolean(e.target.checked));
  });

  panel.querySelector("#download-cam-btn")?.addEventListener("click", () => {
    downloadCamProgram();
  });

  panel.querySelector("#job-play-btn")?.addEventListener("click", () => {
    if (state.jobPlaying) {
      stopJobPlayback();
      renderJobPanel();
    } else {
      if (!state.jobOverlayVisible) setJobOverlayVisible(true);
      startJobPlayback();
      renderJobPanel();
    }
  });

  panel.querySelector("#job-progress-slider")?.addEventListener("input", (e) => {
    if (state.jobPlaying) stopJobPlayback();
    state.jobProgress = Math.max(0, Math.min(1, parseFloat(e.target.value) / 100));
    if (state.viewport) state.viewport.setJobOverlayProgress(state.jobProgress);
    updateJobProgressReadout();
    const playBtn = document.getElementById("job-play-btn");
    if (playBtn) {
      playBtn.textContent = "Play Path";
      playBtn.classList.remove("active");
    }
  });

  panel.hidden = false;
}

function setJobOverlayVisible(visible) {
  state.jobOverlayVisible = Boolean(visible);
  if (!state.jobOverlayVisible) stopJobPlayback();
  if (state.viewport) state.viewport.setJobOverlayVisible(state.jobOverlayVisible);
  renderJobPanel();
  syncUrlHash();
}

function selectVariant(variantId) {
  if (!state.activeMachineId || !state.runtime) return;
  stopJobPlayback();
  const res = state.runtime.setVariant(state.activeMachineId, variantId);
  if (!res.ok) {
    showToast(res.error || "Failed to switch variant");
    return;
  }
  state.snapshot = res;
  state.jobProgress = 1.0;
  updateViewportFromSnapshot(res, false);
  renderHeader();
  renderJobPanel();
  syncUrlHash();
}

function setActiveTab(target) {
  state.activeTab = target;
  for (const b of document.querySelectorAll(".tab-btn")) {
    b.classList.toggle("active", b.dataset.tab === target);
  }
  document.getElementById("tab-params").hidden = target !== "params";
  document.getElementById("tab-joints").hidden = target !== "joints";
  document.getElementById("tab-bom").hidden = target !== "bom";
  const drawingEl = document.getElementById("tab-drawing");
  if (drawingEl) drawingEl.hidden = target !== "drawing";
  const playgroundEl = document.getElementById("tab-playground");
  if (playgroundEl) playgroundEl.hidden = target !== "playground";

  if (target === "drawing") {
    refreshDrawingPreview();
  } else if (target === "playground") {
    ensurePartPresetsLoaded();
    renderPlaygroundTab();
  }
}

function updateViewportFromSnapshot(snap, fitCamera = false) {
  if (!snap || !state.viewport) return;
  if (state.partPreviewActive) return;
  state.viewport.setMovableOccurrences(snap.movableOccurrences || []);
  if (state.manifold && snap.previewScene && Array.isArray(snap.previewScene.parts)) {
    const built = state.manifold.buildSceneMeshes(snap.previewScene, 32);
    state.meshes = built.meshes;
    state.meshStats = built.stats;
    state.viewport.setScene(snap.previewScene, fitCamera, built.meshes);
  } else {
    state.meshes = [];
    state.meshStats = null;
    state.viewport.setScene(snap.previewScene, fitCamera, null);
  }
  state.viewport.setJobOverlay(snap.jobOverlay || null, {
    visible: state.jobOverlayVisible,
    progress: state.jobProgress,
  });
}

function computePrimitiveBoundsForOcc(scene, occId) {
  if (!scene || !Array.isArray(scene.primitives)) return null;
  let minX = Infinity, minY = Infinity, minZ = Infinity;
  let maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
  const expand = (x, y, z) => {
    if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(z)) return;
    if (x < minX) minX = x; if (x > maxX) maxX = x;
    if (y < minY) minY = y; if (y > maxY) maxY = y;
    if (z < minZ) minZ = z; if (z > maxZ) maxZ = z;
  };
  for (const prim of scene.primitives) {
    if (!matchesOccurrenceId(prim.occurrenceId, occId)) continue;
    if (prim.kind === "box" && prim.center && prim.size && prim.basis) {
      const [cx, cy, cz] = prim.center;
      const [sx, sy, sz] = prim.size;
      const b = prim.basis;
      const hx = sx * 0.5, hy = sy * 0.5, hz = sz * 0.5;
      for (const dx of [-hx, hx]) {
        for (const dy of [-hy, hy]) {
          for (const dz of [-hz, hz]) {
            expand(
              cx + b[0] * dx + b[3] * dy + b[6] * dz,
              cy + b[1] * dx + b[4] * dy + b[7] * dz,
              cz + b[2] * dx + b[5] * dy + b[8] * dz
            );
          }
        }
      }
    } else if (prim.kind === "cylinder" && prim.start && prim.end && prim.radius > 0) {
      const r = prim.radius;
      for (const p of [prim.start, prim.end]) {
        expand(p[0] - r, p[1] - r, p[2] - r);
        expand(p[0] + r, p[1] + r, p[2] + r);
      }
    }
  }
  return Number.isFinite(minX) ? { min: [minX, minY, minZ], max: [maxX, maxY, maxZ] } : null;
}

function getOccurrenceInspection(occId) {
  const snap = state.snapshot;
  if (!snap || !occId) return null;

  const topOccId = occId.split("/")[0];
  const topParamOcc = (snap.params?.occurrences || []).find((o) => o.id === topOccId) || null;
  const sceneOcc = (snap.previewScene?.occurrences || []).find((o) => o.id === occId) || null;

  const matchedMeshes = state.meshes.filter((m) => matchesOccurrenceId(m.occurrenceId, occId));
  const hasManifoldMeshes = matchedMeshes.length > 0;

  let totalTriangles = 0;
  let totalVolume = 0;
  let allWatertight = hasManifoldMeshes;
  for (const m of matchedMeshes) {
    totalTriangles += m.triangleCount || 0;
    totalVolume += m.volume || 0;
    if (!m.watertight) allWatertight = false;
  }

  const worldBounds = hasManifoldMeshes
    ? computeMeshWorldBounds(matchedMeshes, { applyPose: true })
    : computePrimitiveBoundsForOcc(snap.previewScene, occId);

  const bomLines = (snap.bom || []).filter(
    (line) =>
      Array.isArray(line.sources) &&
      line.sources.some(
        (s) => s === occId || s === topOccId || matchesOccurrenceId(s, occId) || matchesOccurrenceId(occId, s)
      )
  );

  const label =
    (sceneOcc && sceneOcc.id === occId && sceneOcc.label) ||
    (topParamOcc && topParamOcc.id === occId && topParamOcc.label) ||
    (matchedMeshes[0] && matchedMeshes[0].partName) ||
    occId;

  const componentId =
    (sceneOcc && sceneOcc.componentId) ||
    (topParamOcc && topParamOcc.componentId) ||
    (matchedMeshes[0] && matchedMeshes[0].componentId) ||
    "";

  const version =
    topParamOcc && topParamOcc.id === occId && topParamOcc.version
      ? topParamOcc.version
      : topParamOcc && topParamOcc.version && occId.startsWith(`${topOccId}/`)
        ? `via ${topOccId}@${topParamOcc.version}`
        : "";

  return {
    occId,
    topOccId,
    label,
    componentId,
    version,
    hasManifoldMeshes,
    allWatertight,
    meshCount: matchedMeshes.length,
    triangleCount: totalTriangles,
    volumeMm3: totalVolume,
    worldBounds,
    bomLines,
    hasParamsCard: Boolean(topParamOcc),
  };
}

function renderPartInspector() {
  const card = document.getElementById("part-inspector");
  if (!card) return;
  if (!state.selectedOccId || !state.snapshot) {
    card.hidden = true;
    card.innerHTML = "";
    return;
  }

  const info = getOccurrenceInspection(state.selectedOccId);
  if (!info) {
    card.hidden = true;
    card.innerHTML = "";
    return;
  }

  const badgeClass = info.allWatertight ? "watertight" : "fallback";
  const badgeText = info.allWatertight ? "Watertight ✓" : "Fallback";

  let dimsText = "—";
  if (info.worldBounds) {
    const dx = info.worldBounds.max[0] - info.worldBounds.min[0];
    const dy = info.worldBounds.max[1] - info.worldBounds.min[1];
    const dz = info.worldBounds.max[2] - info.worldBounds.min[2];
    dimsText = formatDimensionsMm(dx, dy, dz);
  }

  const volText = info.hasManifoldMeshes ? formatVolumeMm3(info.volumeMm3) : "—";
  const triText = info.hasManifoldMeshes
    ? `${info.triangleCount.toLocaleString()} tris${info.meshCount > 1 ? ` (${info.meshCount} meshes)` : ""}`
    : "—";

  const compDisplay = info.componentId
    ? info.version
      ? `${info.componentId} @ ${info.version}`
      : info.componentId
    : "—";

  let bomHtml = "";
  if (info.bomLines.length > 0) {
    const items = info.bomLines
      .map(
        (line) => `
        <div class="part-bom-item">
          <div class="part-bom-top">
            <span>${escapeHtml(line.partNumber)}</span>
            <span>${formatNumber(line.quantity, 2)} ${escapeHtml(line.unit)}</span>
          </div>
          <div class="part-bom-desc">${escapeHtml(line.description)}</div>
        </div>
      `
      )
      .join("");
    bomHtml = `
      <div class="part-bom-block">
        <div class="part-bom-heading">Linked BOM (${info.bomLines.length})</div>
        ${items}
      </div>
    `;
  }

  const stlDisabled = !info.hasManifoldMeshes;
  const stlTitle = stlDisabled
    ? "Manifold WASM unavailable — STL export requires triangulated meshes"
    : `Download Binary STL for #${info.occId}`;

  card.innerHTML = `
    <div class="part-inspector-head">
      <div class="part-inspector-title-wrap">
        <div class="part-inspector-title" title="${escapeHtml(info.label)}">${escapeHtml(info.label)}</div>
        <div class="part-inspector-id-row">
          <span class="part-inspector-id">#${escapeHtml(info.occId)}</span>
          <span class="part-badge ${badgeClass}">${badgeText}</span>
        </div>
        <div class="part-inspector-comp">${escapeHtml(compDisplay)}</div>
      </div>
      <button type="button" class="part-inspector-close" data-part-close title="Close part inspector" aria-label="Close">×</button>
    </div>

    <div class="part-metrics">
      <div class="part-metric-row">
        <span class="part-metric-label">Bounds (W × D × H)</span>
        <span class="part-metric-val">${escapeHtml(dimsText)}</span>
      </div>
      <div class="part-metric-row">
        <span class="part-metric-label">Volume</span>
        <span class="part-metric-val">${escapeHtml(volText)}</span>
      </div>
      <div class="part-metric-row">
        <span class="part-metric-label">Triangles</span>
        <span class="part-metric-val">${escapeHtml(triText)}</span>
      </div>
    </div>

    ${bomHtml}

    <div class="part-actions">
      <button type="button" class="btn btn-sm primary" data-part-stl ${stlDisabled ? "disabled" : ""} title="${escapeHtml(stlTitle)}">
        Download Part STL
      </button>
      <button type="button" class="btn btn-sm" data-part-params ${info.hasParamsCard ? "" : "disabled"} title="Jump to this occurrence's parameters">
        Jump to Parameters
      </button>
      <button type="button" class="btn btn-sm" data-part-focus ${info.worldBounds ? "" : "disabled"} title="Focus camera on this occurrence">
        Focus Camera
      </button>
    </div>
  `;

  card.querySelector("[data-part-close]")?.addEventListener("click", () => {
    clearSelectedOccurrence();
  });

  card.querySelector("[data-part-stl]")?.addEventListener("click", () => {
    downloadPartStl(info.occId);
  });

  card.querySelector("[data-part-params]")?.addEventListener("click", () => {
    jumpToOccurrenceParams(info.topOccId);
  });

  card.querySelector("[data-part-focus]")?.addEventListener("click", () => {
    if (info.worldBounds && state.viewport) {
      state.viewport.focusBounds(info.worldBounds.min, info.worldBounds.max);
    }
  });

  card.hidden = false;
}

function clearSelectedOccurrence() {
  state.selectedOccId = null;
  if (state.viewport) state.viewport.setPinnedOccurrence(null);
  renderHeader();
  renderParamsTab();
  renderPartInspector();
}

function selectOccurrence(occId, scrollToCard = false) {
  state.selectedOccId = occId || null;
  if (state.viewport) state.viewport.setPinnedOccurrence(state.selectedOccId);
  renderHeader();
  renderParamsTab();
  renderPartInspector();
  if (scrollToCard && occId) {
    const topOcc = occId.split("/")[0];
    const card = document.querySelector(`.section-card[data-occ-id="${CSS.escape(topOcc)}"]`);
    if (card) card.scrollIntoView({ behavior: "smooth", block: "nearest" });
  }
}

function jumpToOccurrenceParams(topOccId) {
  if (!topOccId) return;
  setActiveTab("params");
  state.collapsedCards.delete(`occ:${topOccId}`);
  renderParamsTab();
  const card = document.querySelector(`.section-card[data-occ-id="${CSS.escape(topOccId)}"]`);
  if (card) card.scrollIntoView({ behavior: "smooth", block: "start" });
}

function renderSidebar() {
  const listEl = document.getElementById("machine-list");
  const filter = state.filterText.trim().toLowerCase();
  const byCategory = new Map();

  for (const m of state.machines) {
    if (
      filter &&
      !m.id.toLowerCase().includes(filter) &&
      !m.title.toLowerCase().includes(filter) &&
      !m.category.toLowerCase().includes(filter)
    ) {
      continue;
    }
    if (!byCategory.has(m.category)) byCategory.set(m.category, []);
    byCategory.get(m.category).push(m);
  }

  listEl.innerHTML = "";
  for (const [category, items] of byCategory.entries()) {
    const header = document.createElement("div");
    header.className = "category-header";
    header.textContent = `${category} (${items.length})`;
    listEl.appendChild(header);

    for (const m of items) {
      const btn = document.createElement("button");
      btn.className = `machine-item${m.id === state.activeMachineId ? " active" : ""}`;
      btn.innerHTML = `
        <div class="machine-item-top">
          <span class="machine-item-title">${escapeHtml(m.title)}</span>
          <span class="dot ${escapeHtml(m.lockfileStatus)}" title="Lockfile: ${escapeHtml(m.lockfileStatus)}"></span>
        </div>
        <div class="machine-item-meta">
          <span>${escapeHtml(m.id)}</span>
          <span>${m.occurrenceCount} parts</span>
          ${m.jointCount > 0 ? `<span>${m.jointCount} joint${m.jointCount > 1 ? "s" : ""}</span>` : ""}
          ${m.hasSubAssemblies ? `<span>sub-asm</span>` : ""}
          ${m.variantCount > 0 ? `<span class="machine-job-tag" title="${escapeHtml(m.jobKind || "job variant")}">job</span>` : ""}
        </div>
      `;
      btn.addEventListener("click", () => selectMachine(m.id));
      listEl.appendChild(btn);
    }
  }
}

function renderHeader() {
  const snap = state.snapshot;
  if (!snap) return;
  if (state.viewport) updateSectionControls();
  document.getElementById("machine-title").textContent = snap.machine.title;
  document.getElementById("machine-category").textContent = snap.machine.category;

  const badge = document.getElementById("lockfile-badge");
  const lock = snap.lockfile;
  badge.className = `badge ${lock.status}`;
  if (lock.clean) {
    badge.textContent = `Pinned (${lock.pinnedCount}/${lock.totalCount})`;
    badge.title = "All occurrences match materia.lock.hxon SHA-256 digests";
  } else if (lock.status === "drifted") {
    badge.textContent = `Drifted (${lock.driftedCount})`;
    badge.title = lock.findings.map((f) => f.message).join("\n");
  } else {
    badge.textContent = `Broken (${lock.brokenCount})`;
    badge.title = lock.findings.map((f) => f.message).join("\n");
  }

  document.getElementById("unit-toggle").textContent =
    state.unitSystem === "metric" ? "Units: Metric (mm)" : "Units: Imperial (in)";

  const stlBtn = document.getElementById("download-stl-btn");
  if (stlBtn) {
    const canExportStl = Boolean(state.manifold && state.meshes.length > 0);
    stlBtn.disabled = !canExportStl;
    stlBtn.title = canExportStl
      ? `Download watertight Binary STL (${snap.machine.id}.stl)`
      : "Manifold WASM unavailable — STL export requires triangulated meshes";
  }

  const jointCount =
    (snap.joints?.length || 0) + (snap.flexibleJoints?.length || 0) + (snap.inferredJoints?.length || 0);
  document.getElementById("joints-count").textContent = jointCount > 0 ? `(${jointCount})` : "";
  document.getElementById("bom-count").textContent = `(${snap.bom.length})`;

  const statsEl = document.getElementById("manifold-stats");
  const backendLabel = state.viewport ? state.viewport.getBackendName() : "WebGL 3D";
  if (state.partPreviewActive && state.partEval?.ok && state.partMesh) {
    const g = state.partMesh.geometry;
    statsEl.textContent =
      `${backendLabel} · Part Lab: ${g.triangleCount.toLocaleString()} tris · ` +
      `${g.watertight ? "Watertight ✓" : "Preview"} · ${state.partEval.opCount} ops`;
  } else if (state.meshStats) {
    const s = state.meshStats;
    const wtLabel = s.allWatertight ? "Watertight ✓" : `${s.watertightCount}/${s.partCount} watertight`;
    statsEl.textContent =
      `${backendLabel} · Manifold: ${s.totalTriangles.toLocaleString()} tris · ${wtLabel} · ` +
      `${s.compileMs.toFixed(1)}ms (${s.compileCount} built, ${s.cacheHits} cached)`;
  } else {
    statsEl.textContent = `${backendLabel} · Fallback primitives`;
  }

  const hud = document.getElementById("viewport-hud");
  if (state.dragStatus?.active) {
    const ds = state.dragStatus;
    hud.textContent =
      `Dragging #${ds.occurrenceId} · ` +
      `${ds.converged ? "Converged ✓" : "Clamped"} · residual ${formatNumber(ds.residual, 4)}`;
  } else if (state.partPreviewActive) {
    hud.textContent = `Part Lab 3D Preview · Drag: orbit · Shift+Drag: pan · Scroll: zoom`;
  } else {
    const occCount = snap.previewScene.occurrences.length;
    const partCount = Array.isArray(snap.previewScene.parts) ? snap.previewScene.parts.length : 0;
    const pickLabel = state.selectedOccId ? ` · Picked: #${state.selectedOccId}` : "";
    const dragLabel = state.dragMode ? " · DRAG MODE ON" : "";
    hud.textContent =
      `${occCount} occurrences · ${partCount} meshes${pickLabel}${dragLabel} · ` +
      `Drag: orbit · Shift+Drag: pan · Scroll: zoom`;
  }
}

function buildParamRow(targetKey, param, onCommit) {
  const row = document.createElement("div");
  row.className = "param-row";

  const errKey = `${targetKey}:${param.name}`;
  const errMsg = state.fieldErrors.get(errKey);

  const header = document.createElement("div");
  header.className = "param-header";
  const rangeText =
    param.min !== null && param.min !== undefined && param.max !== null && param.max !== undefined
      ? `[${formatNumber(param.min, 1)}..${formatNumber(param.max, 1)}${param.unit || ""}]`
      : param.unit || param.type;
  const tagText = param.formula ? `= ${param.expression}` : rangeText;
  header.innerHTML = `
    <span class="param-name" title="${escapeHtml(param.description || "")}">${escapeHtml(param.name)}</span>
    <span class="param-tag">${escapeHtml(tagText)}</span>
  `;
  row.appendChild(header);

  const control = document.createElement("div");
  control.className = "param-control";

  if (param.formula) {
    const input = document.createElement("input");
    input.className = "param-input formula";
    input.value = formatParamValue(param);
    input.readOnly = true;
    input.title = `Driven by formula ${param.expression}; edit the top-level Assembly Parameter above`;
    control.appendChild(input);
  } else if (param.type === "Bool") {
    const select = document.createElement("select");
    select.className = "param-select";
    select.innerHTML = `<option value="true">true</option><option value="false">false</option>`;
    select.value = param.value ? "true" : "false";
    select.addEventListener("change", () => onCommit(select.value));
    control.appendChild(select);
  } else if (Array.isArray(param.choices) && param.choices.length > 0) {
    const select = document.createElement("select");
    select.className = "param-select";
    for (const choice of param.choices) {
      const opt = document.createElement("option");
      opt.value = choice;
      opt.textContent = choice;
      if (choice === String(param.value)) opt.selected = true;
      select.appendChild(opt);
    }
    select.addEventListener("change", () => onCommit(select.value));
    control.appendChild(select);
  } else {
    const input = document.createElement("input");
    input.className = "param-input";
    input.type = "text";
    input.value = formatParamValue(param);
    input.placeholder = param.unit ? `e.g. 100${param.unit} or 1.5in` : "value";
    const apply = () => onCommit(input.value);
    input.addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        apply();
      }
    });
    const btn = document.createElement("button");
    btn.className = "btn";
    btn.textContent = "Set";
    btn.addEventListener("click", apply);
    control.appendChild(input);
    control.appendChild(btn);
  }

  row.appendChild(control);
  if (errMsg) {
    const errEl = document.createElement("div");
    errEl.className = "param-error";
    errEl.textContent = errMsg;
    row.appendChild(errEl);
  }
  return row;
}

function makeCollapsibleCard(cardKey, title, subtitle, buildBody, onHoverOcc = null) {
  const card = document.createElement("div");
  const isSelected =
    onHoverOcc &&
    state.selectedOccId &&
    (state.selectedOccId === onHoverOcc || state.selectedOccId.startsWith(onHoverOcc + "/"));
  card.className = `section-card${isSelected ? " selected" : ""}`;
  if (onHoverOcc) card.dataset.occId = onHoverOcc;
  const collapsed = state.collapsedCards.has(cardKey);

  const header = document.createElement("div");
  header.className = "section-card-header";
  header.innerHTML = `
    <span class="section-card-title">${collapsed ? "▸" : "▾"} ${escapeHtml(title)}</span>
    <span class="section-card-actions">
      <span class="section-card-sub">${escapeHtml(subtitle)}</span>
      ${onHoverOcc ? `<button type="button" class="occ-inspect-btn" title="Inspect 3D part metrics &amp; export STL">Inspect</button>` : ""}
    </span>
  `;
  header.addEventListener("click", () => {
    if (state.collapsedCards.has(cardKey)) state.collapsedCards.delete(cardKey);
    else state.collapsedCards.add(cardKey);
    renderParamsTab();
  });
  if (onHoverOcc) {
    const inspectBtn = header.querySelector(".occ-inspect-btn");
    if (inspectBtn) {
      inspectBtn.addEventListener("click", (e) => {
        e.stopPropagation();
        selectOccurrence(onHoverOcc, false);
      });
    }
    card.addEventListener("mouseenter", () => state.viewport.setSelectedOccurrence(onHoverOcc));
    card.addEventListener("mouseleave", () => state.viewport.setSelectedOccurrence(null));
  }
  card.appendChild(header);

  if (!collapsed) {
    const body = document.createElement("div");
    body.className = "section-card-body";
    buildBody(body);
    card.appendChild(body);
  }
  return card;
}

function renderParamsTab() {
  const panel = document.getElementById("tab-params");
  panel.innerHTML = "";
  const snap = state.snapshot;
  if (!snap) return;

  if (snap.params.assembly.length > 0) {
    panel.appendChild(
      makeCollapsibleCard("assembly", "Assembly Parameters", `${snap.params.assembly.length} top-level`, (body) => {
        for (const p of snap.params.assembly) {
          body.appendChild(
            buildParamRow("assembly", p, (rawText) => commitAssemblyParam(p.name, rawText))
          );
        }
      })
    );
  }

  for (const v of snap.params.variants) {
    panel.appendChild(
      makeCollapsibleCard(`var:${v.id}`, `Variant: ${v.label}`, `#${v.id}`, (body) => {
        for (const p of v.params) {
          body.appendChild(
            buildParamRow(v.id, p, (rawText) => commitOccParam(v.id, p.name, rawText))
          );
        }
      })
    );
  }

  for (const occ of snap.params.occurrences) {
    const sub = occ.variantId ? `#${occ.id} (${occ.variantId})` : `#${occ.id}`;
    panel.appendChild(
      makeCollapsibleCard(
        `occ:${occ.id}`,
        occ.label,
        sub,
        (body) => {
          if (occ.params.length === 0) {
            const note = document.createElement("div");
            note.className = "empty-note";
            note.textContent = "No editable parameters";
            body.appendChild(note);
            return;
          }
          for (const p of occ.params) {
            if (!p.visible) continue;
            body.appendChild(
              buildParamRow(occ.id, p, (rawText) => commitOccParam(occ.id, p.name, rawText))
            );
          }
        },
        occ.id
      )
    );
  }
}

function renderJointsTab() {
  const panel = document.getElementById("tab-joints");
  panel.innerHTML = "";
  const snap = state.snapshot;
  if (!snap) return;

  const explicitJoints = Array.isArray(snap.joints) ? snap.joints : [];
  const flexibleJoints = Array.isArray(snap.flexibleJoints) ? snap.flexibleJoints : [];
  const inferredJoints = Array.isArray(snap.inferredJoints) ? snap.inferredJoints : [];
  const movableCount = Array.isArray(snap.movableOccurrences) ? snap.movableOccurrences.length : 0;
  const freeDofs = typeof snap.freeDofs === "number" ? snap.freeDofs : 0;

  const toolbar = document.createElement("div");
  toolbar.className = "joint-toolbar";
  toolbar.innerHTML = `
    <span class="section-card-sub">${freeDofs} free DOF${freeDofs === 1 ? "" : "s"} · ${movableCount} movable</span>
    <div style="display:flex;gap:6px;">
      <button type="button" class="btn btn-sm${state.dragMode ? " active" : ""}" data-toggle-drag ${movableCount === 0 ? "disabled" : ""}>
        ${state.dragMode ? "Drag: ON" : "Drag 3D"}
      </button>
      <button type="button" class="btn btn-sm" data-reset-joints>Reset Joints</button>
    </div>
  `;
  toolbar.querySelector("[data-toggle-drag]")?.addEventListener("click", () => {
    setDragMode(!state.dragMode);
  });
  toolbar.querySelector("[data-reset-joints]")?.addEventListener("click", () => {
    const next = state.runtime.resetJoints(state.activeMachineId);
    if (next.ok) {
      state.dragStatus = null;
      state.snapshot = next;
      state.drawingSvg = null;
      updateViewportFromSnapshot(next, false);
      renderHeader();
      renderJointsTab();
      renderJobPanel();
      renderPartInspector();
      syncUrlHash();
      showToast("All joints reset to home");
    }
  });
  panel.appendChild(toolbar);

  if (explicitJoints.length === 0 && flexibleJoints.length === 0 && inferredJoints.length === 0) {
    const empty = document.createElement("div");
    empty.className = "empty-note";
    empty.innerHTML =
      `This machine has no kinematic mate joints.<br/>Try <strong>picking-station</strong> or <strong>machine-tending</strong> for live FK sliders &amp; constrained 3D drag.`;
    panel.appendChild(empty);
    return;
  }

  const appendJointCard = (joint, badgeKind) => {
    const card = document.createElement("div");
    card.className = "joint-card";
    const min = joint.min !== null && joint.min !== undefined ? joint.min : -180;
    const max = joint.max !== null && joint.max !== undefined ? joint.max : 180;
    const badges = [];
    if (joint.coupled) badges.push(`<span class="mini-badge coupled">Coupled</span>`);
    if (badgeKind === "flexible") badges.push(`<span class="mini-badge flexible">Flexible</span>`);

    card.innerHTML = `
      <div class="param-header">
        <span class="section-card-title">${escapeHtml(joint.label || joint.key)}</span>
        <span class="mono" data-readout>${escapeHtml(formatJointValue(joint, joint.value))}</span>
      </div>
      <div class="joint-badges">
        <span class="section-card-sub">${escapeHtml(joint.kind)} · axis ${escapeHtml(joint.axis)} · ${escapeHtml(joint.from)} → ${escapeHtml(joint.to)}</span>
        ${badges.join("")}
      </div>
      <input class="joint-slider" type="range" min="${min}" max="${max}" step="1" value="${joint.value}" />
      <div class="param-header">
        <span class="param-tag">${formatNumber(min, 1)}${escapeHtml(joint.unit)} .. ${formatNumber(max, 1)}${escapeHtml(joint.unit)}</span>
        <button class="btn btn-sm" data-home>Home (${formatNumber(joint.home, 1)}${escapeHtml(joint.unit)})</button>
      </div>
    `;

    const slider = card.querySelector(".joint-slider");
    const readout = card.querySelector("[data-readout]");
    const homeBtn = card.querySelector("[data-home]");

    const applyJoint = (val) => {
      const next = state.runtime.setJointValue(state.activeMachineId, joint.key, val);
      if (next.ok) {
        state.snapshot = next;
        state.drawingSvg = null;
        readout.textContent = formatJointValue(joint, val);
        updateViewportFromSnapshot(next, false);
        renderHeader();
        renderJobPanel();
        renderPartInspector();
        syncUrlHash();
      }
    };

    slider.addEventListener("input", () => applyJoint(parseFloat(slider.value)));
    homeBtn.addEventListener("click", () => {
      slider.value = String(joint.home);
      applyJoint(joint.home);
    });
    panel.appendChild(card);
  };

  for (const joint of explicitJoints) appendJointCard(joint, "explicit");
  for (const fJoint of flexibleJoints) appendJointCard(fJoint, "flexible");

  if (inferredJoints.length > 0) {
    const hdr = document.createElement("div");
    hdr.className = "category-header";
    hdr.textContent = `Inferred 1-DOF Joints (${inferredJoints.length})`;
    panel.appendChild(hdr);
    for (const inf of inferredJoints) {
      const card = document.createElement("div");
      card.className = "joint-card";
      card.innerHTML = `
        <div class="param-header">
          <span class="section-card-title">${escapeHtml(inf.id)}</span>
          <span class="mini-badge inferred">Inferred ${escapeHtml(inf.kind)}</span>
        </div>
        <div class="section-card-sub">${escapeHtml(inf.parentBody)} → ${escapeHtml(inf.childBody)}</div>
        <div class="param-tag">Mates: ${escapeHtml((inf.mateIds || []).join(", ") || "geometric")}</div>
      `;
      panel.appendChild(card);
    }
  }
}

function renderBomTab() {
  const panel = document.getElementById("tab-bom");
  panel.innerHTML = "";
  const snap = state.snapshot;
  if (!snap) return;

  if (snap.diagnostics.length > 0) {
    const diagWrap = document.createElement("div");
    for (const d of snap.diagnostics) {
      const el = document.createElement("div");
      el.className = `diag-item ${d.severity}`;
      el.textContent = `[${d.code}] ${d.message}`;
      diagWrap.appendChild(el);
    }
    panel.appendChild(diagWrap);
  }

  const actions = document.createElement("div");
  actions.className = "bom-toolbar";
  actions.innerHTML = `<span class="section-card-sub">${snap.bom.length} aggregated BOM lines</span>`;
  const btnGroup = document.createElement("div");
  btnGroup.className = "bom-actions";
  const csvBtn = document.createElement("button");
  csvBtn.className = "btn btn-sm";
  csvBtn.textContent = "CSV";
  csvBtn.title = "Download BOM CSV";
  csvBtn.addEventListener("click", downloadBomCsv);
  const jsonBtn = document.createElement("button");
  jsonBtn.className = "btn btn-sm";
  jsonBtn.textContent = "JSON";
  jsonBtn.title = "Download BOM JSON";
  jsonBtn.addEventListener("click", downloadBomJson);
  btnGroup.appendChild(csvBtn);
  btnGroup.appendChild(jsonBtn);
  actions.appendChild(btnGroup);
  panel.appendChild(actions);

  const table = document.createElement("table");
  table.className = "bom-table";
  table.innerHTML = `
    <thead>
      <tr>
        <th>Part Number</th>
        <th>Description</th>
        <th>Qty</th>
      </tr>
    </thead>
    <tbody></tbody>
  `;
  const tbody = table.querySelector("tbody");
  for (const line of snap.bom) {
    const tr = document.createElement("tr");
    tr.innerHTML = `
      <td class="mono">${escapeHtml(line.partNumber)}<div class="param-tag">${escapeHtml(line.manufacturer || line.category)}</div></td>
      <td>${escapeHtml(line.description)}<div class="param-tag">${escapeHtml(line.sources.join(", "))}</div></td>
      <td class="mono">${formatNumber(line.quantity, 2)} ${escapeHtml(line.unit)}</td>
    `;
    tbody.appendChild(tr);
  }
  panel.appendChild(table);
}

function refreshDrawingPreview() {
  const panel = document.getElementById("tab-drawing");
  if (!panel || !state.runtime || !state.activeMachineId) return;
  const res = state.runtime.renderDrawingSvg(state.activeMachineId);
  if (!res.ok) {
    panel.innerHTML = `<div class="diag-item error">${escapeHtml(res.error || "Drawing SVG generation failed")}</div>`;
    return;
  }
  state.drawingSvg = res.svg;
  state.drawingFilename = res.filename || `${sanitizeFileSlug(state.activeMachineId)}-drawing.svg`;
  panel.innerHTML = `
    <div class="drawing-toolbar">
      <span class="section-card-sub">A3 Multi-View (${escapeHtml(res.format || "A3")})</span>
      <div class="drawing-actions">
        <button type="button" class="btn btn-sm" data-refresh-svg>Refresh</button>
        <button type="button" class="btn btn-sm primary" data-dl-svg>Download SVG</button>
      </div>
    </div>
    <div class="drawing-sheet-frame">${res.svg}</div>
    <div class="param-tag" style="margin-top:6px;">
      Client-side projection via <code>drawingkit</code> (Front / Right / Top / ISO + dimensions + BOM balloons + parts table)
    </div>
  `;
  panel.querySelector("[data-refresh-svg]")?.addEventListener("click", () => refreshDrawingPreview());
  panel.querySelector("[data-dl-svg]")?.addEventListener("click", () => downloadDrawingSvg());
}

function downloadDrawingSvg() {
  if (!state.runtime || !state.activeMachineId) return;
  if (!state.drawingSvg) {
    const res = state.runtime.renderDrawingSvg(state.activeMachineId);
    if (!res.ok) {
      showToast(res.error || "Failed to render drawing SVG");
      return;
    }
    state.drawingSvg = res.svg;
    state.drawingFilename = res.filename || `${sanitizeFileSlug(state.activeMachineId)}-drawing.svg`;
  }
  const filename = state.drawingFilename || `${sanitizeFileSlug(state.activeMachineId)}-drawing.svg`;
  const blob = new Blob([state.drawingSvg], { type: "image/svg+xml;charset=utf-8" });
  triggerBlobDownload(blob, filename);
  showToast(`Exported ${filename}`);
}

function downloadBomJson() {
  if (!state.snapshot) return;
  const payload = {
    machineId: state.snapshot.machine.id,
    title: state.snapshot.machine.title,
    lengthUnit: state.snapshot.machine.lengthUnit,
    bom: state.snapshot.bom,
  };
  const blob = new Blob([JSON.stringify(payload, null, 2) + "\n"], { type: "application/json;charset=utf-8" });
  triggerBlobDownload(blob, `${sanitizeFileSlug(state.snapshot.machine.id)}-bom.json`);
}

function ensurePartPresetsLoaded() {
  if (state.partPresets.length > 0 || !state.runtime) return;
  const res = state.runtime.listPartPresets();
  if (res.ok && Array.isArray(res.presets) && res.presets.length > 0) {
    state.partPresets = res.presets;
    state.partActivePresetId = res.presets[0].id;
    state.partSource = res.presets[0].source;
    state.partParams = {};
    evaluatePartPlayground();
  }
}

/**
 * Lower and mesh the Part Lab source. `interactive` picks the preview level of detail, used while a slider is
 * dragged or text is typed; either way only the ops from the first changed one are rebuilt.
 */
function evaluatePartPlayground({ interactive = false } = {}) {
  if (!state.runtime) return;
  const paramsJson = Object.keys(state.partParams).length > 0 ? JSON.stringify(state.partParams) : null;
  const res = state.runtime.evaluatePartHxon(state.partSource, paramsJson);
  state.partEval = res;
  state.partMesh = null;
  state.partBuild = null;
  state.partBuildError = null;
  state.partDirty = interactive;
  if (res.ok && res.program && state.manifold) {
    const lod = interactive ? FEATURE_GRAPH_FLAGS.LOD_PREVIEW : FEATURE_GRAPH_FLAGS.LOD_QUALITY;
    try {
      // 0 circular segments lets the LOD flag choose.
      const built = state.manifold.executeFeatureGraph(res.program, 0, {
        flags: FEATURE_GRAPH_FLAGS.FACE_OP_IDS | lod,
        useCache: true,
      });
      state.partBuild = {
        interactive,
        compileMs: built.compileMs,
        reusedOps: built.reusedOps,
        opCount: res.program.ops.length,
      };
      state.partMesh = {
        occurrenceId: "playground_part",
        partName: res.name || "Playground Part",
        componentId: "playground.part",
        color: "#38bdf8",
        opacity: 1.0,
        pose: { ox: 0, oy: 0, oz: 0, xx: 1, xy: 0, xz: 0, yx: 0, yy: 1, yz: 0, zx: 0, zy: 0, zz: 1 },
        geometry: built.geometry,
        opFeatures: res.opFeatures,
      };
    } catch (err) {
      console.warn("Part Lab Manifold build failed:", err);
      state.partBuildError = err.message;
    }
  }
  if (state.partPreviewActive) applyPartPlaygroundToViewport(false);
}

function partStatus() {
  const ev = state.partEval;
  if (!ev) return { tone: "", text: "Ready — edit .part.hxon to preview" };
  if (!ev.ok) return { tone: "error", text: ev.error || "Invalid .part.hxon" };
  if (state.partBuildError) return { tone: "error", text: state.partBuildError };
  return { tone: "ok", text: `✓ ${ev.name} · ${ev.opCount} ops · ${(ev.params || []).length} params` };
}

function partBuildPillText() {
  const build = state.partBuild;
  const g = state.partMesh?.geometry;
  if (!build || !g) return "";
  const skipped = g.skippedBrepOps > 0 ? ` · ${g.skippedBrepOps} op(s) skipped` : "";
  return (
    `${build.compileMs.toFixed(1)} ms · ${build.reusedOps}/${build.opCount} cached · ` +
    `${g.watertight ? "watertight" : "not watertight"} · ${g.triangleCount.toLocaleString()} tris · ` +
    `${build.interactive ? "preview" : "quality"}${skipped}`
  );
}

/** Refresh the status line, build pill and STL button without re-rendering the tab under the pointer. */
function updatePlaygroundStatus() {
  const statusEl = document.getElementById("part-eval-status");
  if (statusEl) {
    const status = partStatus();
    statusEl.className = `playground-status ${status.tone}`;
    statusEl.textContent = status.text;
  }
  const pill = document.getElementById("part-build-pill");
  if (pill) {
    pill.textContent = partBuildPillText();
    pill.hidden = pill.textContent === "";
  }
  const stlBtn = document.getElementById("part-stl-btn");
  if (stlBtn) stlBtn.disabled = !state.partMesh;
}

/** Rebuild at preview detail now, or after `delayMs`, and at quality once edits stop. */
function schedulePartPreview(delayMs = 0) {
  clearTimeout(state.partEvalTimer);
  clearTimeout(state.partSettleTimer);
  state.partDirty = true;
  const preview = () => {
    evaluatePartPlayground({ interactive: true });
    updatePlaygroundStatus();
  };
  if (delayMs > 0) state.partEvalTimer = setTimeout(preview, delayMs);
  else preview();
  state.partSettleTimer = setTimeout(settlePartPreview, delayMs + 600);
}

/** Replace a preview-detail mesh with the quality one. */
function settlePartPreview() {
  clearTimeout(state.partEvalTimer);
  clearTimeout(state.partSettleTimer);
  if (!state.partDirty) return;
  evaluatePartPlayground();
  updatePlaygroundStatus();
}

function handleFeatureHover(info) {
  const badge = document.getElementById("feature-badge");
  if (!badge) return;
  badge.hidden = !info;
  badge.textContent = info ? `Hovered: ${featureBadgeText(info)}` : "";
}

/** Select the header line of the clicked feature in the Part Lab editor. */
function handleFeaturePick(info) {
  if (!info?.line) return;
  if (state.activeTab !== "playground") setActiveTab("playground");
  const editor = document.getElementById("part-source-editor");
  if (!editor) return;
  const lines = editor.value.split("\n");
  const start = lines.slice(0, info.line - 1).reduce((sum, line) => sum + line.length + 1, 0);
  editor.focus({ preventScroll: true });
  editor.setSelectionRange(start, start + (lines[info.line - 1] || "").length);
  const lineHeight = parseFloat(getComputedStyle(editor).lineHeight) || 16;
  editor.scrollTop = Math.max(0, (info.line - 3) * lineHeight);
  showToast(`Picked ${featureBadgeText(info)}`);
}

function applyPartPlaygroundToViewport(fitCamera = false) {
  if (!state.viewport) return;
  if (state.partEval?.ok && state.partMesh) {
    const b = state.partEval.bounds || { min: [-60, -60, 0], max: [60, 60, 60] };
    state.viewport.setMovableOccurrences([]);
    state.viewport.setJobOverlay(null, { visible: false, progress: 0 });
    state.viewport.setScene({ bounds: b, occurrences: [], primitives: [], parts: [] }, fitCamera, [state.partMesh]);
  }
  renderHeader();
}

function renderPlaygroundTab() {
  const panel = document.getElementById("tab-playground");
  if (!panel) return;
  ensurePartPresetsLoaded();

  const presetOptions = state.partPresets
    .map((p) => {
      const sel = p.id === state.partActivePresetId ? "selected" : "";
      return `<option value="${escapeHtml(p.id)}" ${sel}>${escapeHtml(p.title)} (${escapeHtml(p.category)})</option>`;
    })
    .join("");

  const ev = state.partEval;
  const status = partStatus();
  const pillText = partBuildPillText();

  const paramsHtml = (ev?.params || [])
    .filter((p) => typeof p.value === "number")
    .map((p) => {
      const val = state.partParams[p.name] !== undefined ? state.partParams[p.name] : p.value;
      const min = p.min !== null && p.min !== undefined ? p.min : 1;
      const max = p.max !== null && p.max !== undefined ? p.max : Math.max(10, val * 2);
      const step = max - min > 40 ? 1 : 0.25;
      return `
        <div class="playground-param-row" data-part-param="${escapeHtml(p.name)}">
          <div class="param-header">
            <span class="param-name">${escapeHtml(p.label)}</span>
            <span class="mono" data-part-val>${formatNumber(val, 2)}${escapeHtml(p.unit || "")}</span>
          </div>
          <input class="joint-slider" type="range" min="${min}" max="${max}" step="${step}" value="${val}" />
        </div>
      `;
    })
    .join("");

  const canStl = Boolean(ev?.ok && state.partMesh);
  panel.innerHTML = `
    <div class="playground-head">
      <label class="job-panel-label" for="part-preset-select">Part Lab Preset (.part.hxon)</label>
      <select id="part-preset-select" class="param-select">${presetOptions}</select>
      <div class="playground-actions">
        <button type="button" id="part-preview-btn" class="btn btn-sm${state.partPreviewActive ? " active" : " primary"}">
          ${state.partPreviewActive ? "Back to Machine" : "Preview in 3D"}
        </button>
        <button type="button" id="part-stl-btn" class="btn btn-sm" ${canStl ? "" : "disabled"}>Download STL</button>
      </div>
    </div>
    <textarea id="part-source-editor" class="playground-editor" spellcheck="false">${escapeHtml(state.partSource)}</textarea>
    <div id="part-eval-status" class="playground-status ${status.tone}">${escapeHtml(status.text)}</div>
    <div id="part-build-pill" class="playground-pill" role="status" ${pillText ? "" : "hidden"}>${escapeHtml(pillText)}</div>
    <div class="playground-params">${paramsHtml}</div>
  `;

  panel.querySelector("#part-preset-select")?.addEventListener("change", (e) => {
    const chosen = state.partPresets.find((p) => p.id === e.target.value);
    if (!chosen) return;
    state.partActivePresetId = chosen.id;
    state.partSource = chosen.source;
    state.partParams = {};
    state.viewport.clearFeaturePin();
    evaluatePartPlayground();
    renderPlaygroundTab();
    if (state.partPreviewActive) applyPartPlaygroundToViewport(true);
  });

  panel.querySelector("#part-preview-btn")?.addEventListener("click", () => {
    if (state.partPreviewActive) {
      state.partPreviewActive = false;
      updateViewportFromSnapshot(state.snapshot, true);
      renderHeader();
    } else {
      evaluatePartPlayground();
      state.partPreviewActive = true;
      applyPartPlaygroundToViewport(true);
    }
    renderPlaygroundTab();
  });

  panel.querySelector("#part-stl-btn")?.addEventListener("click", () => {
    settlePartPreview();
    if (!state.partMesh) return;
    const slug = sanitizeFileSlug(state.partEval?.name || "playground-part");
    const stl = buildBinaryStl([state.partMesh], { name: slug, applyPose: false });
    if (stl.triangleCount === 0) return;
    triggerBlobDownload(new Blob([stl.bytes], { type: "model/stl" }), `${slug}.stl`);
    showToast(`Exported ${slug}.stl (${stl.triangleCount.toLocaleString()} tris)`);
  });

  const editor = panel.querySelector("#part-source-editor");
  editor?.addEventListener("input", () => {
    state.partSource = editor.value;
    state.partParams = {};
    state.viewport.clearFeaturePin();
    schedulePartPreview(90);
  });
  editor?.addEventListener("change", settlePartPreview);

  for (const row of panel.querySelectorAll("[data-part-param]")) {
    const paramName = row.getAttribute("data-part-param");
    const slider = row.querySelector("input[type=range]");
    const valEl = row.querySelector("[data-part-val]");
    const meta = (ev?.params || []).find((p) => p.name === paramName);
    slider?.addEventListener("input", () => {
      const nextVal = parseFloat(slider.value);
      state.partParams[paramName] = nextVal;
      if (valEl) valEl.textContent = `${formatNumber(nextVal, 2)}${meta?.unit || ""}`;
      schedulePartPreview();
    });
    slider?.addEventListener("change", settlePartPreview);
  }
}

/** Sync the section toolbar with the viewport, including the mm readout for the current bounds. */
function updateSectionControls() {
  const { axis, percent, flip } = state.viewport.section;
  for (const btn of document.querySelectorAll("[data-section-axis]")) {
    btn.classList.toggle("active", (btn.dataset.sectionAxis || null) === axis);
  }
  const flipBtn = document.getElementById("section-flip-btn");
  flipBtn.disabled = !axis;
  flipBtn.classList.toggle("active", flip);
  const slider = document.getElementById("section-slider");
  slider.disabled = !axis;
  slider.value = String(percent);
  const offset = state.viewport.getSectionOffsetMm();
  const sign = offset > 0 ? "+" : "";
  document.getElementById("section-readout").textContent =
    offset === null ? "Section off" : `Section ${axis.toUpperCase()} · ${sign}${offset.toFixed(1)} mm`;
}

function setXray(enabled) {
  state.xray = Boolean(enabled);
  document.getElementById("xray-btn").classList.toggle("active", state.xray);
  state.viewport.setXray(state.xray);
}

function bindInspectionUI() {
  // The Canvas 2D fallback has no clip plane or translucency pass.
  if (state.viewport.backend === "canvas2d") {
    document.getElementById("section-controls").hidden = true;
    document.getElementById("xray-btn").hidden = true;
    return;
  }
  for (const btn of document.querySelectorAll("[data-section-axis]")) {
    btn.addEventListener("click", () => {
      state.viewport.setSection({ axis: btn.dataset.sectionAxis || null });
      updateSectionControls();
    });
  }
  document.getElementById("section-flip-btn").addEventListener("click", () => {
    state.viewport.setSection({ flip: !state.viewport.section.flip });
    updateSectionControls();
  });
  document.getElementById("section-slider").addEventListener("input", (e) => {
    state.viewport.setSection({ percent: parseFloat(e.target.value) });
    updateSectionControls();
  });
  document.getElementById("xray-btn").addEventListener("click", () => setXray(!state.xray));
  document.addEventListener("keydown", (e) => {
    if (e.key.toLowerCase() !== "k" || e.ctrlKey || e.metaKey || e.altKey || e.repeat) return;
    const typing = e.target instanceof HTMLElement && e.target.closest("textarea, select, input:not([type=range])");
    if (!typing) setXray(!state.xray);
  });
  updateSectionControls();
}

function setDragMode(enabled) {
  state.dragMode = Boolean(enabled);
  const btn = document.getElementById("drag-mode-btn");
  if (btn) btn.classList.toggle("active", state.dragMode);
  if (state.viewport) state.viewport.setDragMode(state.dragMode);
  renderHeader();
  if (state.activeTab === "joints") renderJointsTab();
}

function handlePartDragStart(occId, grabPoint) {
  if (!state.runtime || !state.activeMachineId) return;
  const res = state.runtime.beginDrag(
    state.activeMachineId,
    occId,
    grabPoint[0],
    grabPoint[1],
    grabPoint[2]
  );
  if (!res.ok) {
    showToast(res.error || `#${occId} cannot be dragged`);
    return;
  }
  state.dragStatus = { active: true, occurrenceId: res.occurrenceId, converged: true, residual: 0 };
  renderHeader();
}

function handlePartDragMove(_occId, dxMm, dyMm, dzMm) {
  if (!state.runtime || !state.activeMachineId) return;
  const next = state.runtime.updateDrag(state.activeMachineId, dxMm, dyMm, dzMm);
  if (!next.ok) return;
  state.snapshot = next;
  state.dragStatus = next.dragStatus || null;
  state.drawingSvg = null;
  updateViewportFromSnapshot(next, false);
  renderHeader();
}

function handlePartDragEnd() {
  if (!state.runtime || !state.activeMachineId) return;
  const next = state.runtime.endDrag(state.activeMachineId);
  state.dragStatus = null;
  if (next.ok) {
    state.snapshot = next;
    state.drawingSvg = null;
    updateViewportFromSnapshot(next, false);
    renderHeader();
    renderJointsTab();
    renderPartInspector();
    syncUrlHash();
  }
}

function refreshCatalogStatuses() {
  const listRes = state.runtime.listMachines();
  if (listRes.ok) {
    state.machines = listRes.machines;
    renderSidebar();
  }
}

function commitOccParam(occId, paramName, rawText) {
  const errKey = `${occId}:${paramName}`;
  const res = state.runtime.setParam(state.activeMachineId, occId, paramName, rawText);
  if (!res.ok) {
    state.fieldErrors.set(errKey, res.error || "Invalid parameter value");
    renderParamsTab();
    return;
  }
  state.fieldErrors.delete(errKey);
  state.snapshot = res;
  updateViewportFromSnapshot(res, false);
  renderHeader();
  renderJobPanel();
  renderParamsTab();
  renderJointsTab();
  renderBomTab();
  renderPartInspector();
  refreshCatalogStatuses();
  syncUrlHash();
}

function commitAssemblyParam(paramName, rawText) {
  const errKey = `assembly:${paramName}`;
  const res = state.runtime.setAssemblyParam(state.activeMachineId, paramName, rawText);
  if (!res.ok) {
    state.fieldErrors.set(errKey, res.error || "Invalid parameter value");
    renderParamsTab();
    return;
  }
  state.fieldErrors.delete(errKey);
  state.snapshot = res;
  updateViewportFromSnapshot(res, false);
  renderHeader();
  renderJobPanel();
  renderParamsTab();
  renderJointsTab();
  renderBomTab();
  renderPartInspector();
  refreshCatalogStatuses();
  syncUrlHash();
}

function selectMachine(machineId) {
  stopJobPlayback();
  state.activeMachineId = machineId;
  state.selectedOccId = null;
  state.dragStatus = null;
  state.drawingSvg = null;
  state.drawingFilename = null;
  state.partPreviewActive = false;
  state.jobProgress = 1.0;
  state.fieldErrors.clear();
  state.collapsedCards.clear();
  state.viewport.setPinnedOccurrence(null);
  const snap = state.runtime.openMachine(machineId);
  if (!snap.ok) {
    alert(`Failed to open ${machineId}: ${snap.error}`);
    return;
  }
  if (!state.defaultSnapshots.has(machineId)) {
    state.defaultSnapshots.set(machineId, snap);
  }
  state.snapshot = snap;
  updateViewportFromSnapshot(snap, true);
  renderSidebar();
  renderHeader();
  renderJobPanel();
  renderParamsTab();
  renderJointsTab();
  renderBomTab();
  renderPartInspector();
  if (state.activeTab === "drawing") refreshDrawingPreview();
  syncUrlHash();
}

function handleViewportPick(occId) {
  selectOccurrence(occId, true);
}

function triggerBlobDownload(blob, filename) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  a.click();
  URL.revokeObjectURL(url);
}

function downloadAssembly() {
  if (!state.snapshot) return;
  const blob = new Blob([state.snapshot.assemblySource], { type: "text/plain;charset=utf-8" });
  triggerBlobDownload(blob, `${state.snapshot.machine.id}.assembly.hxon`);
}

function downloadCamProgram() {
  if (!state.activeMachineId || !state.runtime || !state.snapshot) return;
  const variantId = state.snapshot.projectVariants?.activeVariant || null;
  const res = state.runtime.exportCam(state.activeMachineId, variantId, "auto");
  if (!res.ok) {
    showToast(res.error || "CAM export failed");
    return;
  }
  const filename = res.filename || `${sanitizeFileSlug(state.activeMachineId)}.${res.extension || "txt"}`;
  const blob = new Blob([res.programText || ""], { type: "text/plain;charset=utf-8" });
  triggerBlobDownload(blob, filename);
  const cycleSec = typeof res.estimatedCycleTimeSec === "number" ? ` · ~${res.estimatedCycleTimeSec.toFixed(1)}s` : "";
  showToast(`Exported ${filename} (${res.format}, ${res.lineCount} lines${cycleSec})`);
}

function downloadAssemblyStl() {
  if (!state.snapshot || !state.manifold || state.meshes.length === 0) return;
  const machineId = state.snapshot.machine.id;
  const stl = buildBinaryStl(state.meshes, { name: machineId, applyPose: true });
  if (stl.triangleCount === 0) return;
  const blob = new Blob([stl.bytes], { type: "model/stl" });
  triggerBlobDownload(blob, `${sanitizeFileSlug(machineId)}.stl`);
  showToast(`Exported ${sanitizeFileSlug(machineId)}.stl (${stl.triangleCount.toLocaleString()} tris)`);
}

function downloadPartStl(occId) {
  if (!state.snapshot || !state.manifold || state.meshes.length === 0 || !occId) return;
  const machineId = state.snapshot.machine.id;
  const stl = buildBinaryStl(state.meshes, {
    name: `${machineId}/${occId}`,
    occurrenceId: occId,
    applyPose: true,
  });
  if (stl.triangleCount === 0) return;
  const filename = `${sanitizeFileSlug(machineId)}-${sanitizeFileSlug(occId)}.stl`;
  const blob = new Blob([stl.bytes], { type: "model/stl" });
  triggerBlobDownload(blob, filename);
  showToast(`Exported ${filename} (${stl.triangleCount.toLocaleString()} tris)`);
}

async function copyShareLink() {
  syncUrlHash();
  const href = window.location.href;
  let copied = false;
  try {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
      await navigator.clipboard.writeText(href);
      copied = true;
    }
  } catch (_) {
    copied = false;
  }

  if (!copied) {
    try {
      const ta = document.createElement("textarea");
      ta.value = href;
      ta.setAttribute("readonly", "");
      ta.style.cssText = "position:fixed;top:-9999px;left:-9999px;opacity:0;";
      document.body.appendChild(ta);
      ta.select();
      copied = document.execCommand("copy");
      document.body.removeChild(ta);
    } catch (_) {
      copied = false;
    }
  }

  const btn = document.getElementById("copy-link-btn");
  if (copied) {
    if (btn) {
      btn.textContent = "Copied!";
      btn.classList.add("copied");
      if (state.copyBtnTimer) clearTimeout(state.copyBtnTimer);
      state.copyBtnTimer = setTimeout(() => {
        btn.textContent = "Copy Link";
        btn.classList.remove("copied");
        state.copyBtnTimer = null;
      }, 1800);
    }
    showToast("Copied shareable link!");
  } else {
    showToast("Copy failed — copy the URL from your address bar");
  }
}

function downloadBomCsv() {
  if (!state.snapshot) return;
  const rows = [["PartNumber", "Description", "Quantity", "Unit", "Category", "Manufacturer", "Sources"]];
  for (const l of state.snapshot.bom) {
    rows.push([
      l.partNumber,
      l.description,
      String(l.quantity),
      l.unit,
      l.category,
      l.manufacturer || "",
      l.sources.join("; "),
    ]);
  }
  const csv = rows.map((r) => r.map((v) => `"${String(v).replaceAll('"', '""')}"`).join(",")).join("\n") + "\n";
  const blob = new Blob([csv], { type: "text/csv;charset=utf-8" });
  triggerBlobDownload(blob, `${state.snapshot.machine.id}-bom.csv`);
}

function restoreFromHash(hashString, fallbackMachineId) {
  stopJobPlayback();
  state.applyingHash = true;
  try {
    const decoded = decodeShareHash(hashString);
    const restored = applyShareState(state.runtime, decoded, fallbackMachineId);
    if (!restored.ok) return false;
    if (restored.warnings.length > 0) {
      console.warn("Share URL restore warnings:", restored.warnings);
    }
    state.activeMachineId = restored.machineId;
    state.unitSystem = restored.unitSystem;
    state.jobOverlayVisible = restored.jobOverlayVisible !== false;
    state.jobProgress = 1.0;
    state.selectedOccId = null;
    state.fieldErrors.clear();
    state.collapsedCards.clear();
    if (restored.defaultSnapshot && !state.defaultSnapshots.has(restored.machineId)) {
      state.defaultSnapshots.set(restored.machineId, restored.defaultSnapshot);
    }
    state.snapshot = restored.snapshot;
    state.viewport.setPinnedOccurrence(null);
    updateViewportFromSnapshot(restored.snapshot, true);
    refreshCatalogStatuses();
    renderHeader();
    renderJobPanel();
    renderParamsTab();
    renderJointsTab();
    renderBomTab();
    renderPartInspector();
    return true;
  } finally {
    state.applyingHash = false;
  }
}

function bindUI() {
  document.getElementById("machine-filter").addEventListener("input", (e) => {
    state.filterText = e.target.value;
    renderSidebar();
  });

  document.getElementById("unit-toggle").addEventListener("click", () => {
    state.unitSystem = state.unitSystem === "metric" ? "imperial" : "metric";
    renderHeader();
    renderParamsTab();
    renderJointsTab();
    renderPartInspector();
    syncUrlHash();
  });

  document.getElementById("reset-btn").addEventListener("click", () => {
    if (!state.activeMachineId) return;
    stopJobPlayback();
    state.fieldErrors.clear();
    state.jobOverlayVisible = true;
    state.jobProgress = 1.0;
    const res = state.runtime.resetMachine(state.activeMachineId);
    if (res.ok) {
      state.defaultSnapshots.set(state.activeMachineId, res);
      state.snapshot = res;
      updateViewportFromSnapshot(res, false);
      renderHeader();
      renderJobPanel();
      renderParamsTab();
      renderJointsTab();
      renderBomTab();
      renderPartInspector();
      refreshCatalogStatuses();
      syncUrlHash();
    }
  });

  document.getElementById("copy-link-btn").addEventListener("click", copyShareLink);
  document.getElementById("download-svg-btn")?.addEventListener("click", downloadDrawingSvg);
  document.getElementById("download-stl-btn").addEventListener("click", downloadAssemblyStl);
  document.getElementById("download-btn").addEventListener("click", downloadAssembly);

  const wireBtn = document.getElementById("wireframe-btn");
  wireBtn.addEventListener("click", () => {
    state.wireframe = !state.wireframe;
    wireBtn.classList.toggle("active", state.wireframe);
    state.viewport.setWireframe(state.wireframe);
  });

  const dragBtn = document.getElementById("drag-mode-btn");
  if (dragBtn) {
    dragBtn.addEventListener("click", () => setDragMode(!state.dragMode));
  }

  const jobOverlayBtn = document.getElementById("job-overlay-btn");
  if (jobOverlayBtn) {
    jobOverlayBtn.addEventListener("click", () => {
      setJobOverlayVisible(!state.jobOverlayVisible);
    });
  }

  for (const btn of document.querySelectorAll(".tab-btn")) {
    btn.addEventListener("click", () => setActiveTab(btn.dataset.tab));
  }

  for (const btn of document.querySelectorAll("[data-view]")) {
    btn.addEventListener("click", () => {
      const view = btn.dataset.view;
      if (view === "fit") state.viewport.fit();
      else state.viewport.setPresetView(view);
    });
  }

  window.addEventListener("hashchange", () => {
    if (!state.runtime || state.machines.length === 0) return;
    const fallbackId = state.activeMachineId || state.machines[0]?.id;
    if (restoreFromHash(window.location.hash, fallbackId)) {
      syncUrlHash();
    }
  });
}

async function boot() {
  const loading = document.getElementById("loading");
  try {
    state.viewport = new PreviewViewport(document.getElementById("viewport"), {
      onSelectOccurrence: handleViewportPick,
      onDragStart: handlePartDragStart,
      onDragMove: handlePartDragMove,
      onDragEnd: handlePartDragEnd,
      onFeatureHover: handleFeatureHover,
      onFeaturePick: handleFeaturePick,
    });
    bindUI();
    bindInspectionUI();
    const [cfg, manifold] = await Promise.all([
      loadConfigurator(fetch("./configurator.wasm")),
      loadManifoldEngine(fetch("./manifold-preview.wasm")).catch((err) => {
        console.warn("Manifold WASM unavailable, falling back to primitive preview:", err);
        return null;
      }),
    ]);
    state.runtime = cfg;
    state.manifold = manifold;
    const listRes = state.runtime.listMachines();
    if (!listRes.ok) throw new Error(listRes.error || "Failed to list machines");
    state.machines = listRes.machines;
    renderSidebar();

    const fallbackId = state.machines.find((m) => m.id === "picking-station")?.id || state.machines[0]?.id;
    const rawHash = window.location.hash && window.location.hash.length > 1 ? window.location.hash.slice(1) : "";
    const rawSearch = window.location.search && window.location.search.length > 1 ? window.location.search.slice(1) : "";
    const combinedState = [rawSearch, rawHash].filter(Boolean).join("&");
    if (combinedState) {
      if (!restoreFromHash(`#${combinedState}`, fallbackId) && fallbackId) {
        selectMachine(fallbackId);
      } else {
        syncUrlHash();
      }
    } else if (fallbackId) {
      selectMachine(fallbackId);
    }

    loading.classList.add("hidden");
  } catch (err) {
    loading.textContent = `Error loading configurator: ${err.message} — Run ./machines/web/build.sh first.`;
    console.error(err);
  }
}

boot();
