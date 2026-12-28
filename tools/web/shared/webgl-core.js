/**
 * Shared zero-dependency vector/matrix math, color parsing, shader linking,
 * and RGBA+depth pick FBO helpers for Materia's WebGL 3D browser viewports
 * (`aec/web` and `machines/web`).
 */

export function vecSub(a, b) {
  return [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
}

export function vecCross(a, b) {
  return [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0],
  ];
}

export function vecDot(a, b) {
  return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

export function vecNorm(v) {
  const len = Math.hypot(v[0], v[1], v[2]);
  return len > 1e-9 ? [v[0] / len, v[1] / len, v[2] / len] : [0, 0, 1];
}

/** Parse a `#rgb` or `#rrggbb` hex color into integer `[r, g, b]` in `0..255`. */
export function parseHexColorRgb(hex, fallback = "#64748b") {
  const clean = (hex || fallback).replace("#", "");
  const full = clean.length === 3 ? clean.replace(/(.)/g, "$1$1") : clean;
  const n = parseInt(full, 16);
  if (!Number.isFinite(n)) {
    const fb = fallback.replace("#", "");
    const fn = parseInt(fb.length === 3 ? fb.replace(/(.)/g, "$1$1") : fb, 16);
    return [(fn >> 16) & 255, (fn >> 8) & 255, fn & 255];
  }
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}

/** Parse a `#rgb` or `#rrggbb` hex color into normalized `[r, g, b]` in `0..1`. */
export function parseHexColorFloat(hex, fallback = "#94a3b8") {
  const rgb = parseHexColorRgb(hex, fallback);
  return [rgb[0] / 255, rgb[1] / 255, rgb[2] / 255];
}

/** Column-major 4x4 perspective matrix (WebGL clip space z in `[-1, 1]`). */
export function mat4Perspective(fovYRad, aspect, near, far) {
  const f = 1.0 / Math.tan(fovYRad * 0.5);
  const nf = 1.0 / (near - far);
  const out = new Float32Array(16);
  out[0] = f / aspect;
  out[5] = f;
  out[10] = (far + near) * nf;
  out[11] = -1;
  out[14] = 2 * far * near * nf;
  return out;
}

/** Column-major 4x4 lookAt view matrix. */
export function mat4LookAt(eye, target, up) {
  const f = vecNorm(vecSub(target, eye));
  const s = vecNorm(vecCross(f, up));
  const u = vecCross(s, f);
  const out = new Float32Array(16);
  out[0] = s[0];
  out[1] = u[0];
  out[2] = -f[0];
  out[4] = s[1];
  out[5] = u[1];
  out[6] = -f[1];
  out[8] = s[2];
  out[9] = u[2];
  out[10] = -f[2];
  out[12] = -vecDot(s, eye);
  out[13] = -vecDot(u, eye);
  out[14] = vecDot(f, eye);
  out[15] = 1;
  return out;
}

/** Column-major 4x4 matrix multiply (`out = a * b`). */
export function mat4Mul(a, b) {
  const out = new Float32Array(16);
  for (let col = 0; col < 4; col++) {
    const b0 = b[col * 4 + 0];
    const b1 = b[col * 4 + 1];
    const b2 = b[col * 4 + 2];
    const b3 = b[col * 4 + 3];
    out[col * 4 + 0] = a[0] * b0 + a[4] * b1 + a[8] * b2 + a[12] * b3;
    out[col * 4 + 1] = a[1] * b0 + a[5] * b1 + a[9] * b2 + a[13] * b3;
    out[col * 4 + 2] = a[2] * b0 + a[6] * b1 + a[10] * b2 + a[14] * b3;
    out[col * 4 + 3] = a[3] * b0 + a[7] * b1 + a[11] * b2 + a[15] * b3;
  }
  return out;
}

/** Compile a GLSL shader and throw with the driver info log on failure. */
export function compileShader(gl, type, src) {
  const s = gl.createShader(type);
  gl.shaderSource(s, src);
  gl.compileShader(s);
  if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) {
    const info = gl.getShaderInfoLog(s);
    gl.deleteShader(s);
    throw new Error(`WebGL shader compile failed: ${info}`);
  }
  return s;
}

/** Compile and link a vertex+fragment WebGL program, cleaning up intermediate shaders. */
export function linkProgram(gl, vsSrc, fsSrc) {
  const vs = compileShader(gl, gl.VERTEX_SHADER, vsSrc);
  const fs = compileShader(gl, gl.FRAGMENT_SHADER, fsSrc);
  const prog = gl.createProgram();
  gl.attachShader(prog, vs);
  gl.attachShader(prog, fs);
  gl.linkProgram(prog);
  gl.deleteShader(vs);
  gl.deleteShader(fs);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
    const info = gl.getProgramInfoLog(prog);
    gl.deleteProgram(prog);
    throw new Error(`WebGL program link failed: ${info}`);
  }
  return prog;
}

/**
 * Create or resize a reusable RGBA + DEPTH_COMPONENT16 offscreen picking framebuffer.
 * Returns `{ fbo, tex, depth, width, height }`.
 */
export function ensurePickTarget(gl, target, width, height) {
  if (!gl || width <= 0 || height <= 0) return target;
  if (target && target.fbo && target.width === width && target.height === height) {
    return target;
  }
  const fbo = target && target.fbo ? target.fbo : gl.createFramebuffer();
  const tex = target && target.tex ? target.tex : gl.createTexture();
  const depth = target && target.depth ? target.depth : gl.createRenderbuffer();

  gl.bindTexture(gl.TEXTURE_2D, tex);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, width, height, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);

  gl.bindRenderbuffer(gl.RENDERBUFFER, depth);
  gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT16, width, height);

  gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
  gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
  gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, depth);
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);

  return { fbo, tex, depth, width, height };
}
