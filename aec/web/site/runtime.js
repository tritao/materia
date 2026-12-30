/**
 * Zero-dependency Wasm-GC loader for the Materia Pure-Data AEC Viewer & Configurator (`aec/web`).
 *
 * Works identically in modern browsers (`fetch("./aec-web.wasm")`) and Node.js (`readFileSync(...)`).
 */

import { loadWasmJsonEngine } from "../../../tools/web/shared/wasm-bridge.js";

export async function loadAecEngine(source) {
  const { send } = await loadWasmJsonEngine(source, {
    label: "aec-web.wasm",
    errorLabel: "AEC engine",
    exports: {
      char: ["aec.web.AecWebMain.char", "aec_char"],
      clear: ["aec.web.AecWebMain.clear", "aec_clear"],
      dispatch: ["aec.web.AecWebMain.dispatch", "aec_dispatch"],
    },
    extraImports: {
      std: {
        sys_time: () => Date.now() / 1000.0,
      },
    },
  });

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
    exportMillwork: ({ presetId, source, cncDialect = null, cncBores = false, cncHoldDown = "tabs" } = {}) =>
      send(
        cncDialect
          ? { op: "exportMillwork", presetId, source, cncDialect, cncBores: Boolean(cncBores), cncHoldDown }
          : { op: "exportMillwork", presetId, source }
      ),
    exportBundle: ({ presetId, source, cncDialect = null, cncBores = false, cncHoldDown = "tabs" } = {}) =>
      send(
        cncDialect
          ? { op: "exportBundle", presetId, source, cncDialect, cncBores: Boolean(cncBores), cncHoldDown }
          : { op: "exportBundle", presetId, source }
      ),
    verify: ({ presetId, source, maxCost = null, maxMass = null, strictWarnings = false } = {}) =>
      send({ op: "verify", presetId, source, maxCost, maxMass, strictWarnings }),
  };
}
