/**
 * Zero-dependency Wasm-GC configurator + Manifold wasm32 mesh engine loaders
 * for the Materia 20-Machine Web Configurator (`machines/web`).
 *
 * Both loaders work identically in modern browsers (`fetch("./*.wasm")`) and
 * Node.js (`readFileSync(".../*.wasm")`) with zero external dependencies.
 */

const FEATURE_OP_STRIDE = 128;
const MESH_META_BYTES = 88;
const MAX_MESH_CACHE_ENTRIES = 512;

export const CAD_FEATURE_OP_BOX = 1;
export const CAD_FEATURE_OP_CYLINDER = 2;
export const CAD_FEATURE_OP_HOLE = 3;
export const CAD_FEATURE_OP_FUSE = 4;
export const CAD_FEATURE_OP_CUT = 5;
export const CAD_FEATURE_OP_COMMON = 6;
export const CAD_FEATURE_OP_TRANSLATE = 7;
export const CAD_FEATURE_OP_TRANSFORM = 8;
export const CAD_FEATURE_OP_SPHERE = 9;
export const CAD_FEATURE_OP_FILLET = 10;
export const CAD_FEATURE_OP_CHAMFER = 11;
export const CAD_FEATURE_OP_EXTRUDE = 12;
export const CAD_FEATURE_OP_REVOLVE = 13;
export const CAD_FEATURE_OP_LINEAR_PATTERN = 14;
export const CAD_FEATURE_OP_CIRCULAR_PATTERN = 15;
export const CAD_FEATURE_OP_MESH_INPUT = 16;
export const CAD_FEATURE_OP_LOFT = 17;
export const CAD_FEATURE_OP_SWEEP = 18;
export const CAD_FEATURE_OP_SHELL = 19;
export const CAD_FEATURE_OP_MIRROR = 20;
export const CAD_FEATURE_OP_DRAFT = 21;
export const CAD_FEATURE_OP_RIB = 22;
export const CAD_FEATURE_OP_SPLIT = 23;
export const CAD_FEATURE_OP_IMPORT_MESH = 24;
export const CAD_FEATURE_HOLE_FLAG_NONE = 0;
export const CAD_FEATURE_HOLE_FLAG_COUNTERBORE = 1;
export const CAD_FEATURE_HOLE_FLAG_COUNTERSINK = 2;
export const CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE = 0;
export const CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE = 1;
export const CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT = 1;
export const CAD_FEATURE_OP_FLAG_LOFT_RULED = 1;
export const CAD_FEATURE_OP_FLAG_SWEEP_CLOSED = 1;
export const CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS = 2;
export const CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL = 1;
export const CAD_FEATURE_RIB_FLAG_NONE = 0;
export const CAD_FEATURE_RIB_FLAG_OPEN_WEB = 1;
export const CAD_FEATURE_RIB_FLAG_SIDE_POSITIVE = 2;
export const CAD_FEATURE_RIB_FLAG_SIDE_NEGATIVE = 4;
export const CAD_FEATURE_EDGE_SELECT_ALL = 0;
export const CAD_FEATURE_EDGE_SELECT_TOP = 1;
export const CAD_FEATURE_EDGE_SELECT_BOTTOM = 2;
export const CAD_FEATURE_EDGE_SELECT_VERTICAL = 4;
export const CAD_FEATURE_EDGE_SELECT_FEATURE_TAG = 8;
export const CAD_FEATURE_FACE_SELECT_NONE = 0;
export const CAD_FEATURE_FACE_SELECT_TOP = 1;
export const CAD_FEATURE_FACE_SELECT_BOTTOM = 2;
export const CAD_FEATURE_FACE_SELECT_FRONT = 4;
export const CAD_FEATURE_FACE_SELECT_BACK = 8;
export const CAD_FEATURE_FACE_SELECT_LEFT = 16;
export const CAD_FEATURE_FACE_SELECT_RIGHT = 32;
export const CAD_FEATURE_FACE_SELECT_FEATURE_TAG = 64;
export const CAD_FEATURE_OP_FLAG_SHELL_OUTWARD = 128;

function readNullTerminated(memory, address) {
  const bytes = new Uint8Array(memory.buffer);
  let end = address;
  while (end < bytes.length && bytes[end] !== 0) end++;
  return bytes.subarray(address, end);
}

function formatWasmError(exports, err) {
  try {
    if (
      err instanceof WebAssembly.Exception &&
      exports.__haxeon_exception &&
      err.is(exports.__haxeon_exception) &&
      typeof exports["runtime.wasm.Uncaught.text"] === "function"
    ) {
      const ref = err.getArg(exports.__haxeon_exception, 0);
      const text = exports["runtime.wasm.Uncaught.text"](ref);
      const len = exports["runtime.wasm.Uncaught.byteLength"](text);
      const buf = new Uint8Array(len);
      for (let i = 0; i < len; i++) {
        buf[i] = exports["runtime.wasm.Uncaught.byteAt"](text, i);
      }
      return new Error(`Wasm-GC configurator exception: ${new TextDecoder().decode(buf)}`);
    }
  } catch (_) {
    // Fall back to original error.
  }
  return err;
}

async function instantiateWasmSource(source, imports, label) {
  if (typeof Response !== "undefined" && (source instanceof Response || source instanceof Promise)) {
    const response = await source;
    if (!response.ok) {
      throw new Error(`Failed to fetch ${label}: HTTP ${response.status}`);
    }
    const contentType = response.headers.get("content-type") || "";
    if (typeof WebAssembly.instantiateStreaming === "function" && contentType.startsWith("application/wasm")) {
      return (await WebAssembly.instantiateStreaming(response, imports)).instance;
    }
    return (await WebAssembly.instantiate(await response.arrayBuffer(), imports)).instance;
  }
  return (await WebAssembly.instantiate(source, imports)).instance;
}

export async function loadConfigurator(source) {
  let memory = null;
  let printed = "";
  const decoder = new TextDecoder();

  const write = (address, isError) => {
    if (isError || !memory) return;
    printed += decoder.decode(readNullTerminated(memory, address));
  };

  const imports = {
    haxeon_host: {
      print: (address) => write(address, 0),
      write_output: write,
      flush_output: () => {},
    },
    haxeon_runtime: {
      __math_cos: Math.cos,
      __math_sin: Math.sin,
      __math_tan: Math.tan,
      __math_acos: Math.acos,
      __math_asin: Math.asin,
      __math_atan: Math.atan,
      __math_atan2: Math.atan2,
      __math_pow: Math.pow,
      __math_round: (value) => Math.floor(value + 0.5),
    },
  };

  const instance = await instantiateWasmSource(source, imports, "configurator.wasm");
  const exports = instance.exports;
  memory = exports.memory;

  const charFn = exports["machines.web.ConfiguratorWasm.char"];
  const clearFn = exports["machines.web.ConfiguratorWasm.clear"];
  const dispatchFn = exports["machines.web.ConfiguratorWasm.dispatch"];
  if (typeof charFn !== "function" || typeof dispatchFn !== "function") {
    throw new Error("Unexpected Wasm-GC configurator exports");
  }

  try {
    exports.main();
  } catch (err) {
    throw formatWasmError(exports, err);
  }

  function send(request) {
    printed = "";
    if (typeof clearFn === "function") clearFn();
    const payload = JSON.stringify(request);
    for (const ch of payload) {
      charFn(ch.codePointAt(0));
    }
    try {
      dispatchFn();
    } catch (err) {
      throw formatWasmError(exports, err);
    }
    const lines = printed.trim().split("\n");
    const lastLine = lines[lines.length - 1];
    if (!lastLine) {
      throw new Error(`Configurator produced empty response for op "${request.op}"`);
    }
    return JSON.parse(lastLine);
  }

  return {
    listMachines: () => send({ op: "listMachines" }),
    openMachine: (machineId) => send({ op: "openMachine", machineId }),
    listVariants: (machineId) => send({ op: "listVariants", machineId }),
    setVariant: (machineId, variantId) =>
      send({ op: "setVariant", machineId, variantId: variantId == null ? "assembly" : String(variantId) }),
    evaluateJobOverlay: (machineId, variantId, paramsJson = null) => {
      const req = {
        op: "evaluateJobOverlay",
        machineId,
        variantId: variantId == null ? "assembly" : String(variantId),
      };
      if (paramsJson != null) {
        req.paramsJson = typeof paramsJson === "string" ? paramsJson : JSON.stringify(paramsJson);
      }
      return send(req);
    },
    exportCam: (machineId, variantId = null, format = null) => {
      const req = { op: "exportCam", machineId };
      if (variantId != null) req.variantId = String(variantId);
      if (format != null) req.format = String(format);
      return send(req);
    },
    setParam: (machineId, occId, paramName, rawText) =>
      send({ op: "setParam", machineId, occId, paramName, rawText: String(rawText) }),
    setAssemblyParam: (machineId, paramName, rawText) =>
      send({ op: "setAssemblyParam", machineId, paramName, rawText: String(rawText) }),
    setJointValue: (machineId, jointKey, value) =>
      send({ op: "setJointValue", machineId, jointKey, value: Number(value) }),
    beginDrag: (machineId, occId, grabX = null, grabY = null, grabZ = null) => {
      const req = { op: "beginDrag", machineId, occId: String(occId) };
      if (typeof grabX === "number" && Number.isFinite(grabX)) req.grabX = grabX;
      if (typeof grabY === "number" && Number.isFinite(grabY)) req.grabY = grabY;
      if (typeof grabZ === "number" && Number.isFinite(grabZ)) req.grabZ = grabZ;
      return send(req);
    },
    updateDrag: (machineId, dxMm, dyMm, dzMm) =>
      send({ op: "updateDrag", machineId, dxMm: Number(dxMm), dyMm: Number(dyMm), dzMm: Number(dzMm) }),
    endDrag: (machineId) => send({ op: "endDrag", machineId }),
    resetJoints: (machineId) => send({ op: "resetJoints", machineId }),
    renderDrawingSvg: (machineId) => send({ op: "renderDrawingSvg", machineId }),
    evaluatePartHxon: (source, paramsJson = null) => {
      const req = { op: "evaluatePartHxon", source: String(source) };
      if (paramsJson != null) {
        req.paramsJson = typeof paramsJson === "string" ? paramsJson : JSON.stringify(paramsJson);
      }
      return send(req);
    },
    listPartPresets: () => send({ op: "listPartPresets" }),
    resetMachine: (machineId) => send({ op: "resetMachine", machineId }),
    evaluateAssembly: (source, joints = null) => {
      const req = { op: "evaluateAssembly", source: String(source) };
      if (joints && typeof joints === "object") req.joints = joints;
      return send(req);
    },
  };
}

/** Canonical collision-free content key for memoizing local-space FeatureGraph meshes. */
function programCacheKey(program, circularSegments) {
  const outIdx = typeof program.outputOpIndex === "number" ? program.outputOpIndex : -1;
  const parts = [`s=${circularSegments}|o=${outIdx}`];
  for (const op of program.ops) {
    const a = op.a || [0, 0, 0];
    const b = op.b || [0, 0, 0];
    const c = op.c || [0, 0, 0];
    parts.push(
      `${op.opcode},${op.flags || 0},${op.target ?? -1},${op.tool ?? -1},` +
        `${a[0]},${a[1]},${a[2]},${b[0]},${b[1]},${b[2]},${c[0]},${c[1]},${c[2]},` +
        `${op.p0 || 0},${op.p1 || 0},${op.p2 || 0},${op.p3 || 0},` +
        `${op.profileLoopOffset || 0},${op.profileLoopCount || 0}`
    );
  }
  if (program.profileLoopCounts && program.profileLoopCounts.length > 0) {
    parts.push("lc=" + program.profileLoopCounts.join(","));
  }
  if (program.profileLoopZ && program.profileLoopZ.length > 0) {
    parts.push("lz=" + program.profileLoopZ.join(","));
  }
  if (program.profileXy && program.profileXy.length > 0) {
    parts.push("xy=" + program.profileXy.join(","));
  }
  if (program.pathPointCounts && program.pathPointCounts.length > 0) {
    parts.push("pc=" + program.pathPointCounts.join(","));
  }
  if (program.pathXyz && program.pathXyz.length > 0) {
    parts.push("px=" + program.pathXyz.join(","));
  }
  if (program.importedMeshes && program.importedMeshes.length > 0) {
    parts.push(
      "im=" +
        program.importedMeshes
          .map((m) => `${m.sha256 || ""}:${m.xyz ? m.xyz.length : 0}:${m.indices ? m.indices.length : 0}`)
          .join(",")
    );
  }
  return parts.join(";");
}

function nowMs() {
  return typeof performance !== "undefined" && typeof performance.now === "function"
    ? performance.now()
    : Date.now();
}

/**
 * Load `manifold-preview.wasm` (vendored elalish/manifold v3.5.5 + manifold_feature_graph.cpp)
 * with a clean zero-dependency WASI shim and content-hash mesh memoization.
 */
export async function loadManifoldEngine(source) {
  const decoder = new TextDecoder();
  const wasiImports = {
    wasi_snapshot_preview1: {
      fd_close: () => 0,
      fd_seek: () => 0,
      fd_write: () => 0,
      proc_exit: (code) => {
        throw new Error(`manifold-preview.wasm exited unexpectedly with code ${code}`);
      },
    },
  };

  const instance = await instantiateWasmSource(source, wasiImports, "manifold-preview.wasm");
  const exports = instance.exports;
  if (typeof exports._initialize === "function") {
    exports._initialize();
  }

  const stride = typeof exports.mw_op_stride === "function" ? exports.mw_op_stride() : FEATURE_OP_STRIDE;
  if (stride !== FEATURE_OP_STRIDE) {
    throw new Error(`Unexpected manifold-preview.wasm op stride ${stride} (expected ${FEATURE_OP_STRIDE})`);
  }

  const cache = new Map();
  let nextGeomId = 1;
  let totalCompiles = 0;
  let totalCacheHits = 0;

  function readLastError() {
    const ptr = exports.mw_last_error();
    if (!ptr) return "unknown Manifold error";
    return decoder.decode(readNullTerminated(exports.memory, ptr));
  }

  function executeFeatureGraph(program, circularSegments = 32) {
    if (!program || !Array.isArray(program.ops) || program.ops.length === 0) {
      throw new Error("FeatureGraph program must contain at least one op");
    }

    const key = programCacheKey(program, circularSegments);
    const cached = cache.get(key);
    if (cached) {
      totalCacheHits++;
      // Refresh LRU order
      cache.delete(key);
      cache.set(key, cached);
      return { geometry: cached, cacheHit: true, compileMs: 0 };
    }

    const t0 = nowMs();
    const opCount = program.ops.length;
    const profileXy = Array.isArray(program.profileXy) ? program.profileXy : [];
    const profileLoopCounts = Array.isArray(program.profileLoopCounts) ? program.profileLoopCounts : [];
    const profileLoopZ = Array.isArray(program.profileLoopZ) ? program.profileLoopZ : [];
    const pathXyz = Array.isArray(program.pathXyz) ? program.pathXyz : [];
    const importedMeshes = Array.isArray(program.importedMeshes) ? program.importedMeshes : [];
    const outputOpIndex = typeof program.outputOpIndex === "number" ? program.outputOpIndex : -1;

    const flatMeshXyz = [];
    const flatMeshIndices = [];
    const meshSlices = [];
    for (const m of importedMeshes) {
      const xyzOffset = flatMeshXyz.length;
      const idxOffset = flatMeshIndices.length;
      const mXyz = m && Array.isArray(m.xyz) ? m.xyz : [];
      const mIdx = m && Array.isArray(m.indices) ? m.indices : [];
      for (let k = 0; k < mXyz.length; k++) flatMeshXyz.push(mXyz[k]);
      for (let k = 0; k < mIdx.length; k++) flatMeshIndices.push(mIdx[k] >>> 0);
      meshSlices.push({
        xyzOffset,
        vertexCount: Math.floor(mXyz.length / 3),
        indexOffset: idxOffset,
        indexCount: mIdx.length,
      });
    }

    const opsPtr = exports.mw_alloc(opCount * FEATURE_OP_STRIDE);
    const xyPtr = profileXy.length > 0 ? exports.mw_alloc(profileXy.length * 8) : 0;
    const lcPtr = profileLoopCounts.length > 0 ? exports.mw_alloc(profileLoopCounts.length * 4) : 0;
    const lzPtr = profileLoopZ.length > 0 ? exports.mw_alloc(profileLoopZ.length * 8) : 0;
    const pxPtr = pathXyz.length > 0 ? exports.mw_alloc(pathXyz.length * 8) : 0;
    const mxPtr = flatMeshXyz.length > 0 ? exports.mw_alloc(flatMeshXyz.length * 8) : 0;
    const miPtr = flatMeshIndices.length > 0 ? exports.mw_alloc(flatMeshIndices.length * 4) : 0;
    const metaPtr = exports.mw_alloc(MESH_META_BYTES);

    try {
      const dv = new DataView(exports.memory.buffer);
      for (let i = 0; i < opCount; i++) {
        const op = program.ops[i];
        const base = opsPtr + i * FEATURE_OP_STRIDE;
        const a = op.a || [0, 0, 0];
        const b = op.b || [0, 0, 0];
        const c = op.c || [0, 0, 0];

        let p0 = op.p0 || 0;
        let p1 = op.p1 || 0;
        let p2 = op.p2 || 0;
        let p3 = op.p3 || 0;
        let loopOff = (op.profileLoopOffset || 0) >>> 0;
        let loopCnt = (op.profileLoopCount || 0) >>> 0;
        if (op.opcode === CAD_FEATURE_OP_IMPORT_MESH) {
          const slice = meshSlices[Math.round(p0)];
          if (slice) {
            p0 = slice.xyzOffset;
            p2 = slice.indexOffset;
            p3 = 0;
            loopOff = slice.vertexCount >>> 0;
            loopCnt = slice.indexCount >>> 0;
          }
        }

        dv.setUint32(base + 0, op.opcode >>> 0, true);
        dv.setUint32(base + 4, (op.flags || 0) >>> 0, true);
        dv.setInt32(base + 8, op.target ?? -1, true);
        dv.setInt32(base + 12, op.tool ?? -1, true);
        dv.setFloat64(base + 16, a[0] || 0, true);
        dv.setFloat64(base + 24, a[1] || 0, true);
        dv.setFloat64(base + 32, a[2] || 0, true);
        dv.setFloat64(base + 40, b[0] || 0, true);
        dv.setFloat64(base + 48, b[1] || 0, true);
        dv.setFloat64(base + 56, b[2] || 0, true);
        dv.setFloat64(base + 64, c[0] || 0, true);
        dv.setFloat64(base + 72, c[1] || 0, true);
        dv.setFloat64(base + 80, c[2] || 0, true);
        dv.setFloat64(base + 88, p0, true);
        dv.setFloat64(base + 96, p1, true);
        dv.setFloat64(base + 104, p2, true);
        dv.setFloat64(base + 112, p3, true);
        dv.setUint32(base + 120, loopOff, true);
        dv.setUint32(base + 124, loopCnt, true);
      }

      if (xyPtr) {
        new Float64Array(exports.memory.buffer, xyPtr, profileXy.length).set(profileXy);
      }
      if (lcPtr) {
        new Uint32Array(exports.memory.buffer, lcPtr, profileLoopCounts.length).set(profileLoopCounts);
      }
      if (lzPtr) {
        new Float64Array(exports.memory.buffer, lzPtr, profileLoopZ.length).set(profileLoopZ);
      }
      if (pxPtr) {
        new Float64Array(exports.memory.buffer, pxPtr, pathXyz.length).set(pathXyz);
      }
      if (mxPtr) {
        new Float64Array(exports.memory.buffer, mxPtr, flatMeshXyz.length).set(flatMeshXyz);
      }
      if (miPtr) {
        new Uint32Array(exports.memory.buffer, miPtr, flatMeshIndices.length).set(flatMeshIndices);
      }

      const rc =
        importedMeshes.length > 0 && typeof exports.mw_execute_feature_graph_with_meshes === "function"
          ? exports.mw_execute_feature_graph_with_meshes(
              opsPtr,
              opCount,
              xyPtr,
              profileXy.length,
              lcPtr,
              profileLoopCounts.length,
              lzPtr,
              profileLoopZ.length,
              pxPtr,
              pathXyz.length,
              mxPtr,
              flatMeshXyz.length,
              miPtr,
              flatMeshIndices.length,
              outputOpIndex,
              0,
              circularSegments,
              metaPtr
            )
          : exports.mw_execute_feature_graph(
              opsPtr,
              opCount,
              xyPtr,
              profileXy.length,
              lcPtr,
              profileLoopCounts.length,
              lzPtr,
              profileLoopZ.length,
              pxPtr,
              pathXyz.length,
              outputOpIndex,
              0,
              circularSegments,
              metaPtr
            );

      if (rc !== 0) {
        throw new Error(`Manifold execution failed (code ${rc}): ${readLastError()}`);
      }

      // Refresh buffer view after WASM call (linear memory may have grown).
      const memBuf = exports.memory.buffer;
      const meta = new DataView(memBuf, metaPtr, MESH_META_BYTES);
      const vertexCount = meta.getUint32(0, true);
      const triangleCount = meta.getUint32(4, true);
      const indexCount = meta.getUint32(8, true);
      const watertight = meta.getUint32(12, true) === 1;
      const skippedBrepOps = meta.getUint32(16, true);
      const positionsPtr = meta.getUint32(20, true);
      const normalsPtr = meta.getUint32(24, true);
      const indicesPtr = meta.getUint32(28, true);
      const volume = meta.getFloat64(32, true);
      const bounds = {
        min: [meta.getFloat64(40, true), meta.getFloat64(48, true), meta.getFloat64(56, true)],
        max: [meta.getFloat64(64, true), meta.getFloat64(72, true), meta.getFloat64(80, true)],
      };

      const positions = new Float32Array(new Float32Array(memBuf, positionsPtr, vertexCount * 3));
      const normals = new Float32Array(new Float32Array(memBuf, normalsPtr, vertexCount * 3));
      const indices = new Uint32Array(new Uint32Array(memBuf, indicesPtr, indexCount));

      exports.mw_release_mesh();

      const geometry = {
        id: nextGeomId++,
        key,
        positions,
        normals,
        indices,
        vertexCount,
        triangleCount,
        indexCount,
        watertight,
        skippedBrepOps,
        volume,
        bounds,
      };

      if (cache.size >= MAX_MESH_CACHE_ENTRIES) {
        const oldestKey = cache.keys().next().value;
        cache.delete(oldestKey);
      }
      cache.set(key, geometry);
      totalCompiles++;

      return { geometry, cacheHit: false, compileMs: nowMs() - t0 };
    } finally {
      exports.mw_free(metaPtr);
      if (miPtr) exports.mw_free(miPtr);
      if (mxPtr) exports.mw_free(mxPtr);
      if (pxPtr) exports.mw_free(pxPtr);
      if (lzPtr) exports.mw_free(lzPtr);
      if (lcPtr) exports.mw_free(lcPtr);
      if (xyPtr) exports.mw_free(xyPtr);
      exports.mw_free(opsPtr);
    }
  }

  /**
   * Evaluate every part program in `previewScene.parts` via Manifold-WASM with
   * content-hash memoization so repeated instances and unchanged parts during
   * slider/joint drags compile 0 times.
   */
  function buildSceneMeshes(previewScene, circularSegments = 32) {
    const parts = previewScene && Array.isArray(previewScene.parts) ? previewScene.parts : [];
    const meshes = [];
    let totalTriangles = 0;
    let totalVertices = 0;
    let totalVolume = 0;
    let watertightCount = 0;
    let compileCount = 0;
    let cacheHits = 0;
    let compileMs = 0;

    for (const part of parts) {
      if (!part || !Array.isArray(part.ops) || part.ops.length === 0) continue;
      const res = executeFeatureGraph(part, circularSegments);
      const g = res.geometry;
      meshes.push({
        occurrenceId: part.occurrenceId,
        partName: part.partName || part.occurrenceId,
        componentId: part.componentId || "",
        color: part.color || "#64748b",
        opacity: typeof part.opacity === "number" ? part.opacity : 1.0,
        pose: part.pose,
        geometry: g,
        vertexCount: g.vertexCount,
        triangleCount: g.triangleCount,
        watertight: g.watertight,
        volume: g.volume,
        bounds: g.bounds,
        cacheHit: res.cacheHit,
      });
      totalTriangles += g.triangleCount;
      totalVertices += g.vertexCount;
      totalVolume += g.volume;
      if (g.watertight) watertightCount++;
      if (res.cacheHit) cacheHits++;
      else compileCount++;
      compileMs += res.compileMs;
    }

    return {
      meshes,
      stats: {
        partCount: meshes.length,
        totalTriangles,
        totalVertices,
        totalVolume,
        watertightCount,
        allWatertight: meshes.length > 0 && watertightCount === meshes.length,
        compileCount,
        cacheHits,
        compileMs,
      },
    };
  }

  return {
    executeFeatureGraph,
    buildSceneMeshes,
    getStats: () => ({
      cacheSize: cache.size,
      totalCompiles,
      totalCacheHits,
    }),
    clearCache: () => cache.clear(),
  };
}
