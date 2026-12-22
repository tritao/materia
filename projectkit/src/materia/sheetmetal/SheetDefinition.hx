package materia.sheetmetal;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.sheetmetal.SheetStockRecord;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Authored sheet graph in millimetres; solids, FK, allowances and process predictions are rebuilt. */
@:wire typedef SheetDefinition = {
  @:id(1) var version:Int;
  @:id(2) var thickness:Float;
  @:id(3) var material:SheetStockRecord;
  @:id(4) var placement:AssemblyFrame;
  @:id(5) var walls:Array<SheetWallDefinition>;
  @:id(6) var bends:Array<SheetBendDefinition>;
  @:id(7) var rips:Array<Int>;
}

@:wire typedef SheetPointDefinition = {
  @:id(1) var x:Float;
  @:id(2) var y:Float;
}

@:wire enum SheetSegmentDefinition {
  @:id(1) Line(start:SheetPointDefinition, end:SheetPointDefinition);
  @:id(2) Arc(center:SheetPointDefinition, radius:Float, startAngle:Float, sweep:Float);
}

@:wire typedef SheetOutlineDefinition = {
  @:id(1) var loops:Array<Array<SheetSegmentDefinition>>;
  @:id(2) var identities:Array<Array<String>>;
  @:id(3) var origins:Array<Array<BoundaryOrigin>>;
}

@:wire typedef SheetWallDefinition = {
  @:id(1) var id:Int;
  @:id(2) var outline:SheetOutlineDefinition;
}

@:wire typedef SheetAttachmentDefinition = {
  @:id(1) var identity:String;
  @:id(2) var span:SheetSegmentDefinition;
}

@:wire typedef SheetBendCutDefinition = {
  @:id(1) var region:SheetOutlineDefinition;
  @:id(2) var owner:String;
  @:id(3) var origin:BoundaryOrigin;
}

@:wire typedef SheetBendDefinition = {
  @:id(1) var id:Int;
  @:id(2) var wallA:Int;
  @:id(3) var edgeA:SheetAttachmentDefinition;
  @:id(4) var wallB:Int;
  @:id(5) var edgeB:SheetAttachmentDefinition;
  @:id(6) var angle:Float;
  @:id(7) var radius:Float;
  @:id(8) var cuts:Array<SheetBendCutDefinition>;
}

/** One current graph format; callers rebuild native sheet semantics after typed decoding. */
class SheetDefinitions {
  public static inline var VERSION:Int = 3;

  public static function validateVersion(value:SheetDefinition):Void {
    if (value.version != VERSION)
      throw 'Sheet definition schema v${value.version} is unsupported; expected v$VERSION';
  }

  public static function encode(value:SheetDefinition):String {
    validateVersion(value);
    return JsonWire.encode(value);
  }

  public static function decode(text:String):SheetDefinition {
    var value:SheetDefinition = switch JsonWire.decode<SheetDefinition>(text) {
      case Ok(decoded): decoded;
      case Err(error): throw new WireFailure(error);
    };
    validateVersion(value);
    return value;
  }
}
