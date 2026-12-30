package materia.building.commands;

import haxeon.mcp.CommandError;
import materia.building.commands.AecVerificationGate.AecVerifyRequest;
import materia.building.commands.AecVerificationGate.AecVerifyResult;
import std.rpc.ServiceDispatch;

/** Parameters for `aec.check_house`. Provide either `path` or `source`. */
@:wire struct AecCheckHouseRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
}

@:wire struct AecBuildingSummary {
  public final id:String;
  public final label:String;
  public final storeys:Int;
  public final spaces:Int;
  public final total_floor_area_m2:Float;
  public final walls:Int;
  public final openings:Int;
  public final roofs:Int;
}

@:wire struct AecFramingHosts {
  public final total:Int;
  public final walls:Int;
  public final floors:Int;
  public final cassettes:Int;
  public final general_roofs:Int;
  public final purlins:Int;
}

@:wire struct AecFramingSummary {
  public final member_count:Int;
  public final shop_member_count:Int;
  public final roof_member_count:Int;
  public final total_steel_kg:Float;
  public final shop_steel_kg:Float;
  public final roof_steel_kg:Float;
  public final hosts:AecFramingHosts;
}

@:wire struct AecServiceClashItem {
  public final run:String;
  public final segment:Int;
  public final other:String;
  public final overlap_mm:Float;
}

@:wire struct AecClashesSummary {
  public final count:Int;
  public final items:Array<AecServiceClashItem>;
}

@:wire struct AecAuditFinding {
  public final severity:String;
  public final code:String;
  public final host:String;
  public final member:String;
  public final connection:String;
  public final detail:String;
}

@:wire struct AecSteelAuditSummary {
  public final errors:Int;
  public final warnings:Int;
  public final verified_pins:Int;
  public final summary:String;
  public final findings:Array<AecAuditFinding>;
}

@:wire struct AecCodeRuleItem {
  public final rule:String;
  public final subject:String;
  public final found:String;
  public final required:String;
  public final status:String;
  public final law:String;
  public final article:String;
}

@:wire struct AecCodesPtSummary {
  public final total:Int;
  public final passed:Int;
  public final failed:Int;
  public final review:Int;
  public final items:Array<AecCodeRuleItem>;
}

/** Structured result returned by `aec.check_house`. */
@:wire struct AecCheckHouseResult {
  public final building:AecBuildingSummary;
  public final framing:AecFramingSummary;
  public final clashes:AecClashesSummary;
  public final steel_audit:AecSteelAuditSummary;
  public final codes_pt:AecCodesPtSummary;
  public final problems:Array<String>;
  public final ok:Bool;
}

/** Parameters for `aec.budget`. Provide either `path` or `source`. */
@:wire struct AecBudgetRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Optional path to a `SupplyCatalog` `.hxon` file for catalog-backed pricing and supply-plan comparison. */
  @:minLength(1) public final catalog_path:Null<String> = null;
}

@:wire struct AecBudgetChapter {
  public final id:String;
  public final title:String;
  public final line_count:Int;
  public final materials_ex_vat:Float;
  public final materials_inc_vat:Float;
  public final labour_ex_vat:Float;
  public final labour_inc_vat:Float;
  public final total_ex_vat:Float;
  public final total_inc_vat:Float;
}

@:wire struct AecSupplyPlanSummary {
  public final parts:Int;
  public final items:Int;
  public final uncovered_count:Int;
  public final unused_count:Int;
  public final chosen_total_inc_vat:Float;
}

/** Structured result returned by `aec.budget`. */
@:wire struct AecBudgetResult {
  public final building_id:String;
  public final building_label:String;
  public final is_residential:Bool;
  public final floor_area_m2:Float;
  public final grand_total_ex_vat:Float;
  public final grand_total_inc_vat:Float;
  public final team_total_inc_vat:Float;
  public final hired_total_inc_vat:Float;
  public final total_materials_ex_vat:Float;
  public final total_materials_inc_vat:Float;
  public final total_labour_ex_vat:Float;
  public final total_labour_inc_vat:Float;
  public final accounted_count:Int;
  public final unresolved_count:Int;
  public final reconciled:Bool;
  public final catalog_applied:Bool;
  public final chapters:Array<AecBudgetChapter>;
  public final supply_plan:Null<AecSupplyPlanSummary>;
}

/** Parameters for `aec.export_sheets`. Provide `path` or `source`, plus `output_path` or `output_dir`. */
@:wire struct AecExportSheetsRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Destination file path (for multi-page PDF or single-sheet PDF/SVG/DXF). */
  @:minLength(1) public final output_path:Null<String> = null;
  /** Destination directory for per-sheet SVG/DXF exports or `drawings.pdf`. */
  @:minLength(1) public final output_dir:Null<String> = null;
  /** Export format: `"pdf"`, `"svg"`, or `"dxf"`. */
  @:pattern("^(pdf|svg|dxf|PDF|SVG|DXF)$") public final format:String;
  /** Optional sheet ID or sheet number (e.g. `"A101"`) to export a single sheet instead of the full set. */
  @:minLength(1) public final sheet_id:Null<String> = null;
}

/** Structured result returned by `aec.export_sheets`. */
@:wire struct AecExportSheetsResult {
  public final format:String;
  public final sheet_count:Int;
  public final sheet_ids:Array<String>;
  public final sheet_numbers:Array<String>;
  public final files:Array<String>;
}

/** Parameters for `aec.export_package`. Provide `path` or `source`, plus `output_dir`. */
@:wire struct AecExportPackageRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Destination directory for the full building delivery package. */
  @:minLength(1) public final output_dir:String;
  /** Optional path to a `SupplyCatalog` `.hxon` file for catalog-backed pricing. */
  @:minLength(1) public final catalog_path:Null<String> = null;
  /** Optional subset of handover formats to include (`"pdf"`, `"svg"`, `"dxf"`, `"ifc"`). Defaults to all four. */
  public final formats:Null<Array<String>> = null;
  /** Optional CNC G-code post dialect (`"grbl"`, `"linuxcnc"`, or `"fanuc"`). When set, also emits `millwork/cnc/*.nc` and `millwork/cnc/cnc-summary.csv`. */
  @:pattern("^(grbl|linuxcnc|fanuc|GRBL|LINUXCNC|FANUC)$") public final cnc_dialect:Null<String> = null;
  /** When true (with `cnc_dialect`), emit full multi-tool shop-floor boring (`T2` 5 mm shelf pins + `T3` 35 mm hinge cups). */
  public final cnc_bores:Null<Bool> = null;
  /** Optional CNC hold-down mode (`"tabs"`, `"onion-skin"`, or `"none"`). Defaults to `"tabs"`. */
  @:pattern("^(tabs|onion-skin|onionskin|vacuum|none|TABS|ONION-SKIN|ONIONSKIN|VACUUM|NONE)$") public final cnc_hold_down:Null<String>
    = null;
}

/** Parameters for `aec.export_ifc`. Provide either `path` or `source`, and optionally `output_path`. */
@:wire struct AecExportIfcRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Optional destination `.ifc` file path. When omitted, returns the IFC4 STEP text inline in `ifc`. */
  @:minLength(1) public final output_path:Null<String> = null;
}

/** Structured result returned by `aec.export_ifc`. */
@:wire struct AecExportIfcResult {
  public final building_id:String;
  public final building_label:String;
  public final output_path:Null<String>;
  public final byte_length:Int;
  public final storey_count:Int;
  public final wall_count:Int;
  public final opening_count:Int;
  /** Inline IFC4 STEP text when `output_path` is omitted; null when written to disk. */
  public final ifc:Null<String>;
}

/** Parameters for `aec.inspect_ifc`. Provide either `path` or `source`. */
@:wire struct AecInspectIfcRequest {
  /** Path to an IFC4 STEP (`.ifc`) file. */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline IFC4 STEP source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Fail `ok` when validation reports warnings in addition to errors. */
  public final strict_warnings:Bool = false;
}

@:wire struct AecIfcElementCount {
  public final entity_type:String;
  public final count:Int;
}

@:wire struct AecIfcDiagnostic {
  public final severity:String;
  public final kind:String;
  public final entity_id:Null<Int>;
  public final message:String;
}

/** Structured result returned by `aec.inspect_ifc`. */
@:wire struct AecInspectIfcResult {
  public final ok:Bool;
  public final schema:String;
  public final file_name:String;
  public final author:String;
  public final organization:String;
  public final originating_system:String;
  public final entity_count:Int;
  public final project_name:Null<String>;
  public final site_count:Int;
  public final building_count:Int;
  public final storey_count:Int;
  public final storey_names:Array<String>;
  public final element_count:Int;
  public final element_counts:Array<AecIfcElementCount>;
  public final property_set_count:Int;
  public final quantity_set_count:Int;
  public final error_count:Int;
  public final warning_count:Int;
  public final diagnostics:Array<AecIfcDiagnostic>;
}

/** Parameters for `aec.export_millwork`. Provide `path` or `source`, plus `output_dir`. */
@:wire struct AecExportMillworkRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Destination directory for `cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`, and nested `sheet-*.dxf` files. */
  @:minLength(1) public final output_dir:String;
  /** Optional CNC G-code post dialect (`"grbl"`, `"linuxcnc"`, or `"fanuc"`). When set, also emits `cnc/*.nc` and `cnc/cnc-summary.csv`. */
  @:pattern("^(grbl|linuxcnc|fanuc|GRBL|LINUXCNC|FANUC)$") public final cnc_dialect:Null<String> = null;
  /** When true (with `cnc_dialect`), emit full multi-tool shop-floor boring (`T2` 5 mm shelf pins + `T3` 35 mm hinge cups). */
  public final cnc_bores:Null<Bool> = null;
  /** Optional CNC hold-down mode (`"tabs"`, `"onion-skin"`, or `"none"`). Defaults to `"tabs"`. */
  @:pattern("^(tabs|onion-skin|onionskin|vacuum|none|TABS|ONION-SKIN|ONIONSKIN|VACUUM|NONE)$") public final cnc_hold_down:Null<String>
    = null;
}

/** Structured result returned by `aec.export_millwork`. */
@:wire struct AecExportMillworkResult {
  public final building_id:String;
  public final building_label:String;
  public final output_dir:String;
  public final has_millwork:Bool;
  public final unit_count:Int;
  public final panel_count:Int;
  public final sheet_count:Int;
  public final utilization_percent:Float;
  public final hardware_item_count:Int;
  public final edge_banding_m:Float;
  public final mep_errors:Int;
  public final mep_warnings:Int;
  public final files:Array<String>;
  public final summary:String;
}

/** Structured result returned by `aec.export_package`. */
@:wire struct AecExportPackageResult {
  public final revision:String;
  public final output_dir:String;
  public final sheet_count:Int;
  public final files:Array<String>;
  public final total_cost_ex_vat:Null<Float>;
  public final total_cost_inc_vat:Null<Float>;
  public final team_total_inc_vat:Null<Float>;
  public final hired_total_inc_vat:Null<Float>;
  public final ok:Bool;
  public final problems:Array<String>;
  public final summary:String;
}

/** Parameters for `aec.site_check`. Provide either `path` or `source`. */
@:wire struct AecSiteCheckRequest {
  /** Path to a multi-building `Site` `.hxon` file. */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline `Site` `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve relative building `source` paths when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
}

@:wire struct AecSiteBuilding {
  public final id:String;
  public final label:String;
  /** Site X coordinate in millimetres. */
  public final x:Float;
  /** Site Y coordinate in millimetres. */
  public final y:Float;
  /** Site elevation (Z) in millimetres. */
  public final z:Float;
  /** Counterclockwise rotation in degrees. */
  public final yaw:Float;
  public final footprint_m2:Float;
  public final floor_area_m2:Float;
}

@:wire struct AecSiteEarthworks {
  public final present:Bool;
  public final grading_cut_m3:Float;
  public final foundation_excavation_m3:Float;
  public final total_excavation_m3:Float;
  public final formation_fill_m3:Float;
  public final backfill_m3:Float;
  public final total_fill_m3:Float;
  public final buried_concrete_m3:Float;
  public final channel_cut_m3:Float;
  public final net_balance_m3:Float;
  public final excavation_area_m2:Float;
}

/** Structured result returned by `aec.site_check`. */
@:wire struct AecSiteCheckResult {
  public final site_id:String;
  public final site_label:String;
  public final buildings:Array<AecSiteBuilding>;
  public final problems:Array<String>;
  public final ok:Bool;
  public final plot_area_m2:Null<Float>;
  public final buildable_area_m2:Null<Float>;
  public final total_footprint_m2:Float;
  public final total_floor_area_m2:Float;
  public final coverage_ratio:Null<Float>;
  public final coverage_percent:Null<Float>;
  public final floor_area_ratio:Null<Float>;
  public final budget_inc_vat:Float;
  public final budget_hired_inc_vat:Float;
  public final earthworks:AecSiteEarthworks;
}

/** Parameters for `aec.render`. Provide `path` or `source` for a building `.hxon` or multi-building `Site` `.hxon`. */
@:wire struct AecRenderRequest {
  @:minLength(1) public final output_path:String;
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  @:minLength(1) public final source_path:Null<String> = null;
  @:min(160) @:max(4096) public final width:Null<Int> = null;
  @:min(120) @:max(4096) public final height:Null<Int> = null;
  public final views:Null<Array<String>> = null;
  public final azimuth_deg:Null<Float> = null;
  public final elevation_deg:Null<Float> = null;
  @:pattern("^-?[xyz]$") public final section_axis:Null<String> = null;
  public final section_offset_mm:Null<Float> = null;
  public final show_edges:Null<Bool> = null;
  public final show_axes:Null<Bool> = null;
  public final show_labels:Null<Bool> = null;
  public final perspective:Null<Bool> = null;
  public final show_grid:Null<Bool> = null;
  @:pattern("^(light|dark)$") public final background:Null<String> = null;
  @:pattern("^(auto|gpu|cpu)$") public final backend:Null<String> = null;
  public final include_framing:Null<Bool> = null;
  public final include_services:Null<Bool> = null;
}

/** Structured result returned by `aec.render`. */
@:wire struct AecRenderResult {
  public final kind:String;
  public final target_id:String;
  public final target_label:String;
  public final output_path:String;
  public final width:Int;
  public final height:Int;
  public final byte_size:Int;
  public final views:Array<String>;
  public final triangle_count:Int;
  public final body_count:Int;
}

/** Headless AEC analysis, budgeting, sheet export, and multi-building site verification commands. */
interface AecCommandService {
  /**
   * Run full headless house verification on a building `.hxon` file or source: structural framing,
   * MEP clash review, steel connection audit, and Portuguese building code (`codes-pt`) compliance.
   */
  @:readOnly
  @:name("aec.check_house")
  public function checkHouse(request:AecCheckHouseRequest):Result<AecCheckHouseResult, CommandError>;

  /**
   * Compute a reconciled materials + waste + labour building budget (and residential team-vs-hired
   * rate-sheet totals when applicable), with optional `SupplyCatalog` pricing and supply-plan comparison.
   */
  @:readOnly
  @:name("aec.budget")
  public function budget(request:AecBudgetRequest):Result<AecBudgetResult, CommandError>;

  /**
   * Compose and export architectural delivery sheets to `.pdf`, `.svg`, or `.dxf` (auto-generating
   * a delivery drawing set when the building has no authored sheets).
   */
  @:name("aec.export_sheets")
  public function exportSheets(request:AecExportSheetsRequest):Result<AecExportSheetsResult, CommandError>;

  /**
   * Export a building `.hxon` file or source to pure-data IFC4 STEP (`.ifc`, zero OCCT, Wasm-safe).
   * Writes atomically to `output_path` when supplied, or returns the IFC4 STEP text inline in `ifc`.
   */
  @:name("aec.export_ifc")
  public function exportIfc(request:AecExportIfcRequest):Result<AecExportIfcResult, CommandError>;

  /**
   * Parse and validate an IFC4 STEP (`.ifc`) file or inline source using the pure-data `materia.bim.IfcReader`
   * (zero OCCT, Wasm-safe). Returns header metadata, spatial hierarchy counts, element counts by IFC type,
   * property/quantity set counts, and structured validation diagnostics.
   */
  @:readOnly
  @:name("aec.inspect_ifc")
  public function inspectIfc(request:AecInspectIfcRequest):Result<AecInspectIfcResult, CommandError>;

  /**
   * Analyze and export cabinetry/millwork CNC artifacts (`cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`,
   * and nested AutoCAD R12 `sheet-*.dxf` cutting diagrams) to `output_dir`.
   */
  @:name("aec.export_millwork")
  public function exportMillwork(request:AecExportMillworkRequest):Result<AecExportMillworkResult, CommandError>;

  /**
   * Build and save a complete building delivery package (PDF/A-2b, SVG, and DXF R12 sheets, pure-data
   * IFC4 STEP `model.ifc`, BOQ and budgets, steel cut lists, House Assembly Manual, schedules, and
   * Portuguese code compliance summary).
   */
  @:name("aec.export_package")
  public function exportPackage(request:AecExportPackageRequest):Result<AecExportPackageResult, CommandError>;

  /**
   * Load and verify a multi-building `Site` `.hxon` document: placed buildings, setbacks, conflicts,
   * access corridors, earthworks balance, coverage ratio, and reconciled site-wide budget.
   */
  @:readOnly
  @:name("aec.site_check")
  public function siteCheck(request:AecSiteCheckRequest):Result<AecSiteCheckResult, CommandError>;

  /**
   * Run the unified engineering verification gate on a building or multi-building `Site` `.hxon`.
   * A building gets 5 checks (architecture, Portuguese codes, steel framing, millwork against services,
   * budget) and a site 3 (urbanism, every placed building, budget). A failed check is a result with
   * `passed` false, not an error.
   */
  @:readOnly
  @:name("aec.verify")
  public function verify(request:AecVerifyRequest):Result<AecVerifyResult, CommandError>;

  /**
   * Render a building `.hxon` or multi-building `Site` `.hxon` to a shaded multi-angle or custom-orbit PNG
   * (using headless GPU `SceneRenderer` when registered, with pure-Haxe CPU fallback).
   */
  @:name("aec.render")
  public function render(request:AecRenderRequest):Result<AecRenderResult, CommandError>;
}

/** Returns the service dispatch table for `AecCommandService`. */
function aecCommands(handler:AecCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<AecCommandService>(handler);
