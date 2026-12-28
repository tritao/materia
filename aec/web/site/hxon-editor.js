/** Live HXON editor: HxonAssist completions, hover, diagnostics, and the `#id` symbol outline. */

import { byteOffsetToUtf16, el, escapeHtml, getCursorLineCol, lineColToUtf16 } from "./format.js";
import { state } from "./state.js";

let hooks = null;

/**
 * Wire the editor pane. `editorHooks` supplies the app actions it triggers:
 * `evaluate()`, `scheduleEval(delayMs)`, `focusSymbol(blockId)`, and `switchStage(stage)`.
 */
export function bindEditor(editorHooks) {
  hooks = editorHooks;
  const editor = el("hxon-editor");
  el("apply-hxon-btn").addEventListener("click", () => hooks.evaluate());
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
    hooks.focusSymbol(sym.id);
  });

  editor.addEventListener("input", () => {
    updateCursorChip();
    scheduleAssist(140, state.completionOpen);
    if (state.autoEval) hooks.scheduleEval(450);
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
      hooks.evaluate();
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
}

function scheduleAssist(delayMs, openPopup) {
  if (state.assistTimer) clearTimeout(state.assistTimer);
  state.assistTimer = setTimeout(() => {
    state.assistTimer = null;
    refreshAssist(openPopup);
  }, delayMs);
}

function updateCursorChip() {
  const editor = el("hxon-editor");
  const pos = getCursorLineCol(editor.value, editor.selectionStart || 0);
  el("editor-cursor").textContent = `Ln ${pos.line}, Col ${pos.column}`;
  return pos;
}

export function refreshAssist(openPopup = false) {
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

export function closeCompletions() {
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
  if (state.autoEval) hooks.scheduleEval(400);
}

export function jumpToLine(line, column = 1) {
  if (state.activeStage !== "hxon") hooks.switchStage("hxon");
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
