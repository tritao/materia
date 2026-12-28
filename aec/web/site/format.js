/** DOM lookup, HTML escaping, number/text-offset formatting, and browser download helpers. */

const utf8Encoder = new TextEncoder();

export const el = (id) => document.getElementById(id);

export function fmtEur(v) {
  return `€${Math.round(v || 0).toLocaleString("en-US")}`;
}

export function fmtNum(v, digits = 1) {
  return Number(v || 0).toFixed(digits);
}

export function fmtKb(bytes) {
  return `${(bytes / 1024).toFixed(1)} KB`;
}

export function escapeHtml(s) {
  return String(s ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

/** 1-based line and 1-based Unicode code-point column from a textarea's UTF-16 selectionStart. */
export function getCursorLineCol(text, utf16Offset) {
  const before = text.slice(0, Math.max(0, utf16Offset));
  const lines = before.split("\n");
  const line = lines.length;
  const currentLine = lines[lines.length - 1] || "";
  const column = Array.from(currentLine).length + 1;
  return { line, column };
}

/** Convert 1-based (line, code-point column) into a JS UTF-16 string offset. */
export function lineColToUtf16(text, line, column = 1) {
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
export function byteOffsetToUtf16(text, byteOffset) {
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

/** Save `content` as a file without a server round-trip and return its byte size. */
export function triggerDownload(content, mimeType, filename, encoding = "utf-8") {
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
