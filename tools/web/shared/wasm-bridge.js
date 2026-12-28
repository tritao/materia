/**
 * Shared zero-dependency Wasm-GC loader & JSON-over-stdout bridge used by
 * Materia's standalone browser configurators (`aec/web` and `machines/web`).
 *
 * Works identically in modern browsers (`fetch("./*.wasm")`) and Node.js
 * (`readFileSync(".../*.wasm")`).
 */

/** Decode a NUL-terminated UTF-8 byte slice from Wasm linear memory. */
export function readNullTerminated(memory, address) {
  const bytes = new Uint8Array(memory.buffer);
  let end = address;
  while (end < bytes.length && bytes[end] !== 0) end++;
  return bytes.subarray(address, end);
}

/** Extract a human-readable message from a Haxeon Wasm-GC exception when available. */
export function formatWasmError(exports, err, engineLabel = "engine") {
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
      return new Error(`Wasm-GC ${engineLabel} exception: ${new TextDecoder().decode(buf)}`);
    }
  } catch (_) {
    // Fall back to original error.
  }
  return err;
}

/** Instantiate a WebAssembly module from a fetch Response/Promise or raw BufferSource. */
export async function instantiateWasmSource(source, imports, label) {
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

/** Standard `haxeon_runtime` math/clock imports with optional per-engine overrides. */
export function createStandardMathImports(overrides = {}) {
  return {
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
    ...overrides,
  };
}

function findExport(exports, candidates) {
  const names = Array.isArray(candidates) ? candidates : [candidates];
  for (const name of names) {
    if (typeof exports[name] === "function") return exports[name];
  }
  return null;
}

/**
 * Instantiate a Haxeon Wasm-GC module speaking the scalar JSON-over-stdout protocol
 * (`char(codePoint)` -> `dispatch()` -> last non-empty stdout line is JSON).
 */
export async function loadWasmJsonEngine(source, options) {
  const {
    label,
    errorLabel = label,
    exports: exportNames,
    extraImports = {},
    mathOverrides = {},
  } = options;

  let memory = null;
  let printed = "";
  const decoder = new TextDecoder();

  const write = (address, isError) => {
    if (isError || !memory) return;
    printed += decoder.decode(readNullTerminated(memory, address));
  };

  const imports = {
    ...extraImports,
    haxeon_host: {
      print: (address) => write(address, 0),
      write_output: write,
      flush_output: () => {},
      ...(extraImports.haxeon_host || {}),
    },
    haxeon_runtime: {
      ...createStandardMathImports(mathOverrides),
      ...(extraImports.haxeon_runtime || {}),
    },
  };

  const instance = await instantiateWasmSource(source, imports, label);
  const exports = instance.exports;
  memory = exports.memory;

  const charFn = findExport(exports, exportNames.char);
  const clearFn = findExport(exports, exportNames.clear);
  const dispatchFn = findExport(exports, exportNames.dispatch);
  if (typeof charFn !== "function" || typeof dispatchFn !== "function") {
    throw new Error(`Unexpected Wasm-GC ${errorLabel} exports: ${Object.keys(exports).join(", ")}`);
  }

  try {
    if (typeof exports.main === "function") exports.main();
  } catch (err) {
    throw formatWasmError(exports, err, errorLabel);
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
      throw formatWasmError(exports, err, errorLabel);
    }
    const lines = printed.trim().split("\n");
    const lastLine = lines[lines.length - 1];
    if (!lastLine) {
      throw new Error(`Wasm-GC ${errorLabel} returned empty response for op "${request.op}"`);
    }
    return JSON.parse(lastLine);
  }

  return { exports, send };
}
