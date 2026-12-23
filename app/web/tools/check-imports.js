#!/usr/bin/env node
"use strict";
const {hostExportBindings} = require("../../../tools/web/check-imports.js");

// Native editor features must resolve at build time. CadKit is linked only when the build is given OCCT, and
// VisionKit never is, as the host has no OpenCV: the guest's calls to them throw runtime.wasm.HostError.
// runtime/host services below are implemented by the JavaScript bridge.
const fs = require("fs");
const [guestPath, , hostScript] = process.argv.slice(2);
const services = new Set(["std", "env", "haxeon_runtime", "haxeon_host", "materia_web_files"]);
const unavailable = new Set(["visionkit_core"]);
if (!process.env.MATERIA_WEB_OCCT_DIR) unavailable.add("cadkit-core");
const hostExports = new Set(hostExportBindings(fs.readFileSync(hostScript, "utf8")).map(([name]) => name));
const missing = WebAssembly.Module.imports(new WebAssembly.Module(fs.readFileSync(guestPath)))
  .filter(entry => entry.kind === "function" && !services.has(entry.module) &&
    !unavailable.has(entry.module) && !hostExports.has(entry.name));
if (missing.length) throw new Error("Missing required browser native functions: " + missing.map(entry => `${entry.module}.${entry.name}`).join(", "));
console.log("Required browser native functions are exported");
