/**
 * Pure viewport inspection math: face/op attribution, ray picking and the section plane.
 * No DOM or WebGL, so `check.mjs` can verify it in Node.
 */

export const SECTION_AXES = Object.freeze({ x: 0, y: 1, z: 2 });

/** A plane `[nx, ny, nz, w]` that clips nothing. */
export const NO_CLIP_PLANE = Object.freeze([0, 0, 0, 1]);

const CAMERA_HALF_FOV = (21 * Math.PI) / 180;

/** Index of the face whose triangle range holds `triangle`, or -1. Ranges are sorted by `firstIndex`. */
export function faceIndexOfTriangle(faceRanges, triangle) {
  const index = triangle * 3;
  let lo = 0;
  let hi = faceRanges.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    const range = faceRanges[mid];
    if (index < range.firstIndex) hi = mid - 1;
    else if (index >= range.firstIndex + range.indexCount) lo = mid + 1;
    else return mid;
  }
  return -1;
}

/** The index ranges of every face made by op `opIdx`, adjacent ones merged. */
export function opIndexRanges(geometry, opIdx) {
  const out = [];
  if (!geometry.faceOpIds) return out;
  for (let face = 0; face < geometry.faceRanges.length; face++) {
    if (geometry.faceOpIds[face] !== opIdx) continue;
    const { firstIndex, indexCount } = geometry.faceRanges[face];
    const last = out[out.length - 1];
    if (last && last.firstIndex + last.indexCount === firstIndex) last.indexCount += indexCount;
    else out.push({ firstIndex, indexCount });
  }
  return out;
}

/** The authoring feature behind `triangle` of a mesh built with `FACE_OP_IDS`, or null. */
export function featureOfTriangle(geometry, opFeatures, triangle) {
  if (!geometry.faceOpIds) return null;
  const faceIndex = faceIndexOfTriangle(geometry.faceRanges, triangle);
  if (faceIndex < 0) return null;
  const opIdx = geometry.faceOpIds[faceIndex];
  const feature = (opFeatures && opFeatures[opIdx]) || null;
  return {
    opIdx,
    faceIndex,
    featureId: feature ? feature.featureId : null,
    label: feature ? feature.label : `op ${opIdx}`,
    kind: feature ? feature.kind : "",
    line: feature ? feature.line : null,
  };
}

/** Badge text such as `#corners · Fillet`. */
export function featureBadgeText(info) {
  const kind = info.kind ? info.kind[0].toUpperCase() + info.kind.slice(1) : "Feature";
  return info.featureId ? `#${info.featureId} · ${kind}` : info.label;
}

/** Offset in mm from the bounds centre for a slider position of -50..50 percent. */
export function sectionOffsetMm(bounds, axis, percent) {
  const i = SECTION_AXES[axis];
  return (percent / 100) * (bounds.max[i] - bounds.min[i]);
}

/**
 * The clip plane `[nx, ny, nz, w]` for a section at `offsetMm` from the bounds centre. A point `p` is
 * discarded when `dot(p, n) + w < 0`: by default the side above the plane, with `flip` the side below.
 */
export function sectionPlane(axis, offsetMm, bounds, flip = false) {
  if (!(axis in SECTION_AXES) || !bounds) return NO_CLIP_PLANE.slice();
  const i = SECTION_AXES[axis];
  const position = (bounds.min[i] + bounds.max[i]) * 0.5 + offsetMm;
  const sign = flip ? 1 : -1;
  const plane = [0, 0, 0, -sign * position];
  plane[i] = sign;
  return plane;
}

export function isClipped(point, plane) {
  return point[0] * plane[0] + point[1] * plane[1] + point[2] * plane[2] + plane[3] < 0;
}

/** Four corners of the section frame: the bounds cross-section at the plane, padded by 4 percent. */
export function sectionFrameCorners(axis, offsetMm, bounds) {
  const i = SECTION_AXES[axis];
  const u = (i + 1) % 3;
  const v = (i + 2) % 3;
  const pad = 0.04 * Math.max(...[0, 1, 2].map((k) => bounds.max[k] - bounds.min[k]));
  return [
    [bounds.min[u] - pad, bounds.min[v] - pad],
    [bounds.max[u] + pad, bounds.min[v] - pad],
    [bounds.max[u] + pad, bounds.max[v] + pad],
    [bounds.min[u] - pad, bounds.max[v] + pad],
  ].map(([cu, cv]) => {
    const corner = [0, 0, 0];
    corner[i] = (bounds.min[i] + bounds.max[i]) * 0.5 + offsetMm;
    corner[u] = cu;
    corner[v] = cv;
    return corner;
  });
}

/** World ray through a canvas point, matching the viewport's 42 degree perspective camera. */
export function cameraRay(camera, x, y, width, height) {
  const tanHalf = Math.tan(CAMERA_HALF_FOV);
  const sx = ((2 * x) / width - 1) * tanHalf * (width / height);
  const sy = (1 - (2 * y) / height) * tanHalf;
  return {
    origin: camera.eye.slice(),
    direction: [0, 1, 2].map((k) => camera.forward[k] + camera.right[k] * sx + camera.up[k] * sy),
  };
}

/** `v` in the local frame of a rigid `pose`; points are taken relative to its origin. */
function toLocal(pose, v, isPoint) {
  if (!pose) return v;
  const x = v[0] - (isPoint ? pose.ox : 0);
  const y = v[1] - (isPoint ? pose.oy : 0);
  const z = v[2] - (isPoint ? pose.oz : 0);
  return [
    x * pose.xx + y * pose.xy + z * pose.xz,
    x * pose.yx + y * pose.yy + z * pose.yz,
    x * pose.zx + y * pose.zy + z * pose.zz,
  ];
}

/** Moller-Trumbore distance along the ray to the triangle at vertex indices `a`, `b`, `c`, or -1. */
function intersect(o, d, p, a, b, c) {
  const ax = p[a * 3], ay = p[a * 3 + 1], az = p[a * 3 + 2];
  const e1x = p[b * 3] - ax, e1y = p[b * 3 + 1] - ay, e1z = p[b * 3 + 2] - az;
  const e2x = p[c * 3] - ax, e2y = p[c * 3 + 1] - ay, e2z = p[c * 3 + 2] - az;
  const hx = d[1] * e2z - d[2] * e2y, hy = d[2] * e2x - d[0] * e2z, hz = d[0] * e2y - d[1] * e2x;
  const det = e1x * hx + e1y * hy + e1z * hz;
  if (Math.abs(det) < 1e-12) return -1;
  const tx = o[0] - ax, ty = o[1] - ay, tz = o[2] - az;
  const u = (tx * hx + ty * hy + tz * hz) / det;
  if (u < 0 || u > 1) return -1;
  const qx = ty * e1z - tz * e1y, qy = tz * e1x - tx * e1z, qz = tx * e1y - ty * e1x;
  const v = (d[0] * qx + d[1] * qy + d[2] * qz) / det;
  if (v < 0 || u + v > 1) return -1;
  return (e2x * qx + e2y * qy + e2z * qz) / det;
}

/** The nearest triangle of `meshes` hit by a world ray, skipping what `plane` clips away. */
export function raycastMeshes(meshes, ray, plane = NO_CLIP_PLANE) {
  let best = null;
  for (let meshIndex = 0; meshIndex < meshes.length; meshIndex++) {
    const { geometry, pose } = meshes[meshIndex];
    const origin = toLocal(pose, ray.origin, true);
    const direction = toLocal(pose, ray.direction, false);
    const { positions, indices } = geometry;
    for (let i = 0; i < indices.length; i += 3) {
      const t = intersect(origin, direction, positions, indices[i], indices[i + 1], indices[i + 2]);
      if (t <= 0 || (best && t >= best.t)) continue;
      const point = [0, 1, 2].map((k) => ray.origin[k] + ray.direction[k] * t);
      if (isClipped(point, plane)) continue;
      best = { meshIndex, triangle: i / 3, t, point };
    }
  }
  return best;
}
