/**
 * Zero-dependency shareable URL-hash encoder / decoder / state applicator
 * for the Materia 20-Machine Web Configurator (`machines/web`).
 *
 * Compact, human-readable, deterministic URL-hash format:
 *   #m=<machineId>
 *   #m=picking-station&u=in&a=pedestal_height:900mm&p=mount_plate.thickness:38.1mm&j=j_tote_shuttle:150
 *
 * Only non-default overrides are encoded so default links remain concise (`#m=cnc-router`).
 * Pure ES module: works identically in modern browsers and Node.js V8.
 */

function safeDecode(text) {
  try {
    return decodeURIComponent(String(text).replace(/\+/g, " "));
  } catch (_) {
    return String(text);
  }
}

/**
 * Percent-encode a fragment token while keeping RFC 3986 safe printable characters
 * (`A-Z a-z 0-9 - _ . : /`) readable in the browser address bar.
 */
function encodeToken(value) {
  return encodeURIComponent(String(value))
    .replace(/%3A/gi, ":")
    .replace(/%2F/gi, "/");
}

function encodeKeyPart(value) {
  return encodeURIComponent(String(value));
}

function cleanNumberString(n) {
  if (typeof n !== "number" || !Number.isFinite(n)) return "0";
  const rounded = Math.round(n * 1e6) / 1e6;
  const fixed = Object.is(rounded, -0) ? 0 : rounded;
  return String(fixed);
}

function valuesEqual(a, b) {
  if (a === b) return true;
  if (typeof a === "number" && typeof b === "number") {
    return Math.abs(a - b) <= 1e-6;
  }
  return false;
}

function formatCanonicalParam(param) {
  const val = param.value;
  if (val === null || val === undefined) return "";
  if (typeof val === "boolean") return val ? "true" : "false";
  if (typeof val === "number") {
    return `${cleanNumberString(val)}${param.unit || ""}`;
  }
  return String(val);
}

/**
 * Normalize unit system alias (`"in"` / `"imperial"` -> `"imperial"`, `"mm"` / `"metric"` -> `"metric"`).
 */
function normalizeUnitSystem(unit) {
  if (!unit) return null;
  const s = String(unit).trim().toLowerCase();
  if (s === "in" || s === "imperial") return "imperial";
  if (s === "mm" || s === "metric") return "metric";
  return null;
}

/**
 * Encode a configured machine state into a compact, deterministic URL-hash string.
 *
 * @param {object} configState
 * @param {string} [configState.machineId]
 * @param {"metric"|"imperial"|"mm"|"in"} [configState.unitSystem="metric"]
 * @param {Record<string, string|number|boolean>} [configState.assemblyParams]
 * @param {Record<string, Record<string, string|number|boolean>|string|number|boolean>} [configState.occParams]
 * @param {Record<string, number>} [configState.joints]
 * @returns {string} URL hash beginning with `"#"` (or `""` if completely empty)
 */
export function encodeShareHash(configState) {
  if (!configState || typeof configState !== "object") return "";
  const segments = [];

  const machineId = typeof configState.machineId === "string" ? configState.machineId.trim() : "";
  if (machineId) {
    segments.push(`m=${encodeKeyPart(machineId)}`);
  }

  const variantId = typeof configState.variantId === "string" ? configState.variantId.trim() : "";
  if (variantId) {
    segments.push(`variant=${encodeKeyPart(variantId)}`);
  }

  if (configState.jobOverlay === false) {
    segments.push("jobOverlay=0");
  }

  const unitSystem = normalizeUnitSystem(configState.unitSystem);
  if (unitSystem === "imperial") {
    segments.push("u=in");
  }

  // Non-default top-level assembly parameters (sorted deterministically)
  const assemblyParams = configState.assemblyParams;
  if (assemblyParams && typeof assemblyParams === "object") {
    for (const name of Object.keys(assemblyParams).sort()) {
      const val = assemblyParams[name];
      if (val === null || val === undefined || val === "") continue;
      const valText = typeof val === "number" ? cleanNumberString(val) : String(val);
      segments.push(`a=${encodeKeyPart(name)}:${encodeToken(valText)}`);
    }
  }

  // Non-default occurrence / variant parameters (sorted deterministically)
  // Accepts either nested `{ [occId]: { [paramName]: val } }` or flat `{ "occId.paramName": val }`.
  const occParams = configState.occParams;
  if (occParams && typeof occParams === "object") {
    const pairs = [];
    for (const key of Object.keys(occParams)) {
      const entry = occParams[key];
      if (entry === null || entry === undefined) continue;
      if (typeof entry === "object" && !Array.isArray(entry)) {
        for (const paramName of Object.keys(entry)) {
          const val = entry[paramName];
          if (val === null || val === undefined || val === "") continue;
          const valText = typeof val === "number" ? cleanNumberString(val) : String(val);
          pairs.push({ occId: key, paramName, valText });
        }
      } else {
        const dotIdx = key.lastIndexOf(".");
        if (dotIdx > 0 && dotIdx < key.length - 1) {
          const valText = typeof entry === "number" ? cleanNumberString(entry) : String(entry);
          if (valText !== "") {
            pairs.push({ occId: key.slice(0, dotIdx), paramName: key.slice(dotIdx + 1), valText });
          }
        }
      }
    }
    pairs.sort((x, y) => {
      const cmp = x.occId.localeCompare(y.occId);
      return cmp !== 0 ? cmp : x.paramName.localeCompare(y.paramName);
    });
    for (const { occId, paramName, valText } of pairs) {
      segments.push(`p=${encodeKeyPart(occId)}.${encodeKeyPart(paramName)}:${encodeToken(valText)}`);
    }
  }

  // Non-home kinematic joints (sorted deterministically)
  const joints = configState.joints;
  if (joints && typeof joints === "object") {
    for (const key of Object.keys(joints).sort()) {
      const val = Number(joints[key]);
      if (!Number.isFinite(val)) continue;
      segments.push(`j=${encodeKeyPart(key)}:${encodeToken(cleanNumberString(val))}`);
    }
  }

  return segments.length > 0 ? `#${segments.join("&")}` : "";
}

/**
 * Decode a URL hash string into normalized configurator state.
 * Unknown keys, malformed tokens, and non-finite joint numbers are ignored gracefully.
 *
 * @param {string} hashString
 * @returns {{
 *   machineId: string | null,
 *   unitSystem: "metric" | "imperial" | null,
 *   assemblyParams: Record<string, string>,
 *   occParams: Record<string, Record<string, string>>,
 *   joints: Record<string, number>
 * }}
 */
export function decodeShareHash(hashString) {
  const result = {
    machineId: null,
    variantId: null,
    jobOverlay: null,
    unitSystem: null,
    assemblyParams: {},
    occParams: {},
    joints: {},
  };

  if (typeof hashString !== "string") return result;
  let raw = hashString.trim();
  if (!raw) return result;
  if (raw.startsWith("#")) raw = raw.slice(1);
  if (raw.startsWith("?")) raw = raw.slice(1);
  if (!raw) return result;

  const parts = raw.split("&");
  for (const part of parts) {
    if (!part) continue;
    const eqIdx = part.indexOf("=");
    if (eqIdx <= 0) continue;
    const key = safeDecode(part.slice(0, eqIdx)).trim();
    const rawVal = part.slice(eqIdx + 1);
    if (!rawVal) continue;

    if (key === "m") {
      const m = safeDecode(rawVal).trim();
      if (m) result.machineId = m;
    } else if (key === "variant" || key === "v") {
      const v = safeDecode(rawVal).trim();
      if (v) result.variantId = v;
    } else if (key === "jobOverlay" || key === "jo") {
      const jo = safeDecode(rawVal).trim().toLowerCase();
      if (jo === "0" || jo === "false" || jo === "off") result.jobOverlay = false;
      else if (jo === "1" || jo === "true" || jo === "on") result.jobOverlay = true;
    } else if (key === "u") {
      const u = normalizeUnitSystem(safeDecode(rawVal));
      if (u) result.unitSystem = u;
    } else if (key === "a") {
      const decoded = safeDecode(rawVal);
      const colonIdx = decoded.indexOf(":");
      if (colonIdx <= 0) continue;
      const paramName = decoded.slice(0, colonIdx).trim();
      const paramVal = decoded.slice(colonIdx + 1).trim();
      if (paramName && paramVal !== "") {
        result.assemblyParams[paramName] = paramVal;
      }
    } else if (key === "p") {
      const decoded = safeDecode(rawVal);
      const colonIdx = decoded.indexOf(":");
      if (colonIdx <= 0) continue;
      const targetPath = decoded.slice(0, colonIdx).trim();
      const paramVal = decoded.slice(colonIdx + 1).trim();
      const dotIdx = targetPath.lastIndexOf(".");
      if (dotIdx <= 0 || dotIdx >= targetPath.length - 1 || paramVal === "") continue;
      const occId = targetPath.slice(0, dotIdx).trim();
      const paramName = targetPath.slice(dotIdx + 1).trim();
      if (!occId || !paramName) continue;
      if (!result.occParams[occId]) result.occParams[occId] = {};
      result.occParams[occId][paramName] = paramVal;
    } else if (key === "j") {
      const decoded = safeDecode(rawVal);
      const colonIdx = decoded.indexOf(":");
      if (colonIdx <= 0) continue;
      const jointKey = decoded.slice(0, colonIdx).trim();
      const numVal = Number(decoded.slice(colonIdx + 1).trim());
      if (jointKey && Number.isFinite(numVal)) {
        result.joints[jointKey] = numVal;
      }
    }
    // Unknown keys are silently ignored for forward compatibility.
  }

  return result;
}

/**
 * Diff an active evaluated snapshot against its default baseline snapshot so
 * only non-default parameter overrides, non-home joints, and non-default units
 * are captured in the shareable URL hash.
 */
export function extractShareState(snapshot, defaultSnapshot, unitSystem = "metric", options = {}) {
  const state = {
    machineId: snapshot?.machine?.id || "",
    variantId: null,
    jobOverlay: null,
    unitSystem: normalizeUnitSystem(unitSystem) || "metric",
    assemblyParams: {},
    occParams: {},
    joints: {},
  };
  if (!snapshot) return state;

  // 0. Non-default project variant & job overlay visibility
  const activeVariant = snapshot.projectVariants?.activeVariant || null;
  const defaultVariant =
    defaultSnapshot?.projectVariants?.activeVariant ||
    snapshot.projectVariants?.defaultVariant ||
    "assembly";
  if (activeVariant && activeVariant !== defaultVariant) {
    state.variantId = activeVariant;
  }
  if (options && options.jobOverlayVisible === false && snapshot.jobOverlay) {
    state.jobOverlay = false;
  }

  // 1. Assembly parameters
  const defAssemblyMap = new Map();
  if (defaultSnapshot?.params?.assembly) {
    for (const p of defaultSnapshot.params.assembly) defAssemblyMap.set(p.name, p);
  }
  for (const p of snapshot.params?.assembly || []) {
    if (p.formula) continue;
    const def = defAssemblyMap.get(p.name);
    if (!def || !valuesEqual(p.value, def.value)) {
      const text = formatCanonicalParam(p);
      if (text !== "") state.assemblyParams[p.name] = text;
    }
  }

  // 2. Variant parameters
  const defVariantMap = new Map();
  if (defaultSnapshot?.params?.variants) {
    for (const v of defaultSnapshot.params.variants) {
      const pMap = new Map();
      for (const p of v.params || []) pMap.set(p.name, p);
      defVariantMap.set(v.id, pMap);
    }
  }
  for (const v of snapshot.params?.variants || []) {
    const defParams = defVariantMap.get(v.id);
    for (const p of v.params || []) {
      if (p.formula) continue;
      const def = defParams ? defParams.get(p.name) : null;
      if (!def || !valuesEqual(p.value, def.value)) {
        const text = formatCanonicalParam(p);
        if (text !== "") {
          if (!state.occParams[v.id]) state.occParams[v.id] = {};
          state.occParams[v.id][p.name] = text;
        }
      }
    }
  }

  // 3. Occurrence parameters (skip formula-driven and variant-inherited params)
  const defOccMap = new Map();
  if (defaultSnapshot?.params?.occurrences) {
    for (const o of defaultSnapshot.params.occurrences) {
      const pMap = new Map();
      for (const p of o.params || []) pMap.set(p.name, p);
      defOccMap.set(o.id, pMap);
    }
  }
  for (const occ of snapshot.params?.occurrences || []) {
    const defParams = defOccMap.get(occ.id);
    for (const p of occ.params || []) {
      if (p.formula || p.source === "inherited") continue;
      const def = defParams ? defParams.get(p.name) : null;
      if (!def || !valuesEqual(p.value, def.value)) {
        const text = formatCanonicalParam(p);
        if (text !== "") {
          if (!state.occParams[occ.id]) state.occParams[occ.id] = {};
          state.occParams[occ.id][p.name] = text;
        }
      }
    }
  }

  // 4. Kinematic joints (only when moved away from home)
  for (const j of snapshot.joints || []) {
    if (typeof j.value === "number" && typeof j.home === "number" && Math.abs(j.value - j.home) > 1e-6) {
      state.joints[j.key] = Math.round(j.value * 1e6) / 1e6;
    }
  }

  return state;
}

/**
 * Apply a decoded share-hash state onto a `MachineConfigurator` runtime instance.
 * Unknown/invalid machines, parameters, or joints are skipped gracefully with warnings.
 */
export function applyShareState(runtime, decoded, fallbackMachineId = null) {
  const warnings = [];
  const applied = {
    assemblyParams: 0,
    occParams: 0,
    joints: 0,
  };

  const unitSystem = decoded?.unitSystem === "imperial" ? "imperial" : "metric";
  const jobOverlayVisible = decoded?.jobOverlay === false ? false : true;
  let targetId = decoded?.machineId || null;
  let snap = null;
  let defaultSnapshot = null;

  if (targetId) {
    const res = runtime.resetMachine(targetId);
    if (res && res.ok) {
      snap = res;
      defaultSnapshot = res;
    } else {
      warnings.push(`Unknown machine "${targetId}" in URL hash; using default`);
      targetId = null;
    }
  }

  if (!snap && fallbackMachineId) {
    const res = runtime.openMachine(fallbackMachineId);
    if (res && res.ok) {
      snap = res;
      defaultSnapshot = res;
      targetId = fallbackMachineId;
    }
  }

  if (!snap || !targetId) {
    return {
      ok: false,
      machineId: null,
      unitSystem,
      jobOverlayVisible,
      snapshot: null,
      defaultSnapshot: null,
      applied,
      warnings,
    };
  }

  // Only replay overrides when the requested machine matched the hash's machineId (or when variant was specified directly)
  const machineMatched = Boolean(decoded?.machineId && decoded.machineId === targetId);
  if (decoded?.variantId && typeof runtime.setVariant === "function" && (machineMatched || !decoded.machineId)) {
    const varRes = runtime.setVariant(targetId, decoded.variantId);
    if (varRes && varRes.ok) {
      snap = varRes;
    } else {
      warnings.push(`Ignored variant "${decoded.variantId}": ${varRes?.error || "invalid"}`);
    }
  }
  if (machineMatched) {
    const assemblyParams = decoded.assemblyParams || {};
    for (const name of Object.keys(assemblyParams).sort()) {
      const res = runtime.setAssemblyParam(targetId, name, assemblyParams[name]);
      if (res && res.ok) {
        snap = res;
        applied.assemblyParams++;
      } else {
        warnings.push(`Ignored assembly param "${name}": ${res?.error || "invalid"}`);
      }
    }

    const occParams = decoded.occParams || {};
    for (const occId of Object.keys(occParams).sort()) {
      const paramMap = occParams[occId] || {};
      for (const paramName of Object.keys(paramMap).sort()) {
        const res = runtime.setParam(targetId, occId, paramName, paramMap[paramName]);
        if (res && res.ok) {
          snap = res;
          applied.occParams++;
        } else {
          warnings.push(`Ignored param "${occId}.${paramName}": ${res?.error || "invalid"}`);
        }
      }
    }

    const joints = decoded.joints || {};
    for (const jointKey of Object.keys(joints).sort()) {
      const res = runtime.setJointValue(targetId, jointKey, joints[jointKey]);
      if (res && res.ok) {
        snap = res;
        applied.joints++;
      } else {
        warnings.push(`Ignored joint "${jointKey}": ${res?.error || "invalid"}`);
      }
    }
  }

  return {
    ok: true,
    machineId: targetId,
    unitSystem,
    jobOverlayVisible,
    snapshot: snap,
    defaultSnapshot,
    applied,
    warnings,
  };
}
