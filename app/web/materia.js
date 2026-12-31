// Starts the browser editor: the Emscripten host (host/host.js and host.wasm, Haxeon's SDK web host) owns the linear memory and the
// NativeKit, UIKit and SceneKit C ABIs; the Haxeon guest (materia_guest.wasm, wasm32 or wasm-gc) is the editor.
// haxeon-host.js connects them. window.materia reports progress for tests: {state, frames, error, unavailable, restoredFiles}, and
// window.materia.inspect() prints the editor's state as a `materia-report` console line (app.desktop.MainWeb.report), and
// window.materia.toggleWorkbench(index) turns one of the workbenches it lists on or off.
"use strict";

const canvas = document.getElementById("canvas");
const statusLine = document.getElementById("status");
const report = window.materia = {state: "loading", frames: 0, error: null, unavailable: [], restoredFiles: 0, nativeAssets: {},
  memoryContract: null,
  // Linear memory usage in bytes. In host-managed mode (wasm-gc, contract v2), Emscripten grows linear memory
  // on demand and NativeKit's dlmalloc stats are absent; in partitioned mode (wasm32, contract v1), dlmalloc
  // arena stats are included alongside the total linear memory size.
  memory: () => {
    const linearBytes = hostMemory ? hostMemory.buffer.byteLength : 0;
    const statistic = Module._nk_wasm_host_allocator_statistic;
    if (typeof statistic === "function") {
      return {mode: "partitioned", linearBytes, arena: statistic(0) >>> 0, inUse: statistic(1) >>> 0,
        peak: statistic(2) >>> 0, largestFree: statistic(3) >>> 0, freeBlocks: statistic(4) >>> 0};
    }
    return hostMemory ? {mode: "host-managed", linearBytes} : null;
  },
  inspect: () => guest ? guest["app.desktop.MainWeb.report"]() : -1,
  toggleWorkbench: index => guest ? guest["app.desktop.MainWeb.toggleWorkbench"](index) : -1};
let hostMemory = null;
let guest = null;
let buildIdentity = "";
let pendingFiles = [];

function fail(message) {
  report.state = "failed";
  report.error = message;
  statusLine.textContent = message;
  statusLine.hidden = false;
  console.error(message);
}

function nativeError() {
  const pointer = Module["_nk_last_error"] ? Module["_nk_last_error"]() : 0;
  if (!pointer) return "";
  const bytes = new Uint8Array(hostMemory.buffer);
  let end = pointer;
  while (bytes[end] !== 0) end++;
  return new TextDecoder().decode(bytes.subarray(pointer, end));
}

// The guest's app loop (haxeon.platform.app.BrowserHost): Starting, Presented once a frame is on screen, Stopped.
const APP_PRESENTED = 1, APP_STOPPED = 2;

// What `error` says: the text of an exception the editor threw, else a JavaScript error's own.
function errorText(error) {
  return HaxeonWasmHost.uncaughtText(guest, error) ?? (error.stack || error.message);
}

function frame() {
  try {
    const status = guest["haxeon.platform.app.BrowserHost.tick"]();
    // The editor's own work for the frame: background loads, simulation and file sync.
    if (status !== APP_STOPPED && guest["app.desktop.MainWeb.tick"]() < 0) {
      fail("The editor stopped with an error; see the console. " + nativeError());
      return;
    }
    report.frames++;
    if (report.state === "loading" && status === APP_PRESENTED) {
      report.state = "running";
      statusLine.hidden = true;
    }
    if (status !== APP_STOPPED) requestAnimationFrame(frame);
    else report.state = "stopped";
  } catch (error) {
    fail("The editor failed: " + errorText(error));
  }
}

// The editor's files across page loads (MateriaWebFiles.hxi, app.BrowserFiles): `load` reads what earlier sessions
// stored in the origin private file system before the guest starts, the guest pulls it once, and every later change
// is queued and applied to OPFS in order. Storage failures are logged; the session keeps working in memory.
const files = (() => {
  const ROOT = "materia-files";
  const decoder = new TextDecoder(), encoder = new TextEncoder();
  let restored = [], queue = Promise.resolve();
  const memoryBytes = () => new Uint8Array(hostMemory.buffer);
  const cString = pointer => {
    const bytes = memoryBytes();
    let end = pointer;
    while (bytes[end] !== 0) end++;
    return decoder.decode(bytes.subarray(pointer, end));
  };
  const names = path => path.split("/").filter(name => name !== "");
  const root = async () => (await navigator.storage.getDirectory()).getDirectoryHandle(ROOT, {create: true});
  const directory = async (path, create) => {
    let handle = await root();
    for (const name of path) handle = await handle.getDirectoryHandle(name, {create});
    return handle;
  };
  const write = async (parent, name, data) => {
    const writable = await (await parent.getFileHandle(name, {create: true})).createWritable();
    await writable.write(data);
    await writable.close();
  };
  const copy = async (source, parent, name) => {
    if (source.kind === "file") return write(parent, name, await source.getFile());
    const target = await parent.getDirectoryHandle(name, {create: true});
    for await (const [child, handle] of source.entries()) await copy(handle, target, child);
  };
  const enqueue = (action, operation) => {
    queue = queue.then(operation).catch(error => console.warn(`materia: could not ${action}: ${error.message}`));
  };
  // Answers a guest out-buffer call: a null pointer asks for the size, then the guest passes a buffer that big.
  const answer = (value, pointer, sizePointer) => {
    const view = new DataView(hostMemory.buffer);
    if (pointer === 0) {
      view.setUint32(sizePointer, value.length, true);
      return;
    }
    const size = Math.min(view.getUint32(sizePointer, true), value.length);
    memoryBytes().set(value.subarray(0, size), pointer);
    view.setUint32(sizePointer, size, true);
  };
  const installAsset = (path, data) => {
    if (!path.startsWith("/sim/anim/assets/")) return;
    const slash = path.lastIndexOf("/"), directory = path.slice(0, slash);
    // The host may embed the asset, or an earlier download have put it there.
    try { Module.FS_unlink(path); } catch { /* Not there yet. */ }
    Module.FS_createPath("/", directory, true, true);
    Module.FS_createDataFile(directory, path.slice(slash + 1), data, true, true, false);
    report.nativeAssets[path] = data.length;
  };
  async function load() {
    if (!navigator.storage?.getDirectory) return;
    const walk = async (handle, prefix) => {
      const children = [];
      for await (const entry of handle.entries()) children.push(entry);
      children.sort(([left], [right]) => left < right ? -1 : left > right ? 1 : 0);
      for (const [name, child] of children) {
        const path = prefix + "/" + name;
        if (child.kind === "directory") {
          restored.push({path, directory: true});
          await walk(child, path);
        } else {
          const bytes = new Uint8Array(await (await child.getFile()).arrayBuffer());
          installAsset(path, bytes);
          restored.push({path, directory: false, bytes});
        }
      }
    };
    try {
      await walk(await root(), "");
    } catch (error) {
      console.warn("materia: could not read stored files: " + error.message);
      restored = [];
    }
    report.restoredFiles = restored.filter(entry => !entry.directory).length;
  }
  const imports = {
    _materia_build_identity: (pointer, sizePointer) => {
      answer(encoder.encode(buildIdentity), pointer, sizePointer); return 0;
    },
    _materia_launch_example: (pointer, sizePointer) => {
      const id = new URL(location.href).searchParams.get("example");
      if (!id || !/^[a-z0-9-]+$/.test(id)) return -1;
      answer(encoder.encode(id), pointer, sizePointer); return 0;
    },
    _materia_opened_count: () => pendingFiles.length,
    _materia_opened_path: (index, pointer, sizePointer) => {
      const file = pendingFiles[index];
      if (!file) return -1;
      answer(encoder.encode(file.path), pointer, sizePointer); return 0;
    },
    _materia_opened_content: (index, pointer, sizePointer) => {
      const file = pendingFiles[index];
      if (!file) return -1;
      answer(file.bytes, pointer, sizePointer); return 0;
    },
    _materia_pick_folder: () => opening(pickedFolder()),
    _materia_files_restore_count: () => restored.length,
    _materia_files_restore_path: (index, pointer, sizePointer) => {
      const entry = restored[index];
      if (!entry) return -1;
      answer(encoder.encode(entry.path), pointer, sizePointer);
      return entry.directory ? 0 : 1;
    },
    _materia_files_restore_content: (index, pointer, sizePointer) => {
      const entry = restored[index];
      if (!entry || entry.directory) return -1;
      answer(entry.bytes, pointer, sizePointer);
      return 0;
    },
    _materia_files_restore_done: () => { restored = []; },
    _materia_files_directory_created: pointer => {
      const path = names(cString(pointer));
      enqueue("create /" + path.join("/"), () => directory(path, true));
    },
    _materia_files_file_written: (pointer, content, length) => {
      const path = names(cString(pointer)), data = memoryBytes().slice(content, content + length);
      installAsset("/" + path.join("/"), data);
      enqueue("save /" + path.join("/"), async () => write(await directory(path.slice(0, -1), true), path.at(-1), data));
    },
    _materia_files_removed: pointer => {
      const path = names(cString(pointer));
      enqueue("remove /" + path.join("/"), async () =>
        (await directory(path.slice(0, -1), false)).removeEntry(path.at(-1)));
    },
    // OPFS has no portable move, so a rename copies the file or tree and removes the original.
    _materia_files_renamed: (from, to) => {
      const source = names(cString(from)), target = names(cString(to));
      enqueue(`move /${source.join("/")} to /${target.join("/")}`, async () => {
        const sourceParent = await directory(source.slice(0, -1), false), targetParent = await directory(target.slice(0, -1), true);
        let handle;
        try {
          handle = await sourceParent.getFileHandle(source.at(-1));
        } catch {
          handle = await sourceParent.getDirectoryHandle(source.at(-1));
        }
        await targetParent.removeEntry(target.at(-1), {recursive: true}).catch(() => {});
        await copy(handle, targetParent, target.at(-1));
        await sourceParent.removeEntry(source.at(-1), {recursive: true});
      });
    }
  };
  // Resolves once every queued change is in storage (tests and page unloads can wait on it).
  const settled = () => queue;
  return {load, imports, settled};
})();
report.filesSettled = () => files.settled();

// One reusable isolated preparation worker. Only this page owns persistence and runtime handles.
const preparation = (() => {
  let worker = null, nextId = 1, active = null, last = null;
  const answer = (bytes, pointer, sizePointer) => {
    const view = new DataView(hostMemory.buffer);
    if (!pointer) { view.setUint32(sizePointer, bytes.length, true); return; }
    const size = Math.min(view.getUint32(sizePointer, true), bytes.length);
    new Uint8Array(hostMemory.buffer, pointer, size).set(bytes.subarray(0, size));
    view.setUint32(sizePointer, size, true);
  };
  const encode = new TextEncoder();
  const stop = () => { if (worker) worker.terminate(); worker = null; active = null; };
  return {
    inspect: () => ({active: active ? {id: active.id, phase: active.phase, status: active.status} : null, last}),
    _materia_worker_start: (pointer, length) => {
      if (active) stop();
      if (!worker) {
        worker = new Worker("preparation-worker.js");
        worker.onmessage = ({data}) => {
          if (!active || data.version !== 1 || data.id !== active.id) return;
          if (data.type === "progress") {
            active.phase = data.phase;
            if (data.phase === "Preparing geometry and physics") active.preparationFrame = report.frames;
          }
          else if (data.type === "complete") { active.bytes = new Uint8Array(data.bytes); active.status = 1;
            last = {id: active.id,
              framesDuringPreparation: active.preparationFrame == null ? 0 : report.frames - active.preparationFrame};
          }
          else if (data.type === "error") { active.bytes = encode.encode(data.error); active.status = -1; }
        };
        worker.onerror = event => {
          if (active) { active.bytes = encode.encode(event.message || "Preparation worker failed"); active.status = -1; }
        };
      }
      // The editor retains its artifact for materialization. Transfers move these staging copies.
      const bytes = new Uint8Array(hostMemory.buffer).slice(pointer, pointer + length);
      active = {id: nextId++, phase: "Starting preparation worker", status: 0, bytes: null};
      worker.postMessage({version: 1, type: "prepare", id: active.id, artifact: bytes.buffer},
        [bytes.buffer]);
      return active.id;
    },
    _materia_worker_status: id => active?.id === id ? active.status : -1,
    _materia_worker_phase: (id, pointer, size) => {
      if (active?.id !== id) return -1;
      answer(encode.encode(active.phase), pointer, size); return 0;
    },
    _materia_worker_result: (id, pointer, size) => {
      if (active?.id !== id || !active.bytes) return -1;
      answer(active.bytes, pointer, size); return 0;
    },
    _materia_worker_cancel: id => {
      if (active?.id !== id) return;
      if (active.status !== 1) stop();
      else active = null;
    }
  };
})();

report.preparation = () => preparation.inspect();

function printGuest(text) {
  if (text.startsWith("project-open-profile ")) report.projectOpenProfile = JSON.parse(text.slice(21));
  console.log(text);
}

const examples = MateriaExamples.create(() => hostMemory);
report.examples = () => examples.inspect();

async function startGuest() {
  await Promise.all([files.load(), examples.load()]);
  const identityResponse = await fetch("materia_guest.wasm.build-id");
  if (!identityResponse.ok) throw new Error("the guest build identity is missing");
  const editorIdentity = (await identityResponse.text()).trim();
  const workerResponse = await fetch("materia_preparation.wasm.build-id");
  if (!workerResponse.ok) throw new Error("the preparation build identity is missing");
  const workerIdentity = (await workerResponse.text()).trim();
  if (!/^[a-f0-9]{64}$/.test(editorIdentity) || !/^[a-f0-9]{64}$/.test(workerIdentity))
    throw new Error("invalid browser module identity");
  const identityBytes = new TextEncoder().encode(editorIdentity + ":" + workerIdentity);
  buildIdentity = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", identityBytes)),
    value => value.toString(16).padStart(2, "0")).join("");
  if (!/^[a-f0-9]{64}$/.test(buildIdentity)) throw new Error("the guest build identity is invalid");
  const contract = HaxeonWasmHost.emscriptenContract(Module, hostMemory);
  report.memoryContract = contract;
  const started = await HaxeonWasmHost.instantiate(fetch("materia_guest.wasm"),
    {emscripten: Module, memory: hostMemory, contract, print: printGuest});
  guest = started.exports;
  report.unavailable = started.unavailable;
  const dark = matchMedia("(prefers-color-scheme: dark)").matches ? 1 : 0;
  if (guest["app.desktop.MainWeb.configure"](canvas.clientWidth, canvas.clientHeight, dark) !== 0)
    throw new Error("the editor rejected the canvas size");
  if (guest["app.desktop.MainWeb.main"]() !== 0)
    throw new Error("the editor did not start; see the console. " + nativeError());
  requestAnimationFrame(frame);
}

var Module = {
  canvas,
  instantiateWasm(imports, receiveInstance) {
    HaxeonWasmHost.instantiateEmscripten("host/host.wasm", imports)
      .then(({instance, memory}) => {
        hostMemory = memory;
        receiveInstance(instance);
      })
      .catch(error => fail("The NativeKit host failed to load: " + error.message));
    return {};
  },
  onRuntimeInitialized() {
    if (!hostMemory) {
      fail("The NativeKit host did not export its memory");
      return;
    }
    startGuest().catch(error => fail("The editor failed to start: " + errorText(error)));
  },
  print: printGuest,
  printErr: text => console.error(text),
  // haxeon-host.js binds the guest's materia_web_files imports to these.
  ...files.imports,
  ...examples.imports,
  ...Object.fromEntries(Object.entries(preparation).filter(([name]) => name.startsWith("_")))
};

// Files opened together: dropped on the canvas, from a folder, or given by an embedder. The editor stores all of them before
// it opens the one that uses the others, so a variant finds its base and overlays. A source is a File, or {path, data} with
// a Blob, ArrayBuffer or Uint8Array; `path` keeps the folders of a file from a folder.
const DOCUMENT = /\.(hxon|materia|mtrg)$/i, OPEN_LIMIT = 150000000;
const isDocument = path => DOCUMENT.test(path) && !path.split("/").some(name => name.startsWith("."));
report.openFiles = async sources => {
  if (!guest) throw new Error("The editor is not ready to open files");
  const chosen = Array.from(sources, source => source instanceof File
    ? {path: source.webkitRelativePath || source.name, data: source}
    : {path: source.path, data: new Blob([source.data])}).filter(({path}) => isDocument(path));
  if (chosen.length === 0) throw new Error("Choose .hxon, .materia or .mtrg files, or a folder that has some");
  if (chosen.reduce((size, {data}) => size + data.size, 0) > OPEN_LIMIT)
    throw new Error("Choose files of up to 150 MB together");
  const read = await Promise.all(chosen.map(async ({path, data}) => ({path, bytes: new Uint8Array(await data.arrayBuffer())})));
  // The guest copies the files during this call, so two opens never mix.
  pendingFiles = read;
  try {
    const status = guest["app.desktop.MainWeb.openFiles"]();
    if (status === 1) throw new Error("Finish what the editor is asking or loading, then open the files again");
    if (status !== 0) throw new Error("The editor could not open the files; see the console");
  } finally { pendingFiles = []; }
};

// Shows why files did not open, until some do.
async function opening(files) {
  try {
    const found = await files;
    if (!found) return;
    await report.openFiles(found);
    statusLine.hidden = true;
  } catch (error) {
    statusLine.textContent = error.message;
    statusLine.hidden = false;
  }
}

// Reads the entries before its first await, as the browser empties the transfer after the event.
async function droppedFiles(transfer) {
  const entries = Array.from(transfer.items, item => item.webkitGetAsEntry?.()).filter(Boolean);
  const loose = Array.from(transfer.files);
  if (!entries.some(entry => entry.isDirectory)) return loose;
  const found = [];
  const walk = async entry => {
    const path = entry.fullPath.slice(1);
    if (entry.isFile) {
      if (isDocument(path)) found.push({path, data: await new Promise((done, failed) => entry.file(done, failed))});
      return;
    }
    if (entry.name.startsWith(".")) return;
    const reader = entry.createReader();
    // A reader gives a large folder in parts, then an empty one.
    for (;;) {
      const part = await new Promise((done, failed) => reader.readEntries(done, failed));
      if (part.length === 0) return;
      for (const child of part) await walk(child);
    }
  };
  for (const entry of entries) await walk(entry);
  return found;
}

// The documents in a folder the user picks, or null when they cancel. Firefox and Safari pick one through a file input.
async function pickedFolder() {
  if (!window.showDirectoryPicker) return new Promise(done => {
    const input = document.createElement("input");
    input.type = "file";
    input.multiple = true;
    input.webkitdirectory = true;
    input.hidden = true;
    const finish = files => { input.remove(); done(files); };
    input.addEventListener("change", () => finish(Array.from(input.files)), {once: true});
    input.addEventListener("cancel", () => finish(null), {once: true});
    document.body.append(input);
    input.click();
  });
  let folder;
  try {
    folder = await window.showDirectoryPicker({mode: "read"});
  } catch (error) {
    if (error.name === "AbortError") return null;
    throw error;
  }
  const found = [];
  const walk = async (directory, prefix) => {
    for await (const [name, child] of directory.entries()) {
      const path = prefix + "/" + name;
      if (child.kind === "file") { if (isDocument(path)) found.push({path, data: await child.getFile()}); }
      else if (!name.startsWith(".")) await walk(child, path);
    }
  };
  await walk(folder, folder.name);
  return found;
}

canvas.addEventListener("dragover", event => { if (event.dataTransfer.types.includes("Files")) event.preventDefault(); });
canvas.addEventListener("drop", event => {
  event.preventDefault();
  if (event.dataTransfer.types.includes("Files")) opening(droppedFiles(event.dataTransfer));
});
