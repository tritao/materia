/**
 * Zero-dependency Wasm-GC loader for the Materia Pure-Data AEC Viewer & Configurator (`aec/web`).
 *
 * Works identically in modern browsers (`fetch("./aec-web.wasm")`) and Node.js (`readFileSync(...)`).
 */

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
      return new Error(`Wasm-GC AEC engine exception: ${new TextDecoder().decode(buf)}`);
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

export async function loadAecEngine(source) {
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
    std: {
      sys_time: () => Date.now() / 1000.0,
    },
    haxeon_runtime: {
      __sys_monotonic_time: () =>
        typeof performance !== "undefined" ? performance.now() / 1000.0 : Date.now() / 1000.0,
      __math_ceil: Math.ceil,
      __math_floor: Math.floor,
      __math_round: Math.round,
      __math_is_nan: Number.isNaN,
      __math_fmod: (left, right) => left % right,
      __math_pow: Math.pow,
      __math_sqrt: Math.sqrt,
      __math_sin: Math.sin,
      __math_cos: Math.cos,
      __math_tan: Math.tan,
      __math_acos: Math.acos,
      __math_asin: Math.asin,
      __math_atan: Math.atan,
      __math_atan2: Math.atan2,
      __math_log: Math.log,
      __math_exp: Math.exp,
      __math_abs: Math.abs,
      __math_min: Math.min,
      __math_max: Math.max,
    },
  };

  const instance = await instantiateWasmSource(source, imports, "aec-web.wasm");
  const exports = instance.exports;
  memory = exports.memory;

  const charFn = exports["aec.web.AecWebMain.char"] || exports["aec_char"];
  const clearFn = exports["aec.web.AecWebMain.clear"] || exports["aec_clear"];
  const dispatchFn = exports["aec.web.AecWebMain.dispatch"] || exports["aec_dispatch"];
  if (typeof charFn !== "function" || typeof dispatchFn !== "function") {
    throw new Error(`Unexpected Wasm-GC AEC exports: ${Object.keys(exports).join(", ")}`);
  }

  try {
    if (typeof exports.main === "function") exports.main();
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
      throw new Error(`AEC Wasm-GC engine returned empty output for op "${request.op}"`);
    }
    return JSON.parse(lastLine);
  }

  return {
    listPresets: () => send({ op: "listPresets" }),
    evaluatePreset: (presetId) => send({ op: "evaluatePreset", presetId }),
    evaluateSource: (presetId, sourceText) => send({ op: "evaluateSource", presetId, source: sourceText }),
    setControl: (presetId, sourceText, blockId, field, value) =>
      send({ op: "setControl", presetId, source: sourceText, blockId, field, value: String(value) }),
    /** 1-based line and 1-based Unicode code-point column. */
    assist: (presetId, sourceText, line = 1, column = 1) =>
      send({ op: "assist", presetId, source: sourceText, line, column }),
    exportSheet: ({ presetId, source, sheetId, sheetNumber, format }) =>
      send({ op: "exportSheet", presetId, source, sheetId, sheetNumber, format }),
    exportIfc: ({ presetId, source } = {}) => send({ op: "exportIfc", presetId, source }),
    inspectIfc: ({ source, fileName = null, strictWarnings = false } = {}) =>
      send({ op: "inspectIfc", source, fileName, strictWarnings }),
    exportMillwork: ({ presetId, source } = {}) => send({ op: "exportMillwork", presetId, source }),
    exportBundle: ({ presetId, source } = {}) => send({ op: "exportBundle", presetId, source }),
    verify: ({ presetId, source, maxCost = null, maxMass = null, strictWarnings = false } = {}) =>
      send({ op: "verify", presetId, source, maxCost, maxMass, strictWarnings }),
  };
}
