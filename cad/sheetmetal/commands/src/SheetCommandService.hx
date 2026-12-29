package materia.cad.sheetmetal.commands;

import haxeon.mcp.CommandError;
import std.rpc.ServiceDispatch;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

@:wire struct SheetBendInfo {
  public final id:Int;
  public final direction:String;
  public final angleDeg:Float;
  public final innerRadiusMm:Float;
  public final allowanceMm:Float;
  public final lengthMm:Float;
}

@:wire struct SheetFlatInspection {
  public final isSheetMetal:Bool;
  public final materialId:Null<String>;
  public final bends:Array<SheetBendInfo>;
}

@:wire struct ExportSheetFlatRequest {
  /** The file to write, ending in `.dxf` or `.svg`. */
  @:pattern("\\.(dxf|svg|DXF|SVG)$") public final path:String;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct ExportedSheetFile {
  public final path:String;
}

/** Headless sheet-metal command surface layered cleanly in `materia.cad.sheetmetal.commands`. */
interface SheetCommandService {
  /** Inspects whether the open `.part.hxon` part is sheet metal, plus material and bend table. */
  @:readOnly @:name("cad.inspect_sheet_flat")
  function inspectSheetFlat():Result<SheetFlatInspection, CommandError>;

  /** Writes the developed flat pattern of an open `.part.hxon` sheet-metal part as DXF or SVG. */
  @:mutating @:name("cad.export_sheet_flat")
  function exportSheetFlat(request:ExportSheetFlatRequest):Result<ExportedSheetFile, CommandError>;
}

/** The sheet-metal commands as a table for a command registry. */
function sheetCommands(service:SheetCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<SheetCommandService>(service);
