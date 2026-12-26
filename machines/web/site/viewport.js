/**
 * Zero-dependency pure-JS 3D perspective viewport for Materia's pure-data `previewScene`.
 *
 * Renders world-space boxes and cylinders (Z-up right-handed engineering coordinates in mm)
 * with Lambertian shading, translucent enclosures, floor grid, XYZ axis gizmo, and smooth
 * orbit / pan / zoom pointer interaction.
 */

const CYL_SEGMENTS = 14;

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
  const clean = (hex || "#64748b").replace("#", "");
  const n = parseInt(clean.length === 3 ? clean.replace(/(.)/g, "$1$1") : clean, 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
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

function tessellateScene(scene) {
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
      // End caps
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
  constructor(canvas) {
    this.canvas = canvas;
    this.ctx = canvas.getContext("2d");
    this.scene = null;
    this.faces = [];
    this.selectedOccurrence = null;

    this.yaw = -0.68;
    this.pitch = 0.46;
    this.distance = 2200;
    this.target = [0, 0, 400];

    this.dragging = null;
    this.lastX = 0;
    this.lastY = 0;

    this._bindEvents();
    this._observeResize();
  }

  setScene(scene, fitCamera = false) {
    this.scene = scene;
    this.faces = tessellateScene(scene);
    if (fitCamera) this.fit();
    this.render();
  }

  setSelectedOccurrence(occId) {
    this.selectedOccurrence = occId;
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
    this.target = [
      (min[0] + max[0]) * 0.5,
      (min[1] + max[1]) * 0.5,
      (min[2] + max[2]) * 0.5,
    ];
    const span = Math.hypot(max[0] - min[0], max[1] - min[1], max[2] - min[2]);
    this.distance = Math.max(350, span * 1.45);
    this.render();
  }

  _bindEvents() {
    this.canvas.addEventListener("pointerdown", (e) => {
      this.canvas.setPointerCapture(e.pointerId);
      this.dragging = e.button === 2 || e.shiftKey ? "pan" : "orbit";
      this.lastX = e.clientX;
      this.lastY = e.clientY;
    });
    this.canvas.addEventListener("pointermove", (e) => {
      if (!this.dragging) return;
      const dx = e.clientX - this.lastX;
      const dy = e.clientY - this.lastY;
      this.lastX = e.clientX;
      this.lastY = e.clientY;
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
    const endDrag = () => {
      this.dragging = null;
    };
    this.canvas.addEventListener("pointerup", endDrag);
    this.canvas.addEventListener("pointercancel", endDrag);
    this.canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    this.canvas.addEventListener(
      "wheel",
      (e) => {
        e.preventDefault();
        const factor = Math.exp(e.deltaY * 0.0012);
        this.distance = Math.max(120, Math.min(18000, this.distance * factor));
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

  render() {
    const rect = this.canvas.getBoundingClientRect();
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const w = Math.max(1, Math.floor(rect.width));
    const h = Math.max(1, Math.floor(rect.height));
    if (this.canvas.width !== Math.floor(w * dpr) || this.canvas.height !== Math.floor(h * dpr)) {
      this.canvas.width = Math.floor(w * dpr);
      this.canvas.height = Math.floor(h * dpr);
    }

    const ctx = this.ctx;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

    // Background gradient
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

    // Floor grid at Z = 0
    this._drawFloorGrid(ctx, project);

    // Project & sort faces
    const light1 = vecNorm([0.45, -0.55, 0.7]);
    const light2 = vecNorm([-0.6, 0.4, 0.4]);
    const drawList = [];

    for (const face of this.faces) {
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

      // Backface culling for opaque faces (in camera space via signed screen area)
      if (face.opacity >= 0.99 && pts.length >= 3) {
        const area =
          (pts[1].x - pts[0].x) * (pts[2].y - pts[0].y) -
          (pts[1].y - pts[0].y) * (pts[2].x - pts[0].x);
        // Canvas Y is down, so counter-clockwise world faces have negative area when front-facing
        if (area > 0) continue;
      }

      const avgZ = sumZ / pts.length;
      const d1 = Math.max(0, vecDot(face.normal, light1));
      const d2 = Math.max(0, vecDot(face.normal, light2));
      let intensity = 0.34 + 0.56 * d1 + 0.22 * d2;

      const isSelected =
        this.selectedOccurrence &&
        (face.occId === this.selectedOccurrence || face.occId.startsWith(this.selectedOccurrence + "/"));
      const rgb = isSelected ? [56, 189, 248] : face.rgb;
      if (isSelected) intensity = Math.min(1.25, intensity * 1.18);

      drawList.push({
        pts,
        z: avgZ,
        fill: shadeColor(rgb, intensity, face.opacity),
        stroke: isSelected
          ? "rgba(186, 230, 253, 0.7)"
          : face.outline
            ? "rgba(15, 23, 42, 0.38)"
            : null,
        translucent: face.opacity < 0.99,
      });
    }

    // Painter's order: opaque back-to-front first, then translucent back-to-front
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

    // Corner XYZ orientation triad
    this._drawAxisTriad(ctx, cam, w, h);
  }

  _drawFloorGrid(ctx, project) {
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

  _drawAxisTriad(ctx, cam, _w, h) {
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
