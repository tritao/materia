package projectkit.commands;

import std.rpc.ServiceDispatch;

/** Parameters for `cad.export_drawing` (full HLR/section/ISO-thread/BOM 2D engineering drawing). */
@:wire struct ExportDrawingRequest {
  /** Destination file path ending in `.pdf`, `.svg`, or `.dxf`. */
  @:minLength(1) public final path:String;
  /** Geometry source: `"auto"` (default: open CAD part, else open assembly), `"part"`, or `"assembly"`. */
  public final source:String = "auto";
  /** ISO paper format (`A4`, `A3`, `A2`, `A1`, `A0`). Defaults to `A3`. */
  public final format:String = "A3";
  /** Portrait orientation when true; landscape (default) when false. */
  public final portrait:Bool = false;
  /** Include Section A-A cut view alongside Front/Top/Right/Isometric. */
  public final includeSection:Bool = false;
  /** Section plane axis when `includeSection` is true: 0 = X, 1 = Y (default), 2 = Z. */
  public final sectionAxis:Int = 1;
  /** Show dashed hidden edges (default true). */
  public final showHiddenLines:Bool = true;
  /** Show overall view dimensions (default true). */
  public final showDimensions:Bool = true;
  /** Include PARTS LIST BOM table (default true). */
  public final showBom:Bool = true;
  /** Optional radial explode factor (`0.0 .. 1.0`) for multi-part assembly drawings. */
  @:min(0.0) @:max(1.0) public final explodeFactor:Float = 0.0;
  /** Optional explicit model-to-paper scale factor (<= 0 for automatic best fit). */
  public final scale:Float = 0.0;
}

/** Result returned by `cad.export_drawing`. */
@:wire struct ExportDrawingResult {
  public final path:String;
  public final sourceKind:String;
  public final format:String;
  public final scale:Float;
  public final viewCount:Int;
  public final views:Array<String>;
}

/**
 * Generic Materia 2D mechanical engineering drawing command service (routed to MCP, CLI, and app).
 * Works over both open CAD parts and open multi-part assemblies with optional radial explode.
 */
interface DrawingCommandService {
  /**
   * Project the open CAD part or assembly into orthographic / isometric / section views with hidden-line
   * removal, ISO 6410-1 thread callouts, title block, and BOM table, and export to `.pdf`, `.svg`, or `.dxf`.
   */
  @:name("cad.export_drawing")
  public function exportDrawing(request:ExportDrawingRequest):Result<ExportDrawingResult, CommandError>;
}

/** Returns the service dispatch table for `DrawingCommandService`. */
function drawingCommands(handler:DrawingCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<DrawingCommandService>(handler);
