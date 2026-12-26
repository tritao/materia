/**
 * Zero-dependency IEEE-754 little-endian Binary STL builder for Materia's
 * Manifold-WASM watertight triangle meshes (`machines/web`).
 *
 * Works identically in modern browsers and Node.js V8 with zero external dependencies.
 */

const STL_HEADER_BYTES = 80;
const STL_TRIANGLE_BYTES = 50;
const STL_HEADER_PREFIX = "Materia Web Configurator Binary STL: ";

const IDENTITY_MAT4 = new Float64Array([
  1, 0, 0, 0,
  0, 1, 0, 0,
  0, 0, 1, 0,
  0, 0, 0, 1,
]);

/**
 * Convert a Materia `BlueprintPose` (`{ ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz }`),
 * an Euler pose (`{ x, y, z, rx, ry, rz }` in radians), or a 16-element column-major 4x4 matrix
 * into a column-major Float64Array(16) matching `viewport.js`'s exact world transform.
 */
export function poseToMatrix4(pose) {
  if (!pose) return IDENTITY_MAT4;

  if (ArrayBuffer.isView(pose) || Array.isArray(pose)) {
    if (pose.length === 16) {
      const out = new Float64Array(16);
      for (let i = 0; i < 16; i++) out[i] = Number(pose[i]) || 0;
      return out;
    }
    return IDENTITY_MAT4;
  }

  // Materia BlueprintPose: local X=(xx,xy,xz), local Y=(yx,yy,yz), local Z=(zx,zy,zz), origin=(ox,oy,oz)
  if (typeof pose.xx === "number" && typeof pose.yy === "number" && typeof pose.zz === "number") {
    return new Float64Array([
      pose.xx, pose.xy || 0, pose.xz || 0, 0,
      pose.yx || 0, pose.yy, pose.yz || 0, 0,
      pose.zx || 0, pose.zy || 0, pose.zz, 0,
      pose.ox || 0, pose.oy || 0, pose.oz || 0, 1,
    ]);
  }

  // Euler pose { x, y, z, rx, ry, rz } (Rz * Ry * Rx)
  if (
    typeof pose.x === "number" ||
    typeof pose.y === "number" ||
    typeof pose.z === "number" ||
    typeof pose.rx === "number" ||
    typeof pose.ry === "number" ||
    typeof pose.rz === "number"
  ) {
    const cx = Math.cos(pose.rx || 0);
    const sx = Math.sin(pose.rx || 0);
    const cy = Math.cos(pose.ry || 0);
    const sy = Math.sin(pose.ry || 0);
    const cz = Math.cos(pose.rz || 0);
    const sz = Math.sin(pose.rz || 0);

    const m00 = cz * cy;
    const m10 = sz * cy;
    const m20 = -sy;

    const m01 = cz * sy * sx - sz * cx;
    const m11 = sz * sy * sx + cz * cx;
    const m21 = cy * sx;

    const m02 = cz * sy * cx + sz * sx;
    const m12 = sz * sy * cx - cz * sx;
    const m22 = cy * cx;

    return new Float64Array([
      m00, m10, m20, 0,
      m01, m11, m21, 0,
      m02, m12, m22, 0,
      pose.x || 0, pose.y || 0, pose.z || 0, 1,
    ]);
  }

  return IDENTITY_MAT4;
}

/** Match an occurrence ID directly or as an ancestor of a sub-assembly child path (`parent/child`). */
export function matchesOccurrenceId(meshOccId, filterOccId) {
  if (!filterOccId) return true;
  if (!meshOccId) return false;
  return meshOccId === filterOccId || meshOccId.startsWith(`${filterOccId}/`);
}

function extractPartGeometry(part) {
  if (!part) return null;
  const geom = part.geometry || part;
  const positions = geom.positions;
  const indices = geom.indices;
  if (!positions || !indices || positions.length < 9 || indices.length < 3) return null;
  const matSource = part.matrix || part.pose || null;
  return {
    positions,
    indices,
    pose: matSource,
    occurrenceId: part.occurrenceId || "",
  };
}

function selectMeshParts(meshParts, occurrenceId = null) {
  if (!Array.isArray(meshParts)) return [];
  const selected = [];
  for (const part of meshParts) {
    const g = extractPartGeometry(part);
    if (!g) continue;
    if (occurrenceId && !matchesOccurrenceId(g.occurrenceId, occurrenceId)) continue;
    selected.push(g);
  }
  return selected;
}

/**
 * Compute exact world-space (or local-space if `applyPose === false`) axis-aligned
 * bounding box across all triangles/vertices of the selected mesh parts.
 */
export function computeMeshWorldBounds(meshParts, options = {}) {
  const applyPose = options.applyPose !== false;
  const occurrenceId = options.occurrenceId || null;
  const selected = selectMeshParts(meshParts, occurrenceId);
  if (selected.length === 0) return null;

  let minX = Infinity;
  let minY = Infinity;
  let minZ = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  let maxZ = -Infinity;

  for (const part of selected) {
    const m = applyPose ? poseToMatrix4(part.pose) : IDENTITY_MAT4;
    const pos = part.positions;
    const vertCount = (pos.length / 3) | 0;
    for (let i = 0; i < vertCount; i++) {
      const lx = pos[i * 3 + 0];
      const ly = pos[i * 3 + 1];
      const lz = pos[i * 3 + 2];
      const wx = m[0] * lx + m[4] * ly + m[8] * lz + m[12];
      const wy = m[1] * lx + m[5] * ly + m[9] * lz + m[13];
      const wz = m[2] * lx + m[6] * ly + m[10] * lz + m[14];
      if (!Number.isFinite(wx) || !Number.isFinite(wy) || !Number.isFinite(wz)) continue;
      if (wx < minX) minX = wx;
      if (wy < minY) minY = wy;
      if (wz < minZ) minZ = wz;
      if (wx > maxX) maxX = wx;
      if (wy > maxY) maxY = wy;
      if (wz > maxZ) maxZ = wz;
    }
  }

  if (!Number.isFinite(minX)) return null;
  return {
    min: [minX, minY, minZ],
    max: [maxX, maxY, maxZ],
  };
}

/**
 * Pack one or more resolved Manifold-WASM triangle meshes into a standard
 * IEEE-754 little-endian Binary STL (`84 + 50 * totalTriangles` bytes).
 *
 * @param {Array<object>} meshParts - Meshes from `manifold.buildSceneMeshes(...)` or `{ positions, indices, pose }`.
 * @param {object} [options]
 * @param {string} [options.name="assembly"] - Name appended to the 80-byte STL header.
 * @param {boolean} [options.applyPose=true] - Transform vertices into world mm coordinates using each part's pose.
 * @param {string|null} [options.occurrenceId=null] - Export only parts matching this occurrence (or sub-assembly subtree).
 * @returns {{
 *   bytes: Uint8Array,
 *   buffer: ArrayBuffer,
 *   byteLength: number,
 *   triangleCount: number,
 *   partCount: number,
 *   header: string,
 *   bounds: { min: [number, number, number], max: [number, number, number] } | null
 * }}
 */
export function buildBinaryStl(meshParts, options = {}) {
  const applyPose = options.applyPose !== false;
  const occurrenceId = options.occurrenceId || null;
  const rawName = String(options.name || "assembly")
    .replace(/[\r\n\0]+/g, " ")
    .replace(/[^\x20-\x7e]/g, "?")
    .trim();
  const headerText = `${STL_HEADER_PREFIX}${rawName || "assembly"}`.slice(0, STL_HEADER_BYTES);

  const selected = selectMeshParts(meshParts, occurrenceId);
  let totalTriangles = 0;
  for (const part of selected) {
    totalTriangles += (part.indices.length / 3) | 0;
  }

  const byteLength = STL_HEADER_BYTES + 4 + STL_TRIANGLE_BYTES * totalTriangles;
  const buffer = new ArrayBuffer(byteLength);
  const bytes = new Uint8Array(buffer);
  const view = new DataView(buffer);

  // 80-byte ASCII header (zero-padded, never starts with "solid")
  for (let i = 0; i < headerText.length && i < STL_HEADER_BYTES; i++) {
    bytes[i] = headerText.charCodeAt(i) & 0x7f;
  }

  // uint32 little-endian triangle count
  view.setUint32(STL_HEADER_BYTES, totalTriangles >>> 0, true);

  let minX = Infinity;
  let minY = Infinity;
  let minZ = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  let maxZ = -Infinity;

  let offset = STL_HEADER_BYTES + 4;

  for (const part of selected) {
    const m = applyPose ? poseToMatrix4(part.pose) : IDENTITY_MAT4;
    const m0 = m[0], m1 = m[1], m2 = m[2];
    const m4 = m[4], m5 = m[5], m6 = m[6];
    const m8 = m[8], m9 = m[9], m10 = m[10];
    const m12 = m[12], m13 = m[13], m14 = m[14];

    const pos = part.positions;
    const idx = part.indices;
    const triCount = (idx.length / 3) | 0;

    for (let t = 0; t < triCount; t++) {
      const i0 = idx[t * 3 + 0] * 3;
      const i1 = idx[t * 3 + 1] * 3;
      const i2 = idx[t * 3 + 2] * 3;

      const lx0 = pos[i0], ly0 = pos[i0 + 1], lz0 = pos[i0 + 2];
      const lx1 = pos[i1], ly1 = pos[i1 + 1], lz1 = pos[i1 + 2];
      const lx2 = pos[i2], ly2 = pos[i2 + 1], lz2 = pos[i2 + 2];

      const v0x = m0 * lx0 + m4 * ly0 + m8 * lz0 + m12;
      const v0y = m1 * lx0 + m5 * ly0 + m9 * lz0 + m13;
      const v0z = m2 * lx0 + m6 * ly0 + m10 * lz0 + m14;

      const v1x = m0 * lx1 + m4 * ly1 + m8 * lz1 + m12;
      const v1y = m1 * lx1 + m5 * ly1 + m9 * lz1 + m13;
      const v1z = m2 * lx1 + m6 * ly1 + m10 * lz1 + m14;

      const v2x = m0 * lx2 + m4 * ly2 + m8 * lz2 + m12;
      const v2y = m1 * lx2 + m5 * ly2 + m9 * lz2 + m13;
      const v2z = m2 * lx2 + m6 * ly2 + m10 * lz2 + m14;

      if (v0x < minX) minX = v0x; if (v0x > maxX) maxX = v0x;
      if (v0y < minY) minY = v0y; if (v0y > maxY) maxY = v0y;
      if (v0z < minZ) minZ = v0z; if (v0z > maxZ) maxZ = v0z;
      if (v1x < minX) minX = v1x; if (v1x > maxX) maxX = v1x;
      if (v1y < minY) minY = v1y; if (v1y > maxY) maxY = v1y;
      if (v1z < minZ) minZ = v1z; if (v1z > maxZ) maxZ = v1z;
      if (v2x < minX) minX = v2x; if (v2x > maxX) maxX = v2x;
      if (v2y < minY) minY = v2y; if (v2y > maxY) maxY = v2y;
      if (v2z < minZ) minZ = v2z; if (v2z > maxZ) maxZ = v2z;

      // Outward unit normal: normalize((v1 - v0) x (v2 - v0))
      const e1x = v1x - v0x;
      const e1y = v1y - v0y;
      const e1z = v1z - v0z;
      const e2x = v2x - v0x;
      const e2y = v2y - v0y;
      const e2z = v2z - v0z;

      let nx = e1y * e2z - e1z * e2y;
      let ny = e1z * e2x - e1x * e2z;
      let nz = e1x * e2y - e1y * e2x;
      const nLen = Math.hypot(nx, ny, nz);
      if (Number.isFinite(nLen) && nLen > 1e-12) {
        nx /= nLen;
        ny /= nLen;
        nz /= nLen;
      } else {
        nx = 0;
        ny = 0;
        nz = 0;
      }

      view.setFloat32(offset + 0, nx, true);
      view.setFloat32(offset + 4, ny, true);
      view.setFloat32(offset + 8, nz, true);

      view.setFloat32(offset + 12, v0x, true);
      view.setFloat32(offset + 16, v0y, true);
      view.setFloat32(offset + 20, v0z, true);

      view.setFloat32(offset + 24, v1x, true);
      view.setFloat32(offset + 28, v1y, true);
      view.setFloat32(offset + 32, v1z, true);

      view.setFloat32(offset + 36, v2x, true);
      view.setFloat32(offset + 40, v2y, true);
      view.setFloat32(offset + 44, v2z, true);

      view.setUint16(offset + 48, 0, true);
      offset += STL_TRIANGLE_BYTES;
    }
  }

  return {
    bytes,
    buffer,
    byteLength,
    triangleCount: totalTriangles,
    partCount: selected.length,
    header: headerText,
    bounds: Number.isFinite(minX)
      ? { min: [minX, minY, minZ], max: [maxX, maxY, maxZ] }
      : null,
  };
}
