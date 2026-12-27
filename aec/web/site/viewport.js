/**
 * Zero-dependency WebGL 3D architectural viewport for Materia AEC (`aec/web`).
 *
 * Renders pure-data boxes (walls, slabs, openings, cabinets, steel OBBs), indexed triangle meshes
 * (pitched/gable/hip roofs, gable walls, dormers, flues, stairs), and 3D MEP conduit/pipe tubes
 * at 60 fps with layer/storey/cut-roof filtering and pixel-accurate FBO element click-picking.
 */

function vecSub(a, b) {
  return [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
}

function vecCross(a, b) {
  return [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0],
  ];
}

function vecDot(a, b) {
  return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

function vecNorm(v) {
  const len = Math.hypot(v[0], v[1], v[2]);
  return len > 1e-9 ? [v[0] / len, v[1] / len, v[2] / len] : [0, 0, 1];
}

function parseHexColor(hex) {
  const clean = (hex || "#94a3b8").replace("#", "");
  const full = clean.length === 3 ? clean.replace(/(.)/g, "$1$1") : clean;
  const n = parseInt(full, 16);
  if (!Number.isFinite(n)) return [0.58, 0.64, 0.72];
  return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
}

function mat4Perspective(fovYRad, aspect, near, far) {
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

function mat4LookAt(eye, target, up) {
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

function mat4Mul(a, b) {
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

const SOLID_VS = `
precision highp float;
attribute vec3 aPosition;
attribute vec3 aNormal;
attribute vec3 aColor;
attribute float aPickId;
uniform mat4 uViewProj;
uniform float uSelectedId;
varying vec3 vNormal;
varying vec3 vColor;
varying vec3 vWorldPos;
varying float vSelected;
void main() {
  vWorldPos = aPosition;
  vNormal = aNormal;
  vColor = aColor;
  vSelected = abs(aPickId - uSelectedId) < 0.5 && uSelectedId > 0.5 ? 1.0 : 0.0;
  gl_Position = uViewProj * vec4(aPosition, 1.0);
}
`;

const SOLID_FS = `
precision highp float;
varying vec3 vNormal;
varying vec3 vColor;
varying vec3 vWorldPos;
varying float vSelected;
uniform float uOpacity;
uniform vec3 uEyePos;
void main() {
  vec3 N = normalize(gl_FrontFacing ? vNormal : -vNormal);
  vec3 V = normalize(uEyePos - vWorldPos);
  vec3 keyDir = normalize(vec3(0.45, -0.55, 0.72));
  vec3 fillDir = normalize(vec3(-0.60, 0.42, 0.35));

  float hemi = 0.5 * N.z + 0.5;
  vec3 ambient = mix(vec3(0.24, 0.28, 0.36), vec3(0.84, 0.90, 0.96), hemi) * 0.44;
  float dKey = max(dot(N, keyDir), 0.0);
  float dFill = max(dot(N, fillDir), 0.0);
  vec3 diffuse = vec3(0.62) * dKey + vec3(0.22, 0.26, 0.32) * dFill;

  vec3 H = normalize(keyDir + V);
  float spec = pow(max(dot(N, H), 0.0), 32.0) * 0.14;

  vec3 base = mix(vColor, vec3(0.22, 0.74, 0.97), vSelected * 0.72);
  vec3 lit = base * (ambient + diffuse) + vec3(spec) + vec3(0.10, 0.22, 0.34) * vSelected;
  gl_FragColor = vec4(clamp(lit, 0.0, 1.0), uOpacity);
}
`;

const PICK_VS = `
precision highp float;
attribute vec3 aPosition;
attribute float aPickId;
uniform mat4 uViewProj;
varying float vPickId;
void main() {
  vPickId = aPickId;
  gl_Position = uViewProj * vec4(aPosition, 1.0);
}
`;

const PICK_FS = `
precision highp float;
varying float vPickId;
void main() {
  float id = floor(vPickId + 0.5);
  float r = mod(id, 256.0) / 255.0;
  float g = mod(floor(id / 256.0), 256.0) / 255.0;
  float b = mod(floor(id / 65536.0), 256.0) / 255.0;
  gl_FragColor = vec4(r, g, b, 1.0);
}
`;

const LINE_VS = `
precision highp float;
attribute vec3 aPosition;
attribute vec3 aColor;
uniform mat4 uViewProj;
varying vec3 vColor;
void main() {
  vColor = aColor;
  gl_Position = uViewProj * vec4(aPosition, 1.0);
}
`;

const LINE_FS = `
precision highp float;
varying vec3 vColor;
uniform float uAlpha;
void main() {
  gl_FragColor = vec4(vColor, uAlpha);
}
`;

function compileShader(gl, type, src) {
  const s = gl.createShader(type);
  gl.shaderSource(s, src);
  gl.compileShader(s);
  if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) {
    throw new Error(gl.getShaderInfoLog(s) || "Shader compile error");
  }
  return s;
}

function linkProgram(gl, vsSrc, fsSrc) {
  const p = gl.createProgram();
  gl.attachShader(p, compileShader(gl, gl.VERTEX_SHADER, vsSrc));
  gl.attachShader(p, compileShader(gl, gl.FRAGMENT_SHADER, fsSrc));
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) {
    throw new Error(gl.getProgramInfoLog(p) || "Program link error");
  }
  return p;
}

// 12 triangles (36 verts) of a unit box [-1, 1]^3 with face normals.
const UNIT_BOX_FACES = [
  { n: [1, 0, 0], v: [[1, -1, -1], [1, 1, -1], [1, 1, 1], [1, -1, 1]] },
  { n: [-1, 0, 0], v: [[-1, 1, -1], [-1, -1, -1], [-1, -1, 1], [-1, 1, 1]] },
  { n: [0, 1, 0], v: [[1, 1, -1], [-1, 1, -1], [-1, 1, 1], [1, 1, 1]] },
  { n: [0, -1, 0], v: [[-1, -1, -1], [1, -1, -1], [1, -1, 1], [-1, -1, 1]] },
  { n: [0, 0, 1], v: [[-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]] },
  { n: [0, 0, -1], v: [[-1, 1, -1], [1, 1, -1], [1, -1, -1], [-1, -1, -1]] },
];

const BOX_EDGES = [
  [[-1, -1, -1], [1, -1, -1]], [[1, -1, -1], [1, 1, -1]], [[1, 1, -1], [-1, 1, -1]], [[-1, 1, -1], [-1, -1, -1]],
  [[-1, -1, 1], [1, -1, 1]], [[1, -1, 1], [1, 1, 1]], [[1, 1, 1], [-1, 1, 1]], [[-1, 1, 1], [-1, -1, 1]],
  [[-1, -1, -1], [-1, -1, 1]], [[1, -1, -1], [1, -1, 1]], [[1, 1, -1], [1, 1, 1]], [[-1, 1, -1], [-1, 1, 1]],
];

function appendTri(buf, p0, p1, p2, n, rgb, pickId) {
  buf.push(
    p0[0], p0[1], p0[2], n[0], n[1], n[2], rgb[0], rgb[1], rgb[2], pickId,
    p1[0], p1[1], p1[2], n[0], n[1], n[2], rgb[0], rgb[1], rgb[2], pickId,
    p2[0], p2[1], p2[2], n[0], n[1], n[2], rgb[0], rgb[1], rgb[2], pickId
  );
}

function appendBoxGeometry(solidBuf, wireBuf, box, pickId) {
  const c = box.c;
  const h = box.h;
  const a = box.a;
  const rgb = parseHexColor(box.color);

  const ax = a ? [a[0], a[1], a[2]] : [1, 0, 0];
  const ay = a ? [a[3], a[4], a[5]] : [0, 1, 0];
  const az = a ? [a[6], a[7], a[8]] : [0, 0, 1];

  const xform = (u) => [
    c[0] + ax[0] * u[0] * h[0] + ay[0] * u[1] * h[1] + az[0] * u[2] * h[2],
    c[1] + ax[1] * u[0] * h[0] + ay[1] * u[1] * h[1] + az[1] * u[2] * h[2],
    c[2] + ax[2] * u[0] * h[0] + ay[2] * u[1] * h[1] + az[2] * u[2] * h[2],
  ];
  const xnorm = (n) => vecNorm([
    ax[0] * n[0] + ay[0] * n[1] + az[0] * n[2],
    ax[1] * n[0] + ay[1] * n[1] + az[1] * n[2],
    ax[2] * n[0] + ay[2] * n[1] + az[2] * n[2],
  ]);

  for (const f of UNIT_BOX_FACES) {
    const n = xnorm(f.n);
    const p0 = xform(f.v[0]);
    const p1 = xform(f.v[1]);
    const p2 = xform(f.v[2]);
    const p3 = xform(f.v[3]);
    appendTri(solidBuf, p0, p1, p2, n, rgb, pickId);
    appendTri(solidBuf, p0, p2, p3, n, rgb, pickId);
  }
  if (wireBuf) {
    for (const [u0, u1] of BOX_EDGES) {
      const p0 = xform(u0);
      const p1 = xform(u1);
      wireBuf.push(p0[0], p0[1], p0[2], 0.15, 0.22, 0.32, p1[0], p1[1], p1[2], 0.15, 0.22, 0.32);
    }
  }
}

function appendMeshGeometry(solidBuf, wireBuf, mesh, pickId) {
  const pos = mesh.positions;
  const idx = mesh.indices;
  const rgb = parseHexColor(mesh.color);
  for (let i = 0; i < idx.length; i += 3) {
    const i0 = idx[i] * 3;
    const i1 = idx[i + 1] * 3;
    const i2 = idx[i + 2] * 3;
    const p0 = [pos[i0], pos[i0 + 1], pos[i0 + 2]];
    const p1 = [pos[i1], pos[i1 + 1], pos[i1 + 2]];
    const p2 = [pos[i2], pos[i2 + 1], pos[i2 + 2]];
    const n = vecNorm(vecCross(vecSub(p1, p0), vecSub(p2, p0)));
    appendTri(solidBuf, p0, p1, p2, n, rgb, pickId);
    if (wireBuf) {
      wireBuf.push(
        p0[0], p0[1], p0[2], 0.14, 0.20, 0.30, p1[0], p1[1], p1[2], 0.14, 0.20, 0.30,
        p1[0], p1[1], p1[2], 0.14, 0.20, 0.30, p2[0], p2[1], p2[2], 0.14, 0.20, 0.30,
        p2[0], p2[1], p2[2], 0.14, 0.20, 0.30, p0[0], p0[1], p0[2], 0.14, 0.20, 0.30
      );
    }
  }
}

function appendPipeGeometry(solidBuf, pipe, pickId) {
  const a = pipe.a;
  const b = pipe.b;
  const dir = vecSub(b, a);
  const len = Math.hypot(dir[0], dir[1], dir[2]);
  if (len < 1e-3) return;
  const z = [dir[0] / len, dir[1] / len, dir[2] / len];
  const seed = Math.abs(z[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0];
  const x = vecNorm(vecCross(seed, z));
  const y = vecCross(z, x);
  const r = Math.max(18, (pipe.diameter || 20) * 0.75);
  const rgb = parseHexColor(pipe.color);
  const segs = 8;

  for (let i = 0; i < segs; i++) {
    const t0 = (i / segs) * Math.PI * 2;
    const t1 = ((i + 1) / segs) * Math.PI * 2;
    const c0 = Math.cos(t0), s0 = Math.sin(t0);
    const c1 = Math.cos(t1), s1 = Math.sin(t1);
    const n = vecNorm([
      (x[0] * (c0 + c1) + y[0] * (s0 + s1)) * 0.5,
      (x[1] * (c0 + c1) + y[1] * (s0 + s1)) * 0.5,
      (x[2] * (c0 + c1) + y[2] * (s0 + s1)) * 0.5,
    ]);
    const p00 = [a[0] + r * (x[0] * c0 + y[0] * s0), a[1] + r * (x[1] * c0 + y[1] * s0), a[2] + r * (x[2] * c0 + y[2] * s0)];
    const p01 = [a[0] + r * (x[0] * c1 + y[0] * s1), a[1] + r * (x[1] * c1 + y[1] * s1), a[2] + r * (x[2] * c1 + y[2] * s1)];
    const p10 = [b[0] + r * (x[0] * c0 + y[0] * s0), b[1] + r * (x[1] * c0 + y[1] * s0), b[2] + r * (x[2] * c0 + y[2] * s0)];
    const p11 = [b[0] + r * (x[0] * c1 + y[0] * s1), b[1] + r * (x[1] * c1 + y[1] * s1), b[2] + r * (x[2] * c1 + y[2] * s1)];
    appendTri(solidBuf, p00, p01, p11, n, rgb, pickId);
    appendTri(solidBuf, p00, p11, p10, n, rgb, pickId);
  }
}

export class AecViewport {
  constructor(canvas, onSelect) {
    this.canvas = canvas;
    this.onSelect = onSelect;
    this.gl = canvas.getContext("webgl", { antialias: true, preserveDrawingBuffer: false });
    this.scene = null;
    this.layers = {
      architecture: true,
      openings: true,
      interiors: true,
      framing: true,
      mep: true,
    };
    this.cutRoof = false;
    this.storeyFilter = "all";
    this.wireframe = false;
    this.selectedPickId = 0;
    this.pickMap = new Map();

    // Orbit camera (mm, Z-up)
    this.target = [5000, 4500, 1800];
    this.distance = 18000;
    this.yaw = -0.68;
    this.pitch = 0.52;

    this.opaqueVbo = null;
    this.opaqueVerts = 0;
    this.transVbo = null;
    this.transVerts = 0;
    this.wireVbo = null;
    this.wireVerts = 0;
    this.gridVbo = null;
    this.gridVerts = 0;

    if (this.gl) {
      this._initGl();
    }
    this._bindEvents();
    this.resize();
  }

  _initGl() {
    const gl = this.gl;
    this.solidProg = linkProgram(gl, SOLID_VS, SOLID_FS);
    this.pickProg = linkProgram(gl, PICK_VS, PICK_FS);
    this.lineProg = linkProgram(gl, LINE_VS, LINE_FS);

    this.pickFbo = gl.createFramebuffer();
    this.pickTex = gl.createTexture();
    this.pickDepth = gl.createRenderbuffer();
    this._resizePickBuffer(1, 1);
  }

  _resizePickBuffer(w, h) {
    const gl = this.gl;
    if (!gl || w <= 0 || h <= 0) return;
    this.pickW = w;
    this.pickH = h;
    gl.bindTexture(gl.TEXTURE_2D, this.pickTex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);

    gl.bindRenderbuffer(gl.RENDERBUFFER, this.pickDepth);
    gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT16, w, h);

    gl.bindFramebuffer(gl.FRAMEBUFFER, this.pickFbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, this.pickTex, 0);
    gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, this.pickDepth);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  }

  resize() {
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = Math.max(1, Math.floor(this.canvas.clientWidth * dpr));
    const h = Math.max(1, Math.floor(this.canvas.clientHeight * dpr));
    if (this.canvas.width !== w || this.canvas.height !== h) {
      this.canvas.width = w;
      this.canvas.height = h;
      this._resizePickBuffer(w, h);
    }
    this.render();
  }

  setScene(scene, resetCamera = false) {
    this.scene = scene;
    this.selectedPickId = 0;
    this._rebuildGrid();
    this.rebuildBuffers();
    if (resetCamera) this.fit();
    else this.render();
  }

  setLayer(name, visible) {
    this.layers[name] = visible;
    this.rebuildBuffers();
    this.render();
  }

  setCutRoof(cut) {
    this.cutRoof = cut;
    this.rebuildBuffers();
    this.render();
  }

  setStoreyFilter(storeyId) {
    this.storeyFilter = storeyId;
    this.rebuildBuffers();
    this.render();
  }

  setWireframe(enabled) {
    this.wireframe = enabled;
    this.render();
  }

  /** Highlight the first visible 3D element matching an HXON `#id` (without `#`). */
  selectByBlockId(blockId) {
    if (!blockId) {
      this.selectedPickId = 0;
      this.render();
      return null;
    }
    const needle = String(blockId).replace(/^#/, "");
    for (const [pickId, info] of this.pickMap.entries()) {
      const raw = String(info.id || "");
      if (raw === needle || raw.split(":").includes(needle)) {
        this.selectedPickId = pickId;
        this.render();
        return info;
      }
    }
    return null;
  }

  _isVisible(item) {
    if (!this.layers[item.layer]) return false;
    if (this.cutRoof && item.isRoof) return false;
    if (this.storeyFilter !== "all" && item.storey && item.storey !== this.storeyFilter) return false;
    return true;
  }

  rebuildBuffers() {
    const gl = this.gl;
    if (!gl || !this.scene) return;
    this.pickMap.clear();
    const opaque = [];
    const trans = [];
    const wire = [];
    let nextPick = 1;

    for (const b of this.scene.boxes || []) {
      if (!this._isVisible(b)) continue;
      const pickId = nextPick++;
      this.pickMap.set(pickId, {
        id: b.id,
        label: b.label,
        kind: b.kind,
        layer: b.layer,
        storey: b.storey || "—",
        sizeMm: b.h ? `${Math.round(b.h[0] * 2)} × ${Math.round(b.h[1] * 2)} × ${Math.round(b.h[2] * 2)} mm` : "",
      });
      const isTrans = typeof b.opacity === "number" && b.opacity < 0.95;
      appendBoxGeometry(isTrans ? trans : opaque, b.layer === "framing" ? null : wire, b, pickId);
    }

    for (const m of this.scene.meshes || []) {
      if (!this._isVisible(m)) continue;
      const pickId = nextPick++;
      this.pickMap.set(pickId, {
        id: m.id,
        label: m.label,
        kind: m.kind,
        layer: m.layer,
        storey: m.storey || "—",
        sizeMm: `${Math.floor((m.indices ? m.indices.length : 0) / 3)} triangles`,
      });
      const isTrans = typeof m.opacity === "number" && m.opacity < 0.95;
      appendMeshGeometry(isTrans ? trans : opaque, wire, m, pickId);
    }

    for (const p of this.scene.pipes || []) {
      if (!this._isVisible(p)) continue;
      const pickId = nextPick++;
      const len = Math.round(Math.hypot(p.b[0] - p.a[0], p.b[1] - p.a[1], p.b[2] - p.a[2]));
      this.pickMap.set(pickId, {
        id: p.id,
        label: p.label,
        kind: p.kind,
        layer: p.layer,
        storey: p.storey || "—",
        sizeMm: `Ø${p.diameter} mm · L=${len} mm (${p.system})`,
      });
      appendPipeGeometry(opaque, p, pickId);
    }

    this.opaqueVbo = this._uploadBuffer(this.opaqueVbo, new Float32Array(opaque));
    this.opaqueVerts = opaque.length / 10;
    this.transVbo = this._uploadBuffer(this.transVbo, new Float32Array(trans));
    this.transVerts = trans.length / 10;
    this.wireVbo = this._uploadBuffer(this.wireVbo, new Float32Array(wire));
    this.wireVerts = wire.length / 6;

    return {
      triangles: Math.floor((this.opaqueVerts + this.transVerts) / 3),
      elements: nextPick - 1,
    };
  }

  _rebuildGrid() {
    const gl = this.gl;
    if (!gl || !this.scene || !this.scene.bounds) return;
    const min = this.scene.bounds.min;
    const max = this.scene.bounds.max;
    const cx = (min[0] + max[0]) * 0.5;
    const cy = (min[1] + max[1]) * 0.5;
    const span = Math.max(max[0] - min[0], max[1] - min[1], 10000);
    const half = Math.ceil((span * 0.85) / 1000) * 1000;
    const step = span > 20000 ? 2000 : 1000;
    const z = Math.min(min[2] - 10, -10);
    const verts = [];

    for (let x = Math.floor((cx - half) / step) * step; x <= cx + half; x += step) {
      verts.push(x, cy - half, z, 0.16, 0.22, 0.34, x, cy + half, z, 0.16, 0.22, 0.34);
    }
    for (let y = Math.floor((cy - half) / step) * step; y <= cy + half; y += step) {
      verts.push(cx - half, y, z, 0.16, 0.22, 0.34, cx + half, y, z, 0.16, 0.22, 0.34);
    }
    // XYZ origin axes (2m)
    const axisLen = 2000;
    verts.push(0, 0, 5, 0.94, 0.27, 0.27, axisLen, 0, 5, 0.94, 0.27, 0.27);
    verts.push(0, 0, 5, 0.13, 0.77, 0.37, 0, axisLen, 5, 0.13, 0.77, 0.37);
    verts.push(0, 0, 5, 0.22, 0.74, 0.97, 0, 0, axisLen, 0.22, 0.74, 0.97);

    this.gridVbo = this._uploadBuffer(this.gridVbo, new Float32Array(verts));
    this.gridVerts = verts.length / 6;
  }

  _uploadBuffer(existing, data) {
    const gl = this.gl;
    const buf = existing || gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
    return buf;
  }

  fit() {
    if (!this.scene || !this.scene.bounds) return;
    const min = this.scene.bounds.min;
    const max = this.scene.bounds.max;
    this.target = [(min[0] + max[0]) * 0.5, (min[1] + max[1]) * 0.5, (min[2] + max[2]) * 0.45];
    const diag = Math.hypot(max[0] - min[0], max[1] - min[1], max[2] - min[2]);
    this.distance = Math.max(4000, diag * 1.18);
    this.render();
  }

  setViewPreset(view) {
    if (view === "fit") {
      this.fit();
      return;
    }
    if (view === "iso") {
      this.yaw = -0.68;
      this.pitch = 0.52;
    } else if (view === "top") {
      this.yaw = -Math.PI / 2;
      this.pitch = 1.48;
    } else if (view === "front") {
      this.yaw = -Math.PI / 2;
      this.pitch = 0.08;
    } else if (view === "side") {
      this.yaw = 0.0;
      this.pitch = 0.08;
    }
    this.fit();
  }

  _cameraMatrices() {
    const eye = [
      this.target[0] + this.distance * Math.cos(this.pitch) * Math.cos(this.yaw),
      this.target[1] + this.distance * Math.cos(this.pitch) * Math.sin(this.yaw),
      this.target[2] + this.distance * Math.sin(this.pitch),
    ];
    const aspect = Math.max(0.1, this.canvas.width / Math.max(1, this.canvas.height));
    const near = Math.max(20, this.distance * 0.005);
    const far = Math.max(200000, this.distance * 8);
    const proj = mat4Perspective(Math.PI / 4, aspect, near, far);
    const view = mat4LookAt(eye, this.target, [0, 0, 1]);
    return { eye, viewProj: mat4Mul(proj, view) };
  }

  render() {
    const gl = this.gl;
    if (!gl) return;
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, this.canvas.width, this.canvas.height);
    gl.clearColor(0.043, 0.067, 0.125, 1.0);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LEQUAL);

    const { eye, viewProj } = this._cameraMatrices();

    // 1. Floor grid & XYZ axes
    if (this.gridVbo && this.gridVerts > 0) {
      this._drawLines(this.gridVbo, this.gridVerts, viewProj, 0.85);
    }

    // 2. Opaque geometry
    if (this.opaqueVbo && this.opaqueVerts > 0) {
      gl.disable(gl.BLEND);
      gl.depthMask(true);
      this._drawSolid(this.opaqueVbo, this.opaqueVerts, viewProj, eye, 1.0);
    }

    // 3. Optional wireframe overlay
    if (this.wireframe && this.wireVbo && this.wireVerts > 0) {
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      this._drawLines(this.wireVbo, this.wireVerts, viewProj, 0.55);
    }

    // 4. Transparent geometry (glazing, shower screens)
    if (this.transVbo && this.transVerts > 0) {
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);
      this._drawSolid(this.transVbo, this.transVerts, viewProj, eye, 0.45);
      gl.depthMask(true);
      gl.disable(gl.BLEND);
    }
  }

  _drawSolid(vbo, count, viewProj, eye, opacity) {
    const gl = this.gl;
    const p = this.solidProg;
    gl.useProgram(p);
    gl.uniformMatrix4fv(gl.getUniformLocation(p, "uViewProj"), false, viewProj);
    gl.uniform3fv(gl.getUniformLocation(p, "uEyePos"), eye);
    gl.uniform1f(gl.getUniformLocation(p, "uOpacity"), opacity);
    gl.uniform1f(gl.getUniformLocation(p, "uSelectedId"), this.selectedPickId);

    gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
    const stride = 10 * 4;
    const locPos = gl.getAttribLocation(p, "aPosition");
    const locNorm = gl.getAttribLocation(p, "aNormal");
    const locCol = gl.getAttribLocation(p, "aColor");
    const locPick = gl.getAttribLocation(p, "aPickId");

    gl.enableVertexAttribArray(locPos);
    gl.vertexAttribPointer(locPos, 3, gl.FLOAT, false, stride, 0);
    gl.enableVertexAttribArray(locNorm);
    gl.vertexAttribPointer(locNorm, 3, gl.FLOAT, false, stride, 12);
    gl.enableVertexAttribArray(locCol);
    gl.vertexAttribPointer(locCol, 3, gl.FLOAT, false, stride, 24);
    gl.enableVertexAttribArray(locPick);
    gl.vertexAttribPointer(locPick, 1, gl.FLOAT, false, stride, 36);

    gl.drawArrays(gl.TRIANGLES, 0, count);
  }

  _drawLines(vbo, count, viewProj, alpha) {
    const gl = this.gl;
    const p = this.lineProg;
    gl.useProgram(p);
    gl.uniformMatrix4fv(gl.getUniformLocation(p, "uViewProj"), false, viewProj);
    gl.uniform1f(gl.getUniformLocation(p, "uAlpha"), alpha);

    gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
    const stride = 6 * 4;
    const locPos = gl.getAttribLocation(p, "aPosition");
    const locCol = gl.getAttribLocation(p, "aColor");
    gl.enableVertexAttribArray(locPos);
    gl.vertexAttribPointer(locPos, 3, gl.FLOAT, false, stride, 0);
    gl.enableVertexAttribArray(locCol);
    gl.vertexAttribPointer(locCol, 3, gl.FLOAT, false, stride, 12);
    gl.drawArrays(gl.LINES, 0, count);
  }

  pickAt(clientX, clientY) {
    const gl = this.gl;
    if (!gl || !this.pickFbo) return null;
    const rect = this.canvas.getBoundingClientRect();
    const dpr = this.canvas.width / Math.max(1, rect.width);
    const px = Math.floor((clientX - rect.left) * dpr);
    const py = this.canvas.height - 1 - Math.floor((clientY - rect.top) * dpr);
    if (px < 0 || py < 0 || px >= this.canvas.width || py >= this.canvas.height) return null;

    const { viewProj } = this._cameraMatrices();
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.pickFbo);
    gl.viewport(0, 0, this.pickW, this.pickH);
    gl.clearColor(0, 0, 0, 1);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST);
    gl.disable(gl.BLEND);

    const p = this.pickProg;
    gl.useProgram(p);
    gl.uniformMatrix4fv(gl.getUniformLocation(p, "uViewProj"), false, viewProj);

    const drawPickVbo = (vbo, count) => {
      if (!vbo || count <= 0) return;
      gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
      const stride = 10 * 4;
      const locPos = gl.getAttribLocation(p, "aPosition");
      const locPick = gl.getAttribLocation(p, "aPickId");
      gl.enableVertexAttribArray(locPos);
      gl.vertexAttribPointer(locPos, 3, gl.FLOAT, false, stride, 0);
      gl.enableVertexAttribArray(locPick);
      gl.vertexAttribPointer(locPick, 1, gl.FLOAT, false, stride, 36);
      gl.drawArrays(gl.TRIANGLES, 0, count);
    };

    drawPickVbo(this.opaqueVbo, this.opaqueVerts);
    drawPickVbo(this.transVbo, this.transVerts);

    const pixel = new Uint8Array(4);
    gl.readPixels(px, py, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);

    const id = pixel[0] + pixel[1] * 256 + pixel[2] * 65536;
    this.selectedPickId = id;
    this.render();
    return this.pickMap.get(id) || null;
  }

  _bindEvents() {
    let dragging = false;
    let panning = false;
    let moved = false;
    let lastX = 0;
    let lastY = 0;

    this.canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    this.canvas.addEventListener("pointerdown", (e) => {
      dragging = true;
      panning = e.shiftKey || e.button === 2;
      moved = false;
      lastX = e.clientX;
      lastY = e.clientY;
      this.canvas.setPointerCapture(e.pointerId);
    });
    this.canvas.addEventListener("pointermove", (e) => {
      if (!dragging) return;
      const dx = e.clientX - lastX;
      const dy = e.clientY - lastY;
      if (Math.hypot(dx, dy) > 2) moved = true;
      lastX = e.clientX;
      lastY = e.clientY;

      if (panning) {
        const scale = this.distance * 0.0014;
        const right = [-Math.sin(this.yaw), Math.cos(this.yaw), 0];
        const up = [
          -Math.sin(this.pitch) * Math.cos(this.yaw),
          -Math.sin(this.pitch) * Math.sin(this.yaw),
          Math.cos(this.pitch),
        ];
        this.target[0] -= (right[0] * dx - up[0] * dy) * scale;
        this.target[1] -= (right[1] * dx - up[1] * dy) * scale;
        this.target[2] -= (right[2] * dx - up[2] * dy) * scale;
      } else {
        this.yaw -= dx * 0.007;
        this.pitch = Math.max(-1.45, Math.min(1.52, this.pitch + dy * 0.007));
      }
      this.render();
    });
    this.canvas.addEventListener("pointerup", (e) => {
      if (!dragging) return;
      dragging = false;
      this.canvas.releasePointerCapture(e.pointerId);
      if (!moved && typeof this.onSelect === "function") {
        this.onSelect(this.pickAt(e.clientX, e.clientY));
      }
    });
    this.canvas.addEventListener("wheel", (e) => {
      e.preventDefault();
      const factor = e.deltaY > 0 ? 1.12 : 0.89;
      this.distance = Math.max(1500, Math.min(180000, this.distance * factor));
      this.render();
    }, { passive: false });

    window.addEventListener("resize", () => this.resize());
  }
}
