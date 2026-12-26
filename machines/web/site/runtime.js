/**
 * Zero-dependency Wasm-GC loader for the Materia 20-Machine Configurator (`machines/web`).
 *
 * Works identically in modern browsers (`fetch("./configurator.wasm")`) and Node.js
 * (`readFileSync(".../configurator.wasm")`).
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
      return new Error(`Wasm-GC configurator exception: ${new TextDecoder().decode(buf)}`);
    }
  } catch (_) {
    // Fall back to original error.
  }
  return err;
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

  let instance;
  if (typeof Response !== "undefined" && (source instanceof Response || source instanceof Promise)) {
    const response = await source;
    if (!response.ok) {
      throw new Error(`Failed to fetch configurator.wasm: HTTP ${response.status}`);
    }
    const contentType = response.headers.get("content-type") || "";
    if (typeof WebAssembly.instantiateStreaming === "function" && contentType.startsWith("application/wasm")) {
      instance = (await WebAssembly.instantiateStreaming(response, imports)).instance;
    } else {
      instance = (await WebAssembly.instantiate(await response.arrayBuffer(), imports)).instance;
    }
  } else {
    instance = (await WebAssembly.instantiate(source, imports)).instance;
  }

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
    setParam: (machineId, occId, paramName, rawText) =>
      send({ op: "setParam", machineId, occId, paramName, rawText: String(rawText) }),
    setAssemblyParam: (machineId, paramName, rawText) =>
      send({ op: "setAssemblyParam", machineId, paramName, rawText: String(rawText) }),
    setJointValue: (machineId, jointKey, value) =>
      send({ op: "setJointValue", machineId, jointKey, value: Number(value) }),
    resetMachine: (machineId) => send({ op: "resetMachine", machineId }),
  };
}
