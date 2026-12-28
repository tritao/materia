/** 2D drawing sheets: sheet tabs, SVG preview and zoom, and SVG / DXF / PDF export. */

import { el, fmtKb, triggerDownload } from "./format.js";
import { currentDocument, state } from "./state.js";

export function bindDrawings() {
  el("svg-zoom-in").addEventListener("click", () => setSvgZoom(state.svgZoom * 1.2));
  el("svg-zoom-out").addEventListener("click", () => setSvgZoom(state.svgZoom / 1.2));
  el("svg-zoom-reset").addEventListener("click", () => setSvgZoom(1.0));
  el("download-svg-btn").addEventListener("click", () => downloadActiveSheet("svg"));
  el("download-dxf-btn").addEventListener("click", () => downloadActiveSheet("dxf"));
  el("download-pdf-btn").addEventListener("click", () => downloadActiveSheet("pdf"));
}

export function renderDrawings(drawings) {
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

function downloadActiveSheet(format) {
  const drawings = (state.snapshot && state.snapshot.drawings) || [];
  const active = drawings[state.activeSheetIndex];
  const statusEl = el("export-status");
  if (!active || !state.engine) return;
  const t0 = performance.now();
  const res = state.engine.exportSheet({
    ...currentDocument(),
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
  statusEl.textContent = `Exported ${res.filename} (${fmtKb(byteSize)} · ${dt.toFixed(0)} ms)`;
}
