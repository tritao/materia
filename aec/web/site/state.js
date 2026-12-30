/** Shared mutable studio state; `app.js` owns boot and wiring, feature modules read and update it. */

export const state = {
  engine: null,
  viewport: null,
  presets: [],
  currentPresetId: null,
  snapshot: null,
  activeStage: "3d",
  activeSheetIndex: 0,
  svgZoom: 1.0,
  autoEval: true,
  lastAssist: null,
  symbols: [],
  symbolFilter: "",
  completionOpen: false,
  completionItems: [],
  completionIndex: 0,
  assistTimer: null,
  evalTimer: null,
  /** Label of the inspected IFC model occupying the 3D viewport, or null while it shows the building. */
  ifcSceneLabel: null,
  /** Optional CNC G-code post dialect selected in the Millwork tab ("" | "grbl" | "linuxcnc" | "fanuc"). */
  cncDialect: "",
  /** Include multi-tool 5 mm System-32 shelf-pin drills and 35 mm hinge-cup bores in exported G-code. */
  cncBores: false,
  /** Workholding strategy for exported CNC G-code ("tabs" | "onion-skin" | "none"). */
  cncHoldDown: "tabs",
};

/** Engine request identifying the evaluated document. */
export function currentDocument() {
  return { presetId: state.currentPresetId || "custom", source: state.snapshot.source };
}
