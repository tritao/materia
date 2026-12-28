package camkit.commands;

import haxeon.mcp.CommandError;
import std.rpc.ServiceDispatch;

@:wire struct CamListToolsRequest {
  @:pattern("^(flat|ball|drill|chamfer|face_mill)$") public final kind:Null<String> = null;
  /** A material ID or alias, to recommend cutting values for each tool. */
  @:minLength(1) public final material:Null<String> = null;
}

/** Starting values in one material, in millimetres and millimetres per minute. */
@:wire struct CamToolCut {
  public final rpm:Float;
  public final feedMmPerMin:Float;
  public final plungeFeedMmPerMin:Float;
  public final stepdownMm:Float;
}

@:wire struct CamToolInfo {
  public final id:String;
  public final name:String;
  public final kind:String;
  public final diameterMm:Float;
  public final flutes:Int;
  public final fluteLengthMm:Null<Float> = null;
  public final recommended:Null<CamToolCut> = null;
}

@:wire struct CamToolList {
  public final tools:Array<CamToolInfo>;
  public final materialId:Null<String> = null;
}

/** A `.job.hxon` by `path` or inline `source`; its `part` is relative to `path`. */
@:wire struct CamCompileRequest {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  /** `.part.hxon` text to cut instead of reading the job's `part`. */
  @:minLength(1) public final partSource:Null<String> = null;
  @:pattern("^(linuxcnc|grbl)$") public final dialect:String = "linuxcnc";
  public final includeGcode:Bool = false;
}

@:wire struct CamOperationResult {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final toolId:String;
  public final rpm:Float;
  public final feedMmPerMin:Float;
  public final depthMm:Float;
  public final stepdownMm:Float;
  public final cycleTimeSeconds:Float;
  public final peakForceN:Float;
  public final peakPowerW:Float;
  public final holeCount:Int;
}

@:wire struct CamCompileResult {
  public final ok:Bool;
  public final label:String;
  public final materialId:String;
  public final totalCycleTimeSeconds:Float;
  public final peakForceN:Float;
  public final peakPowerW:Float;
  public final operations:Array<CamOperationResult>;
  public final warnings:Array<String>;
  public final moveCount:Int;
  public final gcodeLineCount:Int;
  public final gcode:Null<String> = null;
}

@:wire struct CamExportRequest {
  @:minLength(1) public final outputPath:String;
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  @:minLength(1) public final partSource:Null<String> = null;
  @:pattern("^(linuxcnc|grbl)$") public final dialect:String = "linuxcnc";
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct CamExportResult {
  public final ok:Bool;
  public final outputPath:String;
  public final lineCount:Int;
  public final totalCycleTimeSeconds:Float;
  public final peakForceN:Float;
  public final warnings:Array<String>;
}

/** A sheet-metal or flat plate `.part.hxon` by `path` or inline `source`. */
@:wire struct CamNestPart {
  @:minLength(1) public final path:Null<String> = null;
  @:minLength(1) public final source:Null<String> = null;
  /** A body of a multi-body plate. */
  @:minLength(1) public final body:Null<String> = null;
  @:min(1) @:max(1000) public final quantity:Int;
}

@:wire struct CamNestRequest {
  public final parts:Array<CamNestPart>;
  @:min(1) @:max(10000) public final sheetWidthMm:Float;
  @:min(1) @:max(10000) public final sheetHeightMm:Float;
  /** Width of the cut, which also separates neighbouring blanks. */
  @:min(0.001) @:max(100) public final kerfMm:Float = 2;
  @:min(0) @:max(1000) public final marginMm:Float = 5;
  @:minLength(1) public final outputDxfPath:Null<String> = null;
  /** Replace a DXF that is already there. */
  public final overwrite:Bool = false;
}

/** Where one blank went: the lower-left corner of its box on the sheet, after turning it. */
@:wire struct CamPlacement {
  public final partIndex:Int;
  public final sheetIndex:Int;
  public final xMm:Float;
  public final yMm:Float;
  public final rotationDeg:Float;
}

/** The stock a sheet is cut from. Parts of different materials or thicknesses never share one. */
@:wire struct CamNestedSheet {
  public final sheetIndex:Int;
  public final materialId:String;
  public final thicknessMm:Float;
}

@:wire struct CamNestSummary {
  public final ok:Bool;
  public final sheetsUsed:Int;
  /** Part material over the area of the sheets used. */
  public final utilizationPercent:Float;
  public final sheets:Array<CamNestedSheet>;
  public final placements:Array<CamPlacement>;
  /** Blanks larger than the sheet inside its margins. */
  public final unplacedCount:Int;
  public final warnings:Array<String>;
  public final outputDxfPath:Null<String> = null;
}

/** Headless CAM: the tool catalog, machining jobs compiled to G-code, and blanks nested on sheet stock. */
interface CamCommandService {
  /** Lists the built-in cutting tools, with recommended speeds and feeds when a `material` is given. */
  @:readOnly @:name("cam.list_tools")
  function listTools(request:CamListToolsRequest):Result<CamToolList, CommandError>;

  /**
   * Compiles a `.job.hxon` against its `.part.hxon`, checking fixtures and stock bounds, and reports each operation's
   * times and loads without writing anything.
   */
  @:readOnly @:name("cam.compile_job")
  function compileJob(request:CamCompileRequest):Result<CamCompileResult, CommandError>;

  /** Compiles a `.job.hxon` and writes its LinuxCNC or GRBL G-code to `outputPath`. */
  @:mutating @:name("cam.export_gcode")
  function exportGcode(request:CamExportRequest):Result<CamExportResult, CommandError>;

  /** Nests the flat blanks of sheet-metal and plate parts on stock sheets, optionally writing the layout as DXF. */
  @:mutating @:name("cam.nest_sheet")
  function nestSheet(request:CamNestRequest):Result<CamNestSummary, CommandError>;
}

/** The CAM commands as a table for a registry of commands called by name. */
function camCommands(service:CamCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CamCommandService>(service);
