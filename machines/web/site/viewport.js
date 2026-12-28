/**
 * Zero-dependency WebGL 3D viewport (with automatic Canvas 2D fallback) for Materia's
 * real Manifold-WASM watertight CSG meshes and pure-data `previewScene`.
 *
 * Features:
 * - WebGL2 / WebGL1 (with OES_element_index_uint) hardware-accelerated 3D rendering
 * - Directional key + fill + hemisphere + Blinn-Phong CAD studio shading
 * - Real depth buffer, transparent enclosure pass, Z=0 engineering floor grid, XYZ axes
 * - Optional crisp wireframe/edge overlay (`setWireframe(bool)`)
 * - Pixel-accurate WebGL FBO occurrence click-picking + hover/selection highlight
 * - Feature hover/click attribution on meshes built with `FACE_OP_IDS`
 * - GPU section plane (fragment discard, no remeshing) and X-ray mode
 * - GPU VBO cache keyed by Manifold geometry ID (zero GPU uploads during FK joint drags!)
 * - Automatic seamless fallback to Canvas 2D primitive rendering when WebGL is unavailable
 */

import {
  ensurePickTarget,
  linkProgram,
  mat4LookAt,
  mat4Mul,
  mat4Perspective,
  parseHexColorFloat,
  parseHexColorRgb as parseHexColor,
  vecCross,
  vecDot,
  vecNorm,
  vecSub,
} from "../../../tools/web/shared/webgl-core.js";
import {
  cameraRay,
  featureOfTriangle,
  NO_CLIP_PLANE,
  opIndexRanges,
  raycastMeshes,
  SECTION_AXES,
  sectionFrameCorners,
  sectionOffsetMm,
  sectionPlane,
} from "./inspect.js";
import { computeMeshWorldBounds } from "./stl.js";

const CYL_SEGMENTS = 14;

const JOB_SEGMENT_COLORS = {
  rapid: [0.52, 0.72, 0.85, 0.65],
  travel: [0.56, 0.68, 0.82, 0.68],
  cut: [0.98, 0.60, 0.14, 0.98],
  weld: [0.98, 0.30, 0.28, 0.98],
  bend: [0.98, 0.44, 0.18, 0.98],
  deposit: [0.20, 0.86, 0.54, 0.96],
  wire: [0.18, 0.84, 0.82, 0.96],
};

const JOB_SEGMENT_CSS = {
  rapid: "rgba(133, 184, 217, 0.72)",
  travel: "rgba(143, 174, 209, 0.75)",
  cut: "rgba(250, 153, 36, 0.98)",
  weld: "rgba(250, 77, 71, 0.98)",
  bend: "rgba(250, 112, 46, 0.98)",
  deposit: "rgba(51, 219, 138, 0.96)",
  wire: "rgba(46, 214, 209, 0.96)",
};

function isDashedJobKind(kind) {
  return kind === "rapid" || kind === "travel";
}

function buildUnitSphereGeometry(latBands = 10, lonBands = 14) {
  const positions = [];
  const normals = [];
  const indices = [];
  for (let lat = 0; lat <= latBands; lat++) {
    const theta = (lat * Math.PI) / latBands;
    const sinT = Math.sin(theta);
    const cosT = Math.cos(theta);
    for (let lon = 0; lon <= lonBands; lon++) {
      const phi = (lon * 2 * Math.PI) / lonBands;
      const nx = sinT * Math.cos(phi);
      const ny = sinT * Math.sin(phi);
      const nz = cosT;
      positions.push(nx, ny, nz);
      normals.push(nx, ny, nz);
    }
  }
  const stride = lonBands + 1;
  for (let lat = 0; lat < latBands; lat++) {
    for (let lon = 0; lon < lonBands; lon++) {
      const a = lat * stride + lon;
      const b = a + stride;
      indices.push(a, b, a + 1, b, b + 1, a + 1);
    }
  }
  return {
    positions: new Float32Array(positions),
    normals: new Float32Array(normals),
    indices: new Uint32Array(indices),
  };
}

function compileJobOverlayVisuals(overlay) {
  if (!overlay || typeof overlay !== "object") return null;
  const segments = Array.isArray(overlay.segments) ? overlay.segments : [];
  const markers = Array.isArray(overlay.markers) ? overlay.markers : [];
  const stockBox = overlay.stockBox || null;

  const edges = [];
  let totalDist = 0;
  let spanDiag = 100;
  if (overlay.bounds && Array.isArray(overlay.bounds.min) && Array.isArray(overlay.bounds.max)) {
    const bMin = overlay.bounds.min;
    const bMax = overlay.bounds.max;
    const diag = Math.hypot(bMax[0] - bMin[0], bMax[1] - bMin[1], bMax[2] - bMin[2]);
    if (Number.isFinite(diag) && diag > 1) spanDiag = diag;
  }

  for (const seg of segments) {
    const pts = seg && Array.isArray(seg.points) ? seg.points : [];
    const kind = seg.kind || "travel";
    const label = seg.label || kind;
    for (let i = 0; i + 1 < pts.length; i++) {
      const p0 = pts[i];
      const p1 = pts[i + 1];
      if (!p0 || !p1) continue;
      const len = Math.hypot(p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]);
      if (!Number.isFinite(len) || len < 1e-6) continue;
      edges.push({ p0, p1, kind, label, startDist: totalDist, endDist: totalDist + len, len });
      totalDist += len;
    }
  }

  const stockLines = [];
  if (stockBox && Array.isArray(stockBox.origin) && Array.isArray(stockBox.size)) {
    const [ox, oy, oz] = stockBox.origin;
    const [sx, sy, sz] = stockBox.size;
    const c = [
      [ox, oy, oz],
      [ox + sx, oy, oz],
      [ox + sx, oy + sy, oz],
      [ox, oy + sy, oz],
      [ox, oy, oz + sz],
      [ox + sx, oy, oz + sz],
      [ox + sx, oy + sy, oz + sz],
      [ox, oy + sy, oz + sz],
    ];
    const pairs = [
      [0, 1], [1, 2], [2, 3], [3, 0],
      [4, 5], [5, 6], [6, 7], [7, 4],
      [0, 4], [1, 5], [2, 6], [3, 7],
    ];
    for (const [u, v] of pairs) {
      stockLines.push(c[u][0], c[u][1], c[u][2], c[v][0], c[v][1], c[v][2]);
    }
  }

  return {
    overlay,
    edges,
    totalDist,
    spanDiag,
    stockLines: new Float32Array(stockLines),
    markers,
  };
}

function appendLineSegment(out, p0, p1, dashed, dashLen) {
  if (!dashed) {
    out.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
    return;
  }
  const dx = p1[0] - p0[0];
  const dy = p1[1] - p0[1];
  const dz = p1[2] - p0[2];
  const len = Math.hypot(dx, dy, dz);
  if (len <= dashLen * 1.4) {
    out.push(p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
    return;
  }
  const step = dashLen * 1.85;
  const maxDashes = 48;
  const effStep = len / step > maxDashes ? len / maxDashes : step;
  const effDash = effStep * 0.54;
  for (let d = 0; d < len; d += effStep) {
    const t0 = d / len;
    const t1 = Math.min(1.0, (d + effDash) / len);
    out.push(
      p0[0] + dx * t0, p0[1] + dy * t0, p0[2] + dz * t0,
      p0[0] + dx * t1, p0[1] + dy * t1, p0[2] + dz * t1
    );
  }
}

function shadeColor(rgb, intensity, opacity) {
  const r = Math.max(0, Math.min(255, Math.round(rgb[0] * intensity)));
  const g = Math.max(0, Math.min(255, Math.round(rgb[1] * intensity)));
  const b = Math.max(0, Math.min(255, Math.round(rgb[2] * intensity)));
  return opacity < 0.99 ? `rgba(${r},${g},${b},${opacity.toFixed(2)})` : `rgb(${r},${g},${b})`;
}

function buildOrthoBasis(axis) {
  const z = vecNorm(axis);
  const seed = Math.abs(z[2]) < 0.9 ? [0, 0, 1] : [1, 0, 0];
  const x = vecNorm(vecCross(seed, z));
  const y = vecNorm(vecCross(z, x));
  return { x, y, z };
}

/** Column-major 4x4 rigid model matrix from Materia `BlueprintPose`. */
function poseToMat4(pose) {
  if (!pose) {
    return new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
  }
  return new Float32Array([
    pose.xx, pose.xy, pose.xz, 0,
    pose.yx, pose.yy, pose.yz, 0,
    pose.zx, pose.zy, pose.zz, 0,
    pose.ox, pose.oy, pose.oz, 1,
  ]);
}

/** Build unique triangle wireframe edge index buffer from indexed triangles. */
function buildWireIndices(triIndices) {
  const edgeSet = new Set();
  const lines = [];
  const triCount = (triIndices.length / 3) | 0;
  for (let t = 0; t < triCount; t++) {
    const i0 = triIndices[t * 3 + 0];
    const i1 = triIndices[t * 3 + 1];
    const i2 = triIndices[t * 3 + 2];
    const pairs = [
      [i0, i1],
      [i1, i2],
      [i2, i0],
    ];
    for (const [u, v] of pairs) {
      const lo = u < v ? u : v;
      const hi = u < v ? v : u;
      const key = `${lo}:${hi}`;
      if (!edgeSet.has(key)) {
        edgeSet.add(key);
        lines.push(lo, hi);
      }
    }
  }
  return new Uint32Array(lines);
}

// ---------- WebGL Shaders ----------

const MESH_VS = `
precision highp float;
attribute vec3 aPosition;
attribute vec3 aNormal;
uniform mat4 uViewProj;
uniform mat4 uModel;
varying vec3 vNormal;
varying vec3 vWorldPos;
void main() {
  vec4 wp = uModel * vec4(aPosition, 1.0);
  vWorldPos = wp.xyz;
  vNormal = normalize(mat3(uModel[0].xyz, uModel[1].xyz, uModel[2].xyz) * aNormal);
  gl_Position = uViewProj * wp;
}
`;

const MESH_FS = `
precision highp float;
varying vec3 vNormal;
varying vec3 vWorldPos;
uniform vec3 uColor;
uniform float uOpacity;
uniform vec3 uEyePos;
uniform float uSelected;
uniform vec4 uClipPlane;
void main() {
  if (dot(vWorldPos, uClipPlane.xyz) + uClipPlane.w < 0.0) discard;
  vec3 N = normalize(gl_FrontFacing ? vNormal : -vNormal);
  vec3 V = normalize(uEyePos - vWorldPos);

  vec3 keyDir = normalize(vec3(0.48, -0.58, 0.72));
  vec3 fillDir = normalize(vec3(-0.62, 0.44, 0.36));
  vec3 rimDir = normalize(vec3(-0.25, -0.65, -0.45));

  // Hemisphere sky/ground ambient (Z-up)
  float hemi = 0.5 * N.z + 0.5;
  vec3 skyCol = vec3(0.78, 0.86, 0.96);
  vec3 groundCol = vec3(0.16, 0.21, 0.30);
  vec3 ambient = mix(groundCol, skyCol, hemi) * 0.42;

  // Diffuse key + fill + subtle back bounce
  float dKey = max(dot(N, keyDir), 0.0);
  float dFill = max(dot(N, fillDir), 0.0);
  float dRim = max(dot(N, rimDir), 0.0);
  vec3 diffuse = vec3(0.68) * dKey + vec3(0.24, 0.28, 0.34) * dFill + vec3(0.10, 0.14, 0.20) * dRim;

  // Subtle Blinn-Phong metallic specular highlight
  vec3 H = normalize(keyDir + V);
  float spec = pow(max(dot(N, H), 0.0), 42.0) * 0.24;

  vec3 base = mix(uColor, vec3(0.22, 0.74, 0.97), uSelected * 0.72);
  vec3 lit = base * (ambient + diffuse) + vec3(spec) + vec3(0.08, 0.18, 0.28) * uSelected;
  gl_FragColor = vec4(clamp(lit, 0.0, 1.0), uOpacity);
}
`;

const LINE_VS = `
precision highp float;
attribute vec3 aPosition;
uniform mat4 uViewProj;
uniform mat4 uModel;
varying vec3 vWorldPos;
void main() {
  vec4 wp = uModel * vec4(aPosition, 1.0);
  vWorldPos = wp.xyz;
  gl_Position = uViewProj * wp;
}
`;

const LINE_FS = `
precision highp float;
varying vec3 vWorldPos;
uniform vec4 uColor;
uniform vec4 uClipPlane;
void main() {
  if (dot(vWorldPos, uClipPlane.xyz) + uClipPlane.w < 0.0) discard;
  gl_FragColor = uColor;
}
`;

const PICK_FS = `
precision highp float;
varying vec3 vWorldPos;
uniform vec4 uPickColor;
uniform vec4 uClipPlane;
void main() {
  if (dot(vWorldPos, uClipPlane.xyz) + uClipPlane.w < 0.0) discard;
  gl_FragColor = uPickColor;
}
`;

// ---------- Canvas 2D Fallback Tessellator ----------

function tessellateScene2D(scene) {
  const faces = [];
  if (!scene || !Array.isArray(scene.primitives)) return faces;

  for (const prim of scene.primitives) {
    if (prim.kind === "box") {
      const c = prim.center;
      const [sx, sy, sz] = prim.size;
      const b = prim.basis;
      const hx = sx * 0.5;
      const hy = sy * 0.5;
      const hz = sz * 0.5;
      const ax = [b[0], b[1], b[2]];
      const ay = [b[3], b[4], b[5]];
      const az = [b[6], b[7], b[8]];

      const pt = (dx, dy, dz) => [
        c[0] + ax[0] * dx + ay[0] * dy + az[0] * dz,
        c[1] + ax[1] * dx + ay[1] * dy + az[1] * dz,
        c[2] + ax[2] * dx + ay[2] * dy + az[2] * dz,
      ];

      const v000 = pt(-hx, -hy, -hz);
      const v100 = pt(hx, -hy, -hz);
      const v110 = pt(hx, hy, -hz);
      const v010 = pt(-hx, hy, -hz);
      const v001 = pt(-hx, -hy, hz);
      const v101 = pt(hx, -hy, hz);
      const v111 = pt(hx, hy, hz);
      const v011 = pt(-hx, hy, hz);

      const rgb = parseHexColor(prim.color);
      const opacity = typeof prim.opacity === "number" ? prim.opacity : 1.0;
      const occId = prim.occurrenceId || "";

      const quads = [
        { verts: [v001, v101, v111, v011], normal: az },
        { verts: [v000, v010, v110, v100], normal: [-az[0], -az[1], -az[2]] },
        { verts: [v100, v110, v111, v101], normal: ax },
        { verts: [v000, v001, v011, v010], normal: [-ax[0], -ax[1], -ax[2]] },
        { verts: [v010, v011, v111, v110], normal: ay },
        { verts: [v000, v100, v101, v001], normal: [-ay[0], -ay[1], -ay[2]] },
      ];
      for (const q of quads) {
        faces.push({ verts: q.verts, normal: q.normal, rgb, opacity, occId, outline: opacity >= 0.8 });
      }
    } else if (prim.kind === "cylinder") {
      const p0 = prim.start;
      const p1 = prim.end;
      const r = prim.radius;
      if (!(r > 0)) continue;
      const { x, y, z } = buildOrthoBasis(prim.axis);
      const rgb = parseHexColor(prim.color);
      const opacity = typeof prim.opacity === "number" ? prim.opacity : 1.0;
      const occId = prim.occurrenceId || "";

      const ring0 = [];
      const ring1 = [];
      for (let i = 0; i < CYL_SEGMENTS; i++) {
        const ang = (i / CYL_SEGMENTS) * Math.PI * 2;
        const ca = Math.cos(ang) * r;
        const sa = Math.sin(ang) * r;
        const ox = x[0] * ca + y[0] * sa;
        const oy = x[1] * ca + y[1] * sa;
        const oz = x[2] * ca + y[2] * sa;
        ring0.push([p0[0] + ox, p0[1] + oy, p0[2] + oz]);
        ring1.push([p1[0] + ox, p1[1] + oy, p1[2] + oz]);
      }

      for (let i = 0; i < CYL_SEGMENTS; i++) {
        const j = (i + 1) % CYL_SEGMENTS;
        const midAng = ((i + 0.5) / CYL_SEGMENTS) * Math.PI * 2;
        const ca = Math.cos(midAng);
        const sa = Math.sin(midAng);
        const n = [x[0] * ca + y[0] * sa, x[1] * ca + y[1] * sa, x[2] * ca + y[2] * sa];
        faces.push({
          verts: [ring0[i], ring0[j], ring1[j], ring1[i]],
          normal: n,
          rgb,
          opacity,
          occId,
          outline: false,
        });
      }
      faces.push({ verts: ring1.slice(), normal: z, rgb, opacity, occId, outline: false });
      faces.push({
        verts: ring0.slice().reverse(),
        normal: [-z[0], -z[1], -z[2]],
        rgb,
        opacity,
        occId,
        outline: false,
      });
    }
  }
  return faces;
}

export class PreviewViewport {
  constructor(canvas, options = {}) {
    this.canvas = canvas;
    this.onSelectOccurrence = typeof options.onSelectOccurrence === "function" ? options.onSelectOccurrence : null;
    this.onDragStart = typeof options.onDragStart === "function" ? options.onDragStart : null;
    this.onDragMove = typeof options.onDragMove === "function" ? options.onDragMove : null;
    this.onDragEnd = typeof options.onDragEnd === "function" ? options.onDragEnd : null;
    this.dragMode = false;
    this.movableOccurrences = new Set();
    this.dragOccId = null;
    this.dragPlaneOrigin = null;
    this.dragCamBasis = null;
    this.scene = null;
    this.meshes = [];
    this.faces2D = [];
    this.selectedOccurrence = null;
    this.pinnedOccurrence = null;
    this.wireframe = false;
    this.jobVisuals = null;
    this.jobOverlayVisible = true;
    this.jobProgress = 1.0;
    this.onFeatureHover = typeof options.onFeatureHover === "function" ? options.onFeatureHover : null;
    this.onFeaturePick = typeof options.onFeaturePick === "function" ? options.onFeaturePick : null;
    this.hoveredFeature = null;
    this.pinnedFeature = null;
    this.hoverPoint = null;
    this.hoverFrame = null;
    this.xray = false;
    this.section = { axis: null, percent: 0, flip: false };
    this.sectionBounds = null;
    this.frameBuf = null;

    this.yaw = -0.68;
    this.pitch = 0.46;
    this.distance = 2200;
    this.target = [0, 0, 400];

    this.dragging = null;
    this.dragMoved = false;
    this.downX = 0;
    this.downY = 0;
    this.lastX = 0;
    this.lastY = 0;

    this.gl = null;
    this.isWebGL2 = false;
    this.ctx2D = null;
    this.backend = "canvas2d";
    this.gpuCache = new Map(); // geometry.id -> GPU buffers
    this.gridCacheKey = "";
    this.gridBuf = null;
    this.gridVertexCount = 0;
    this.axisBuf = null;
    this.jobLineBuf = null;
    this.sphereGpu = null;
    this.pickTarget = null;

    this._initRenderer();
    this._bindEvents();
    this._observeResize();
  }

  _initRenderer() {
    let gl = null;
    try {
      gl = this.canvas.getContext("webgl2", { antialias: true, alpha: false, depth: true });
      if (gl) {
        this.isWebGL2 = true;
      } else {
        gl = this.canvas.getContext("webgl", { antialias: true, alpha: false, depth: true });
        if (gl && !gl.getExtension("OES_element_index_uint")) {
          gl = null;
        }
      }
    } catch (_) {
      gl = null;
    }

    if (gl) {
      try {
        this.gl = gl;
        this.meshProg = linkProgram(gl, MESH_VS, MESH_FS);
        this.meshLoc = {
          aPosition: gl.getAttribLocation(this.meshProg, "aPosition"),
          aNormal: gl.getAttribLocation(this.meshProg, "aNormal"),
          uViewProj: gl.getUniformLocation(this.meshProg, "uViewProj"),
          uModel: gl.getUniformLocation(this.meshProg, "uModel"),
          uColor: gl.getUniformLocation(this.meshProg, "uColor"),
          uOpacity: gl.getUniformLocation(this.meshProg, "uOpacity"),
          uEyePos: gl.getUniformLocation(this.meshProg, "uEyePos"),
          uSelected: gl.getUniformLocation(this.meshProg, "uSelected"),
          uClipPlane: gl.getUniformLocation(this.meshProg, "uClipPlane"),
        };

        this.lineProg = linkProgram(gl, LINE_VS, LINE_FS);
        this.lineLoc = {
          aPosition: gl.getAttribLocation(this.lineProg, "aPosition"),
          uViewProj: gl.getUniformLocation(this.lineProg, "uViewProj"),
          uModel: gl.getUniformLocation(this.lineProg, "uModel"),
          uColor: gl.getUniformLocation(this.lineProg, "uColor"),
          uClipPlane: gl.getUniformLocation(this.lineProg, "uClipPlane"),
        };

        this.pickProg = linkProgram(gl, LINE_VS, PICK_FS);
        this.pickLoc = {
          aPosition: gl.getAttribLocation(this.pickProg, "aPosition"),
          uViewProj: gl.getUniformLocation(this.pickProg, "uViewProj"),
          uModel: gl.getUniformLocation(this.pickProg, "uModel"),
          uPickColor: gl.getUniformLocation(this.pickProg, "uPickColor"),
          uClipPlane: gl.getUniformLocation(this.pickProg, "uClipPlane"),
        };

        this.identityMat = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
        this.axisBuf = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, this.axisBuf);
        gl.bufferData(
          gl.ARRAY_BUFFER,
          new Float32Array([
            0, 0, 0.5, 220, 0, 0.5,
            0, 0, 0.5, 0, 220, 0.5,
            0, 0, 0.5, 0, 0, 220.5,
          ]),
          gl.STATIC_DRAW
        );

        this.jobLineBuf = gl.createBuffer();
        this.frameBuf = gl.createBuffer();
        const sph = buildUnitSphereGeometry(10, 14);
        const sPos = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, sPos);
        gl.bufferData(gl.ARRAY_BUFFER, sph.positions, gl.STATIC_DRAW);
        const sNorm = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, sNorm);
        gl.bufferData(gl.ARRAY_BUFFER, sph.normals, gl.STATIC_DRAW);
        const sIdx = gl.createBuffer();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, sIdx);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, sph.indices, gl.STATIC_DRAW);
        this.sphereGpu = { posBuf: sPos, normBuf: sNorm, idxBuf: sIdx, indexCount: sph.indices.length };

        this.backend = this.isWebGL2 ? "webgl2" : "webgl1";
        return;
      } catch (err) {
        console.warn("WebGL initialization failed, falling back to Canvas 2D:", err);
        this.gl = null;
      }
    }

    this.ctx2D = this.canvas.getContext("2d");
    this.backend = "canvas2d";
  }

  getBackendName() {
    return this.backend === "canvas2d" ? "Canvas 2D" : "WebGL 3D";
  }

  setWireframe(enabled) {
    this.wireframe = Boolean(enabled);
    this.render();
  }

  setXray(enabled) {
    this.xray = Boolean(enabled);
    this.render();
  }

  /** `axis` is "x", "y", "z" or null (off); `percent` is the offset from the centre, -50..50. */
  setSection({ axis = this.section.axis, percent = this.section.percent, flip = this.section.flip } = {}) {
    this.section = {
      axis: axis in SECTION_AXES ? axis : null,
      percent: Math.max(-50, Math.min(50, Number(percent) || 0)),
      flip: Boolean(flip),
    };
    this.render();
  }

  /** Offset in mm of the active section from the bounds centre, or null when there is none. */
  getSectionOffsetMm() {
    const { axis, percent } = this.section;
    return axis && this.sectionBounds ? sectionOffsetMm(this.sectionBounds, axis, percent) : null;
  }

  _clipPlane() {
    const { axis, flip } = this.section;
    const offset = this.getSectionOffsetMm();
    return offset === null ? NO_CLIP_PLANE : sectionPlane(axis, offset, this.sectionBounds, flip);
  }

  _hasFeatureMeshes() {
    return this.meshes.some((m) => m.geometry.faceOpIds);
  }

  clearFeaturePin() {
    this.pinnedFeature = null;
    this.render();
  }

  _featureAtClientPoint(clientX, clientY) {
    const rect = this.canvas.getBoundingClientRect();
    const ray = cameraRay(this._cameraFrame(), clientX - rect.left, clientY - rect.top, rect.width, rect.height);
    const hit = raycastMeshes(this.meshes, ray, this._clipPlane());
    if (!hit) return null;
    const mesh = this.meshes[hit.meshIndex];
    return featureOfTriangle(mesh.geometry, mesh.opFeatures, hit.triangle);
  }

  _setHoveredFeature(info) {
    const before = this.hoveredFeature;
    if (before?.opIdx === info?.opIdx && before?.faceIndex === info?.faceIndex) return;
    this.hoveredFeature = info;
    if (this.onFeatureHover) this.onFeatureHover(info);
    this.render();
  }

  /** Raycast at most once per frame for the latest pointer position. */
  _queueFeatureHover(clientX, clientY) {
    this.hoverPoint = [clientX, clientY];
    if (this.hoverFrame !== null) return;
    this.hoverFrame = requestAnimationFrame(() => {
      this.hoverFrame = null;
      if (this.hoverPoint && this.gl) this._setHoveredFeature(this._featureAtClientPoint(...this.hoverPoint));
    });
  }

  setDragMode(enabled) {
    this.dragMode = Boolean(enabled);
    if (!this.dragMode && this.dragOccId) {
      this.dragOccId = null;
      this.dragPlaneOrigin = null;
      this.dragCamBasis = null;
      this.dragging = null;
    }
    this.canvas.style.cursor = this.dragMode ? "grab" : "";
    this.render();
  }

  setMovableOccurrences(ids) {
    this.movableOccurrences = new Set(Array.isArray(ids) ? ids : []);
    this.render();
  }

  setJobOverlay(overlay, options = {}) {
    this.jobVisuals = compileJobOverlayVisuals(overlay);
    if (typeof options.visible === "boolean") this.jobOverlayVisible = options.visible;
    if (typeof options.progress === "number" && Number.isFinite(options.progress)) {
      this.jobProgress = Math.max(0, Math.min(1, options.progress));
    }
    this.render();
  }

  setJobOverlayVisible(visible) {
    this.jobOverlayVisible = Boolean(visible);
    this.render();
  }

  setJobOverlayProgress(progress) {
    if (typeof progress !== "number" || !Number.isFinite(progress)) return;
    this.jobProgress = Math.max(0, Math.min(1, progress));
    this.render();
  }

  getJobProgressSample(progress = this.jobProgress) {
    const jv = this.jobVisuals;
    if (!jv || jv.edges.length === 0) return null;
    const clamped = Math.max(0, Math.min(1, progress));
    const targetDist = jv.totalDist * clamped;
    for (const e of jv.edges) {
      if (targetDist <= e.endDist + 1e-6) {
        const localT = e.len > 1e-6 ? Math.max(0, Math.min(1, (targetDist - e.startDist) / e.len)) : 1;
        return {
          point: [
            e.p0[0] + (e.p1[0] - e.p0[0]) * localT,
            e.p0[1] + (e.p1[1] - e.p0[1]) * localT,
            e.p0[2] + (e.p1[2] - e.p0[2]) * localT,
          ],
          kind: e.kind,
          label: e.label,
        };
      }
    }
    const last = jv.edges[jv.edges.length - 1];
    return { point: last.p1.slice(), kind: last.kind, label: last.label };
  }

  setScene(scene, fitCamera = false, manifoldMeshes = null) {
    this.scene = scene;
    this.meshes = Array.isArray(manifoldMeshes) ? manifoldMeshes : [];
    this.sectionBounds = computeMeshWorldBounds(this.meshes, { applyPose: true }) || scene?.bounds || null;
    if (!this._hasFeatureMeshes()) this.pinnedFeature = null;
    // Face numbers change with the mesh; the pointer's next move finds the feature again.
    this.hoverPoint = null;
    this._setHoveredFeature(null);
    if (!this.gl || this.meshes.length === 0) {
      this.faces2D = tessellateScene2D(scene);
    }
    if (fitCamera) this.fit();
    this.render();
  }

  setSelectedOccurrence(occId) {
    this.selectedOccurrence = occId;
    this.render();
  }

  setPinnedOccurrence(occId) {
    this.pinnedOccurrence = occId;
    this.render();
  }

  setPresetView(name) {
    if (name === "iso") {
      this.yaw = -0.68;
      this.pitch = 0.46;
    } else if (name === "top") {
      this.yaw = 0;
      this.pitch = 1.48;
    } else if (name === "front") {
      this.yaw = -Math.PI / 2;
      this.pitch = 0.05;
    } else if (name === "side") {
      this.yaw = 0;
      this.pitch = 0.05;
    }
    this.render();
  }

  fit() {
    if (!this.scene || !this.scene.bounds) return;
    const { min, max } = this.scene.bounds;
    this.focusBounds(min, max, 1.45, 350);
  }

  focusBounds(min, max, padding = 1.7, minDistance = 160) {
    if (!min || !max) return;
    const tx = (min[0] + max[0]) * 0.5;
    const ty = (min[1] + max[1]) * 0.5;
    const tz = (min[2] + max[2]) * 0.5;
    if (!Number.isFinite(tx) || !Number.isFinite(ty) || !Number.isFinite(tz)) return;
    this.target = [tx, ty, tz];
    const span = Math.hypot(max[0] - min[0], max[1] - min[1], max[2] - min[2]);
    this.distance = Math.max(minDistance, Math.min(24000, span * padding));
    this.render();
  }

  _bindEvents() {
    this.canvas.addEventListener("pointerdown", (e) => {
      this.canvas.setPointerCapture(e.pointerId);
      this.dragMoved = false;
      this.downX = e.clientX;
      this.downY = e.clientY;
      this.lastX = e.clientX;
      this.lastY = e.clientY;

      if (this.dragMode && e.button === 0 && !e.shiftKey && this.gl && this.meshes.length > 0) {
        const picked = this._pickAtClientPoint(e.clientX, e.clientY);
        const topOcc = picked ? picked.split("/")[0] : null;
        if (topOcc && this.movableOccurrences.has(topOcc)) {
          const matched = this.meshes.find((m) => m.occurrenceId === picked || m.occurrenceId.startsWith(`${topOcc}/`));
          const pose = matched ? matched.pose : null;
          const grab = pose ? [pose.ox || 0, pose.oy || 0, pose.oz || 0] : this.target.slice();
          this.dragOccId = topOcc;
          this.dragPlaneOrigin = grab;
          this.dragCamBasis = this._cameraFrame();
          this.dragging = "part";
          this.canvas.style.cursor = "grabbing";
          this.pinnedOccurrence = topOcc;
          if (this.onDragStart) this.onDragStart(topOcc, grab);
          this.render();
          return;
        }
      }

      this.dragging = e.button === 2 || e.shiftKey ? "pan" : "orbit";
    });
    this.canvas.addEventListener("pointerleave", () => {
      this.hoverPoint = null;
      this._setHoveredFeature(null);
    });
    this.canvas.addEventListener("pointermove", (e) => {
      if (!this.dragging) {
        if (this.gl && this._hasFeatureMeshes()) this._queueFeatureHover(e.clientX, e.clientY);
        return;
      }
      const dx = e.clientX - this.lastX;
      const dy = e.clientY - this.lastY;
      if (Math.hypot(e.clientX - this.downX, e.clientY - this.downY) > 4) {
        this.dragMoved = true;
      }
      this.lastX = e.clientX;
      this.lastY = e.clientY;
      if (this.dragging === "part" && this.dragCamBasis && this.dragOccId) {
        const rect = this.canvas.getBoundingClientRect();
        const totalDx = e.clientX - this.downX;
        const totalDy = e.clientY - this.downY;
        const scale = (this.distance * 2.0 * Math.tan((21 * Math.PI) / 180)) / Math.max(1, rect.height);
        const cam = this.dragCamBasis;
        const wx = (cam.right[0] * totalDx - cam.up[0] * totalDy) * scale;
        const wy = (cam.right[1] * totalDx - cam.up[1] * totalDy) * scale;
        const wz = (cam.right[2] * totalDx - cam.up[2] * totalDy) * scale;
        if (this.onDragMove) this.onDragMove(this.dragOccId, wx, wy, wz);
        return;
      }
      if (this.dragging === "orbit") {
        this.yaw -= dx * 0.008;
        this.pitch = Math.max(-1.5, Math.min(1.5, this.pitch + dy * 0.008));
      } else {
        const cam = this._cameraFrame();
        const scale = this.distance * 0.0014;
        for (let i = 0; i < 3; i++) {
          this.target[i] += (-cam.right[i] * dx + cam.up[i] * dy) * scale;
        }
      }
      this.render();
    });
    const endDrag = (e) => {
      if (this.dragging === "part") {
        const finishedOcc = this.dragOccId;
        this.dragOccId = null;
        this.dragPlaneOrigin = null;
        this.dragCamBasis = null;
        this.dragging = null;
        this.canvas.style.cursor = this.dragMode ? "grab" : "";
        if (this.onDragEnd) this.onDragEnd(finishedOcc);
        this.render();
        return;
      }
      const wasClick = this.dragging === "orbit" && !this.dragMoved;
      this.dragging = null;
      if (wasClick && this.gl && this.meshes.length > 0 && e && e.type === "pointerup") {
        if (this._hasFeatureMeshes()) {
          this.pinnedFeature = this._featureAtClientPoint(e.clientX, e.clientY);
          if (this.onFeaturePick) this.onFeaturePick(this.pinnedFeature);
          this.render();
          return;
        }
        const picked = this._pickAtClientPoint(e.clientX, e.clientY);
        this.pinnedOccurrence = picked;
        if (this.onSelectOccurrence) this.onSelectOccurrence(picked);
        this.render();
      }
    };
    this.canvas.addEventListener("pointerup", endDrag);
    this.canvas.addEventListener("pointercancel", endDrag);
    this.canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    this.canvas.addEventListener(
      "wheel",
      (e) => {
        e.preventDefault();
        const factor = Math.exp(e.deltaY * 0.0012);
        this.distance = Math.max(120, Math.min(24000, this.distance * factor));
        this.render();
      },
      { passive: false }
    );
  }

  _observeResize() {
    if (typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver(() => this.render());
    ro.observe(this.canvas.parentElement || this.canvas);
  }

  _cameraFrame() {
    const cp = Math.cos(this.pitch);
    const sp = Math.sin(this.pitch);
    const cy = Math.cos(this.yaw);
    const sy = Math.sin(this.yaw);
    const eye = [
      this.target[0] + this.distance * cp * cy,
      this.target[1] + this.distance * cp * sy,
      this.target[2] + this.distance * sp,
    ];
    const forward = vecNorm(vecSub(this.target, eye));
    const worldUp = [0, 0, 1];
    const right = vecNorm(vecCross(forward, worldUp));
    const up = vecCross(right, forward);
    return { eye, forward, right, up };
  }

  _ensureGpuBuffers(geometry) {
    let entry = this.gpuCache.get(geometry.id);
    if (entry) return entry;

    const gl = this.gl;
    const posBuf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, posBuf);
    gl.bufferData(gl.ARRAY_BUFFER, geometry.positions, gl.STATIC_DRAW);

    const normBuf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, normBuf);
    gl.bufferData(gl.ARRAY_BUFFER, geometry.normals, gl.STATIC_DRAW);

    const idxBuf = gl.createBuffer();
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, idxBuf);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, geometry.indices, gl.STATIC_DRAW);

    entry = {
      posBuf,
      normBuf,
      idxBuf,
      indexCount: geometry.indices.length,
      wireBuf: null,
      wireCount: 0,
    };

    if (this.gpuCache.size > 512) {
      const oldestId = this.gpuCache.keys().next().value;
      const old = this.gpuCache.get(oldestId);
      if (old) {
        gl.deleteBuffer(old.posBuf);
        gl.deleteBuffer(old.normBuf);
        gl.deleteBuffer(old.idxBuf);
        if (old.wireBuf) gl.deleteBuffer(old.wireBuf);
      }
      this.gpuCache.delete(oldestId);
    }

    this.gpuCache.set(geometry.id, entry);
    return entry;
  }

  _ensureWireBuffer(geometry, entry) {
    if (entry.wireBuf) return;
    const gl = this.gl;
    const wire = buildWireIndices(geometry.indices);
    entry.wireBuf = gl.createBuffer();
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, entry.wireBuf);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, wire, gl.STATIC_DRAW);
    entry.wireCount = wire.length;
  }

  _ensureGridBuffer() {
    const b = this.scene && this.scene.bounds;
    const span = b ? Math.max(b.max[0] - b.min[0], b.max[1] - b.min[1], 1000) : 1600;
    const step = span > 2600 ? 500 : span > 1200 ? 250 : 100;
    const half = Math.ceil((span * 0.9) / step) * step;
    const key = `${step}:${half}`;
    if (key === this.gridCacheKey && this.gridBuf) return;

    const verts = [];
    for (let v = -half; v <= half; v += step) {
      verts.push(-half, v, 0, half, v, 0);
      verts.push(v, -half, 0, v, half, 0);
    }
    const gl = this.gl;
    if (!this.gridBuf) this.gridBuf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, this.gridBuf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(verts), gl.STATIC_DRAW);
    this.gridVertexCount = (verts.length / 3) | 0;
    this.gridCacheKey = key;
  }

  _ensurePickFbo(w, h) {
    this.pickTarget = ensurePickTarget(this.gl, this.pickTarget, w, h);
  }

  _pickAtClientPoint(clientX, clientY) {
    const gl = this.gl;
    if (!gl || this.meshes.length === 0) return null;
    const rect = this.canvas.getBoundingClientRect();
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const pw = Math.max(1, Math.floor(rect.width * dpr));
    const ph = Math.max(1, Math.floor(rect.height * dpr));
    const px = Math.floor((clientX - rect.left) * dpr);
    const py = ph - 1 - Math.floor((clientY - rect.top) * dpr);
    if (px < 0 || py < 0 || px >= pw || py >= ph) return null;

    this._ensurePickFbo(pw, ph);
    const cam = this._cameraFrame();
    const aspect = pw / ph;
    const near = Math.max(5, this.distance * 0.01);
    const far = Math.max(25000, this.distance * 16);
    const viewProj = mat4Mul(mat4Perspective((42 * Math.PI) / 180, aspect, near, far), mat4LookAt(cam.eye, this.target, [0, 0, 1]));

    gl.bindFramebuffer(gl.FRAMEBUFFER, this.pickTarget.fbo);
    gl.viewport(0, 0, pw, ph);
    gl.disable(gl.BLEND);
    gl.enable(gl.DEPTH_TEST);
    gl.depthMask(true);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);

    gl.useProgram(this.pickProg);
    gl.uniformMatrix4fv(this.pickLoc.uViewProj, false, viewProj);
    gl.uniform4fv(this.pickLoc.uClipPlane, this._clipPlane());
    gl.enableVertexAttribArray(this.pickLoc.aPosition);

    for (let i = 0; i < this.meshes.length; i++) {
      const m = this.meshes[i];
      const gpu = this._ensureGpuBuffers(m.geometry);
      const id = i + 1;
      const r = (id & 255) / 255;
      const g = ((id >> 8) & 255) / 255;
      const b = ((id >> 16) & 255) / 255;
      gl.uniform4f(this.pickLoc.uPickColor, r, g, b, 1);
      gl.uniformMatrix4fv(this.pickLoc.uModel, false, poseToMat4(m.pose));
      gl.bindBuffer(gl.ARRAY_BUFFER, gpu.posBuf);
      gl.vertexAttribPointer(this.pickLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gpu.idxBuf);
      gl.drawElements(gl.TRIANGLES, gpu.indexCount, gl.UNSIGNED_INT, 0);
    }

    const pixel = new Uint8Array(4);
    gl.readPixels(px, py, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);

    const pickedId = pixel[0] + (pixel[1] << 8) + (pixel[2] << 16);
    if (pickedId >= 1 && pickedId <= this.meshes.length) {
      return this.meshes[pickedId - 1].occurrenceId;
    }
    return null;
  }

  _isOccHighlighted(occId) {
    const active = this.selectedOccurrence || this.pinnedOccurrence;
    if (!active || !occId) return false;
    return occId === active || occId.startsWith(active + "/");
  }

  render() {
    const rect = this.canvas.getBoundingClientRect();
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const w = Math.max(1, Math.floor(rect.width));
    const h = Math.max(1, Math.floor(rect.height));
    const pw = Math.floor(w * dpr);
    const ph = Math.floor(h * dpr);
    if (this.canvas.width !== pw || this.canvas.height !== ph) {
      this.canvas.width = pw;
      this.canvas.height = ph;
    }

    if (this.gl && this.meshes.length > 0) {
      this._renderWebGL(pw, ph);
    } else if (this.ctx2D) {
      this._renderCanvas2D(w, h, dpr);
    } else if (this.gl) {
      const gl = this.gl;
      gl.viewport(0, 0, pw, ph);
      gl.clearColor(0.05, 0.08, 0.14, 1.0);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    }
  }

  _renderWebGL(pw, ph) {
    const gl = this.gl;
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, pw, ph);
    gl.clearColor(0.048, 0.078, 0.135, 1.0);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.DEPTH_TEST);
    gl.depthFunc(gl.LEQUAL);
    gl.disable(gl.CULL_FACE);

    const cam = this._cameraFrame();
    const aspect = pw / Math.max(1, ph);
    const near = Math.max(5, this.distance * 0.01);
    const far = Math.max(25000, this.distance * 16);
    const proj = mat4Perspective((42 * Math.PI) / 180, aspect, near, far);
    const view = mat4LookAt(cam.eye, this.target, [0, 0, 1]);
    const viewProj = mat4Mul(proj, view);

    const clip = this._clipPlane();

    // 1. Floor grid & XYZ origin axes (never clipped)
    this._ensureGridBuffer();
    gl.useProgram(this.lineProg);
    gl.uniform4fv(this.lineLoc.uClipPlane, NO_CLIP_PLANE);
    gl.uniformMatrix4fv(this.lineLoc.uViewProj, false, viewProj);
    gl.uniformMatrix4fv(this.lineLoc.uModel, false, this.identityMat);
    gl.enableVertexAttribArray(this.lineLoc.aPosition);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

    gl.bindBuffer(gl.ARRAY_BUFFER, this.gridBuf);
    gl.vertexAttribPointer(this.lineLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
    gl.uniform4f(this.lineLoc.uColor, 0.58, 0.64, 0.72, 0.16);
    gl.drawArrays(gl.LINES, 0, this.gridVertexCount);

    gl.bindBuffer(gl.ARRAY_BUFFER, this.axisBuf);
    gl.vertexAttribPointer(this.lineLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
    gl.uniform4f(this.lineLoc.uColor, 0.97, 0.44, 0.44, 0.85);
    gl.drawArrays(gl.LINES, 0, 2);
    gl.uniform4f(this.lineLoc.uColor, 0.29, 0.87, 0.50, 0.85);
    gl.drawArrays(gl.LINES, 2, 2);
    gl.uniform4f(this.lineLoc.uColor, 0.38, 0.65, 0.98, 0.85);
    gl.drawArrays(gl.LINES, 4, 2);

    // Partition meshes into opaque and translucent passes
    const opaque = [];
    const translucent = [];
    for (const m of this.meshes) {
      if (this.xray || m.opacity < 0.99) translucent.push(m);
      else opaque.push(m);
    }

    // 2. Solid shaded meshes (opaque first)
    gl.useProgram(this.meshProg);
    gl.uniform4fv(this.meshLoc.uClipPlane, clip);
    gl.uniformMatrix4fv(this.meshLoc.uViewProj, false, viewProj);
    gl.uniform3f(this.meshLoc.uEyePos, cam.eye[0], cam.eye[1], cam.eye[2]);
    gl.enableVertexAttribArray(this.meshLoc.aPosition);
    gl.enableVertexAttribArray(this.meshLoc.aNormal);

    const drawMeshBatch = (batch, isTranslucent) => {
      if (batch.length === 0) return;
      if (isTranslucent) {
        gl.enable(gl.BLEND);
        gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
        gl.depthMask(false);
      } else {
        gl.disable(gl.BLEND);
        gl.depthMask(true);
      }
      if (this.wireframe) {
        gl.enable(gl.POLYGON_OFFSET_FILL);
        gl.polygonOffset(1.0, 1.0);
      } else {
        gl.disable(gl.POLYGON_OFFSET_FILL);
      }

      for (const m of batch) {
        const gpu = this._ensureGpuBuffers(m.geometry);
        const rgb = parseHexColorFloat(m.color);
        const selected = this._isOccHighlighted(m.occurrenceId) ? 1.0 : 0.0;
        gl.uniformMatrix4fv(this.meshLoc.uModel, false, poseToMat4(m.pose));
        gl.uniform3f(this.meshLoc.uColor, rgb[0], rgb[1], rgb[2]);
        gl.uniform1f(this.meshLoc.uOpacity, this.xray ? Math.min(m.opacity, 0.24) : m.opacity);
        gl.uniform1f(this.meshLoc.uSelected, selected);

        gl.bindBuffer(gl.ARRAY_BUFFER, gpu.posBuf);
        gl.vertexAttribPointer(this.meshLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
        gl.bindBuffer(gl.ARRAY_BUFFER, gpu.normBuf);
        gl.vertexAttribPointer(this.meshLoc.aNormal, 3, gl.FLOAT, false, 0, 0);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gpu.idxBuf);
        gl.drawElements(gl.TRIANGLES, gpu.indexCount, gl.UNSIGNED_INT, 0);
      }
      gl.disable(gl.POLYGON_OFFSET_FILL);
    };

    drawMeshBatch(opaque, false);

    // 3. Optional wireframe/edge overlay
    if (this.wireframe) {
      gl.useProgram(this.lineProg);
      gl.uniform4fv(this.lineLoc.uClipPlane, clip);
      gl.uniformMatrix4fv(this.lineLoc.uViewProj, false, viewProj);
      gl.enableVertexAttribArray(this.lineLoc.aPosition);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);

      for (const m of this.meshes) {
        const gpu = this._ensureGpuBuffers(m.geometry);
        this._ensureWireBuffer(m.geometry, gpu);
        const selected = this._isOccHighlighted(m.occurrenceId);
        gl.uniformMatrix4fv(this.lineLoc.uModel, false, poseToMat4(m.pose));
        if (selected) gl.uniform4f(this.lineLoc.uColor, 0.73, 0.90, 0.99, 0.85);
        else gl.uniform4f(this.lineLoc.uColor, 0.06, 0.10, 0.16, 0.48);
        gl.bindBuffer(gl.ARRAY_BUFFER, gpu.posBuf);
        gl.vertexAttribPointer(this.lineLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gpu.wireBuf);
        gl.drawElements(gl.LINES, gpu.wireCount, gl.UNSIGNED_INT, 0);
      }

      gl.useProgram(this.meshProg);
      gl.uniformMatrix4fv(this.meshLoc.uViewProj, false, viewProj);
      gl.uniform3f(this.meshLoc.uEyePos, cam.eye[0], cam.eye[1], cam.eye[2]);
    }

    drawMeshBatch(translucent, true);
    this._renderFeatureHighlight();
    this._renderSectionFrame(viewProj);

    // 4. Declarative .job.hxon 3D toolpath / waypoint / bend overlay
    if (this.jobOverlayVisible && this.jobVisuals) {
      this._renderJobOverlayWebGL(viewProj, cam.eye);
    }

    gl.depthMask(true);
    gl.disable(gl.BLEND);
  }

  /** Tint the triangles of the pinned and hovered ops over the shaded mesh. Expects `meshProg` set up. */
  _renderFeatureHighlight() {
    const layers = [
      [this.pinnedFeature, [0.98, 0.75, 0.14], 0.55],
      [this.hoveredFeature, [0.2, 0.95, 0.75], 0.62],
    ].filter(([feature]) => feature);
    if (layers.length === 0) return;

    const gl = this.gl;
    gl.useProgram(this.meshProg);
    gl.enableVertexAttribArray(this.meshLoc.aPosition);
    gl.enableVertexAttribArray(this.meshLoc.aNormal);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.depthMask(false);
    gl.enable(gl.POLYGON_OFFSET_FILL);
    gl.polygonOffset(-1.0, -2.0);
    gl.uniform1f(this.meshLoc.uSelected, 0.0);

    for (const m of this.meshes) {
      if (!m.geometry.faceOpIds) continue;
      const gpu = this._ensureGpuBuffers(m.geometry);
      gl.uniformMatrix4fv(this.meshLoc.uModel, false, poseToMat4(m.pose));
      gl.bindBuffer(gl.ARRAY_BUFFER, gpu.posBuf);
      gl.vertexAttribPointer(this.meshLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
      gl.bindBuffer(gl.ARRAY_BUFFER, gpu.normBuf);
      gl.vertexAttribPointer(this.meshLoc.aNormal, 3, gl.FLOAT, false, 0, 0);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gpu.idxBuf);
      for (const [feature, color, alpha] of layers) {
        gl.uniform3f(this.meshLoc.uColor, color[0], color[1], color[2]);
        gl.uniform1f(this.meshLoc.uOpacity, alpha);
        for (const range of opIndexRanges(m.geometry, feature.opIdx)) {
          gl.drawElements(gl.TRIANGLES, range.indexCount, gl.UNSIGNED_INT, range.firstIndex * 4);
        }
      }
    }
    gl.disable(gl.POLYGON_OFFSET_FILL);
  }

  /** Translucent quad and outline at the section position. */
  _renderSectionFrame(viewProj) {
    const offset = this.getSectionOffsetMm();
    if (offset === null) return;
    const gl = this.gl;
    const corners = sectionFrameCorners(this.section.axis, offset, this.sectionBounds);
    gl.useProgram(this.lineProg);
    gl.uniformMatrix4fv(this.lineLoc.uViewProj, false, viewProj);
    gl.uniformMatrix4fv(this.lineLoc.uModel, false, this.identityMat);
    gl.uniform4fv(this.lineLoc.uClipPlane, NO_CLIP_PLANE);
    gl.enableVertexAttribArray(this.lineLoc.aPosition);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.depthMask(false);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.frameBuf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(corners.flat()), gl.DYNAMIC_DRAW);
    gl.vertexAttribPointer(this.lineLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
    gl.uniform4f(this.lineLoc.uColor, 0.22, 0.74, 0.97, 0.1);
    gl.drawArrays(gl.TRIANGLE_FAN, 0, 4);
    gl.uniform4f(this.lineLoc.uColor, 0.49, 0.83, 0.99, 0.95);
    gl.drawArrays(gl.LINE_LOOP, 0, 4);
  }

  _renderJobOverlayWebGL(viewProj, eyePos) {
    const gl = this.gl;
    const jv = this.jobVisuals;
    if (!jv || !this.jobLineBuf) return;

    const drawLines = (floatVerts, rgba) => {
      if (!floatVerts || floatVerts.length < 6) return;
      gl.bindBuffer(gl.ARRAY_BUFFER, this.jobLineBuf);
      gl.bufferData(gl.ARRAY_BUFFER, floatVerts instanceof Float32Array ? floatVerts : new Float32Array(floatVerts), gl.DYNAMIC_DRAW);
      gl.vertexAttribPointer(this.lineLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
      gl.uniform4f(this.lineLoc.uColor, rgba[0], rgba[1], rgba[2], rgba[3]);
      gl.drawArrays(gl.LINES, 0, (floatVerts.length / 3) | 0);
    };

    gl.useProgram(this.lineProg);
    gl.uniform4fv(this.lineLoc.uClipPlane, NO_CLIP_PLANE);
    gl.uniformMatrix4fv(this.lineLoc.uViewProj, false, viewProj);
    gl.uniformMatrix4fv(this.lineLoc.uModel, false, this.identityMat);
    gl.enableVertexAttribArray(this.lineLoc.aPosition);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    gl.depthMask(false);

    // 4a. Semi-transparent stock/workspace/sheet wireframe box
    if (jv.stockLines.length >= 6) {
      const boxCol = jv.overlay.valid === false ? [0.97, 0.44, 0.44, 0.72] : [0.22, 0.78, 0.96, 0.56];
      drawLines(jv.stockLines, boxCol);
    }

    // 4b. Partition edges into completed [0..t] and upcoming (t..1] grouped by kind
    const dashLen = Math.max(4, Math.min(36, jv.spanDiag * 0.025));
    const targetDist = jv.totalDist * this.jobProgress;
    const activeByKind = new Map();
    const futureByKind = new Map();
    const pushTo = (map, kind, p0, p1) => {
      let arr = map.get(kind);
      if (!arr) {
        arr = [];
        map.set(kind, arr);
      }
      appendLineSegment(arr, p0, p1, isDashedJobKind(kind), dashLen);
    };

    for (const e of jv.edges) {
      if (e.endDist <= targetDist + 1e-6) {
        pushTo(activeByKind, e.kind, e.p0, e.p1);
      } else if (e.startDist >= targetDist - 1e-6) {
        pushTo(futureByKind, e.kind, e.p0, e.p1);
      } else {
        const localT = e.len > 1e-6 ? (targetDist - e.startDist) / e.len : 1;
        const mid = [
          e.p0[0] + (e.p1[0] - e.p0[0]) * localT,
          e.p0[1] + (e.p1[1] - e.p0[1]) * localT,
          e.p0[2] + (e.p1[2] - e.p0[2]) * localT,
        ];
        pushTo(activeByKind, e.kind, e.p0, mid);
        pushTo(futureByKind, e.kind, mid, e.p1);
      }
    }

    // Draw upcoming ghost path first, then bright completed path
    for (const [kind, verts] of futureByKind.entries()) {
      const c = JOB_SEGMENT_COLORS[kind] || JOB_SEGMENT_COLORS.travel;
      drawLines(verts, [c[0], c[1], c[2], 0.22]);
    }
    for (const [kind, verts] of activeByKind.entries()) {
      const c = JOB_SEGMENT_COLORS[kind] || JOB_SEGMENT_COLORS.travel;
      drawLines(verts, c);
    }

    // 4c. Waypoint / bend / op marker crosshairs
    if (jv.markers.length > 0) {
      const mRad = Math.max(4, Math.min(28, jv.spanDiag * 0.018));
      const activeVerts = [];
      const idleVerts = [];
      for (const mk of jv.markers) {
        if (!mk || !Array.isArray(mk.point)) continue;
        const [x, y, z] = mk.point;
        const dst = mk.toolActive ? activeVerts : idleVerts;
        dst.push(
          x - mRad, y, z, x + mRad, y, z,
          x, y - mRad, z, x, y + mRad, z,
          x, y, z - mRad, x, y, z + mRad
        );
      }
      if (idleVerts.length > 0) drawLines(idleVerts, [0.56, 0.78, 0.96, 0.75]);
      if (activeVerts.length > 0) drawLines(activeVerts, [0.99, 0.74, 0.24, 0.95]);
    }

    // 4d. Animated glowing active-tool 3D sphere + halo along the timeline
    const sample = this.getJobProgressSample(this.jobProgress);
    if (sample && this.sphereGpu) {
      const [px, py, pz] = sample.point;
      const baseR = Math.max(5, Math.min(40, jv.spanDiag * 0.022));
      const col = JOB_SEGMENT_COLORS[sample.kind] || [0.99, 0.72, 0.20, 1.0];

      gl.useProgram(this.meshProg);
      gl.uniform4fv(this.meshLoc.uClipPlane, NO_CLIP_PLANE);
      gl.uniformMatrix4fv(this.meshLoc.uViewProj, false, viewProj);
      gl.uniform3f(this.meshLoc.uEyePos, eyePos[0], eyePos[1], eyePos[2]);
      gl.enableVertexAttribArray(this.meshLoc.aPosition);
      gl.enableVertexAttribArray(this.meshLoc.aNormal);
      gl.bindBuffer(gl.ARRAY_BUFFER, this.sphereGpu.posBuf);
      gl.vertexAttribPointer(this.meshLoc.aPosition, 3, gl.FLOAT, false, 0, 0);
      gl.bindBuffer(gl.ARRAY_BUFFER, this.sphereGpu.normBuf);
      gl.vertexAttribPointer(this.meshLoc.aNormal, 3, gl.FLOAT, false, 0, 0);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, this.sphereGpu.idxBuf);

      // Core glowing tool sphere
      const coreMat = new Float32Array([
        baseR, 0, 0, 0,
        0, baseR, 0, 0,
        0, 0, baseR, 0,
        px, py, pz, 1,
      ]);
      gl.depthMask(true);
      gl.disable(gl.BLEND);
      gl.uniformMatrix4fv(this.meshLoc.uModel, false, coreMat);
      gl.uniform3f(this.meshLoc.uColor, Math.min(1, col[0] + 0.18), Math.min(1, col[1] + 0.18), Math.min(1, col[2] + 0.18));
      gl.uniform1f(this.meshLoc.uOpacity, 1.0);
      gl.uniform1f(this.meshLoc.uSelected, 0.35);
      gl.drawElements(gl.TRIANGLES, this.sphereGpu.indexCount, gl.UNSIGNED_INT, 0);

      // Translucent halo shell
      const haloR = baseR * 1.95;
      const haloMat = new Float32Array([
        haloR, 0, 0, 0,
        0, haloR, 0, 0,
        0, 0, haloR, 0,
        px, py, pz, 1,
      ]);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);
      gl.uniformMatrix4fv(this.meshLoc.uModel, false, haloMat);
      gl.uniform3f(this.meshLoc.uColor, col[0], col[1], col[2]);
      gl.uniform1f(this.meshLoc.uOpacity, 0.28);
      gl.uniform1f(this.meshLoc.uSelected, 0.2);
      gl.drawElements(gl.TRIANGLES, this.sphereGpu.indexCount, gl.UNSIGNED_INT, 0);
    }
  }

  // ---------- Automatic Canvas 2D Fallback ----------

  _renderCanvas2D(w, h, dpr) {
    const ctx = this.ctx2D;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

    const bg = ctx.createLinearGradient(0, 0, 0, h);
    bg.addColorStop(0, "#0f172a");
    bg.addColorStop(1, "#090d16");
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    const cam = this._cameraFrame();
    const focal = Math.min(w, h) * 0.92;
    const cx = w * 0.5;
    const cy = h * 0.5;

    const project = (p) => {
      const dx = p[0] - cam.eye[0];
      const dy = p[1] - cam.eye[1];
      const dz = p[2] - cam.eye[2];
      const zCam = dx * cam.forward[0] + dy * cam.forward[1] + dz * cam.forward[2];
      if (zCam < 10) return null;
      const xCam = dx * cam.right[0] + dy * cam.right[1] + dz * cam.right[2];
      const yCam = dx * cam.up[0] + dy * cam.up[1] + dz * cam.up[2];
      return {
        x: cx + (xCam / zCam) * focal,
        y: cy - (yCam / zCam) * focal,
        z: zCam,
      };
    };

    this._drawFloorGrid2D(ctx, project);

    const light1 = vecNorm([0.45, -0.55, 0.7]);
    const light2 = vecNorm([-0.6, 0.4, 0.4]);
    const drawList = [];

    for (const face of this.faces2D) {
      const pts = [];
      let sumZ = 0;
      let valid = true;
      for (const v of face.verts) {
        const p = project(v);
        if (!p) {
          valid = false;
          break;
        }
        pts.push(p);
        sumZ += p.z;
      }
      if (!valid) continue;

      if (face.opacity >= 0.99 && pts.length >= 3) {
        const area =
          (pts[1].x - pts[0].x) * (pts[2].y - pts[0].y) -
          (pts[1].y - pts[0].y) * (pts[2].x - pts[0].x);
        if (area > 0) continue;
      }

      const avgZ = sumZ / pts.length;
      const d1 = Math.max(0, vecDot(face.normal, light1));
      const d2 = Math.max(0, vecDot(face.normal, light2));
      let intensity = 0.34 + 0.56 * d1 + 0.22 * d2;

      const isSelected = this._isOccHighlighted(face.occId);
      const rgb = isSelected ? [56, 189, 248] : face.rgb;
      if (isSelected) intensity = Math.min(1.25, intensity * 1.18);

      drawList.push({
        pts,
        z: avgZ,
        fill: shadeColor(rgb, intensity, face.opacity),
        stroke: isSelected
          ? "rgba(186, 230, 253, 0.7)"
          : this.wireframe || face.outline
            ? "rgba(15, 23, 42, 0.45)"
            : null,
        translucent: face.opacity < 0.99,
      });
    }

    drawList.sort((a, b) => {
      if (a.translucent !== b.translucent) return a.translucent ? 1 : -1;
      return b.z - a.z;
    });

    for (const item of drawList) {
      ctx.beginPath();
      ctx.moveTo(item.pts[0].x, item.pts[0].y);
      for (let i = 1; i < item.pts.length; i++) {
        ctx.lineTo(item.pts[i].x, item.pts[i].y);
      }
      ctx.closePath();
      ctx.fillStyle = item.fill;
      ctx.fill();
      if (item.stroke) {
        ctx.strokeStyle = item.stroke;
        ctx.lineWidth = 0.8;
        ctx.stroke();
      }
    }

    if (this.jobOverlayVisible && this.jobVisuals) {
      this._renderJobOverlay2D(ctx, project);
    }

    this._drawAxisTriad2D(ctx, cam, w, h);
  }

  _renderJobOverlay2D(ctx, project) {
    const jv = this.jobVisuals;
    if (!jv) return;

    ctx.save();
    if (jv.stockLines.length >= 6) {
      ctx.strokeStyle = jv.overlay.valid === false ? "rgba(248, 113, 113, 0.72)" : "rgba(56, 189, 248, 0.56)";
      ctx.lineWidth = 1.2;
      ctx.setLineDash([4, 3]);
      for (let i = 0; i + 5 < jv.stockLines.length; i += 6) {
        const a = project([jv.stockLines[i], jv.stockLines[i + 1], jv.stockLines[i + 2]]);
        const b = project([jv.stockLines[i + 3], jv.stockLines[i + 4], jv.stockLines[i + 5]]);
        if (!a || !b) continue;
        ctx.beginPath();
        ctx.moveTo(a.x, a.y);
        ctx.lineTo(b.x, b.y);
        ctx.stroke();
      }
    }

    const targetDist = jv.totalDist * this.jobProgress;
    for (const e of jv.edges) {
      const a = project(e.p0);
      const b = project(e.p1);
      if (!a || !b) continue;
      ctx.setLineDash(isDashedJobKind(e.kind) ? [5, 4] : []);
      ctx.strokeStyle = JOB_SEGMENT_CSS[e.kind] || JOB_SEGMENT_CSS.travel;
      ctx.globalAlpha = e.endDist <= targetDist + 1e-6 ? 0.95 : 0.25;
      ctx.lineWidth = isDashedJobKind(e.kind) ? 1.2 : 2.0;
      ctx.beginPath();
      ctx.moveTo(a.x, a.y);
      ctx.lineTo(b.x, b.y);
      ctx.stroke();
    }

    ctx.setLineDash([]);
    ctx.globalAlpha = 1.0;
    const sample = this.getJobProgressSample(this.jobProgress);
    if (sample) {
      const sp = project(sample.point);
      if (sp) {
        ctx.beginPath();
        ctx.arc(sp.x, sp.y, 9, 0, Math.PI * 2);
        ctx.fillStyle = "rgba(251, 146, 60, 0.28)";
        ctx.fill();
        ctx.beginPath();
        ctx.arc(sp.x, sp.y, 4.5, 0, Math.PI * 2);
        ctx.fillStyle = "#fdba74";
        ctx.fill();
      }
    }
    ctx.restore();
  }

  _drawFloorGrid2D(ctx, project) {
    const b = this.scene && this.scene.bounds;
    const span = b ? Math.max(b.max[0] - b.min[0], b.max[1] - b.min[1], 1000) : 1600;
    const step = span > 2600 ? 500 : span > 1200 ? 250 : 100;
    const half = Math.ceil((span * 0.85) / step) * step;

    ctx.lineWidth = 1;
    for (let v = -half; v <= half; v += step) {
      const major = v === 0;
      ctx.strokeStyle = major ? "rgba(148, 163, 184, 0.28)" : "rgba(148, 163, 184, 0.1)";

      const x0 = project([-half, v, 0]);
      const x1 = project([half, v, 0]);
      if (x0 && x1) {
        ctx.beginPath();
        ctx.moveTo(x0.x, x0.y);
        ctx.lineTo(x1.x, x1.y);
        ctx.stroke();
      }
      const y0 = project([v, -half, 0]);
      const y1 = project([v, half, 0]);
      if (y0 && y1) {
        ctx.beginPath();
        ctx.moveTo(y0.x, y0.y);
        ctx.lineTo(y1.x, y1.y);
        ctx.stroke();
      }
    }
  }

  _drawAxisTriad2D(ctx, cam, _w, h) {
    const ox = 46;
    const oy = h - 46;
    const len = 26;
    const axes = [
      { vec: [1, 0, 0], color: "#f87171", label: "X" },
      { vec: [0, 1, 0], color: "#4ade80", label: "Y" },
      { vec: [0, 0, 1], color: "#60a5fa", label: "Z" },
    ];
    ctx.font = "600 11px ui-monospace, SFMono-Regular, Menlo, monospace";
    for (const a of axes) {
      const sx = vecDot(a.vec, cam.right) * len;
      const sy = -vecDot(a.vec, cam.up) * len;
      ctx.strokeStyle = a.color;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(ox, oy);
      ctx.lineTo(ox + sx, oy + sy);
      ctx.stroke();
      ctx.fillStyle = a.color;
      ctx.fillText(a.label, ox + sx * 1.28 - 4, oy + sy * 1.28 + 4);
    }
  }
}
