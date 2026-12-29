package materia.cad.sheetmetal;

import materia.cad.sheetmetal.ir.SheetStockRecord;

/** Typed document payloads; JSON validation ends here before constructing sheet features. */
@:wire typedef SheetBaseRecord = {
  @:id(1) var source:Int;
  @:id(2) var thickness:Float;
  @:id(3) var side:SheetSide;
  @:id(4) var material:SheetStockRecord;
  @:id(5) var identities:SheetIdentityRecord;
  @:id(6) var wall:Int;
}

@:wire typedef SheetIdentityRecord = {
  @:id(1) var nextWall:Int;
  @:id(2) var nextBend:Int;
}

@:wire typedef SheetFlangeRecord = {
  @:id(1) var source:Int;
  @:id(2) var angle:Float;
  @:id(3) var length:Float;
  @:id(4) var radius:Null<Float>;
  @:id(5) var lengthSpec:LengthSpec;
  @:id(6) var position:FlangePosition;
  @:id(7) var offset:Float;
  @:id(8) var gap1:Float;
  @:id(9) var gap2:Float;
  @:id(10) var extend1:Float;
  @:id(11) var extend2:Float;
  @:id(12) var walls:Array<Int>;
  @:id(13) var bends:Array<Int>;
  @:id(14) var edges:Array<SheetEdgeRecord>;
  @:id(15) var reliefType:ReliefType;
  @:id(16) var reliefSizing:ReliefSizing;
  @:id(17) var reliefWidth:Float;
  @:id(18) var reliefDepth:Float;
}

/** A wall boundary segment by graph identity (`SheetEdgeReference`). */
@:wire typedef SheetEdgeRecord = {
  @:id(1) var wall:Int;
  @:id(2) var identity:String;
}

@:wire typedef SheetHemRecord = {
  @:id(1) var source:Int;
  @:id(2) var length:Float;
  @:id(3) var spec:HemSpec;
  @:id(4) var side:SheetSide;
  @:id(5) var walls:Array<Int>;
  @:id(6) var bends:Array<Int>;
  @:id(7) var edges:Array<SheetEdgeRecord>;
}

@:wire typedef SheetRipRecord = {
  @:id(1) var source:Int;
  @:id(2) var bend:Int;
}

@:wire typedef SheetCutRecord = {
  @:id(1) var source:Int;
  @:id(2) var profile:Int;
  @:id(3) var wall:Int;
  @:id(4) var side:SheetSide;
}

@:wire typedef SheetCornerRecord = {
  @:id(1) var source:Int;
  @:id(2) var first:SheetEdgeRecord;
  @:id(3) var second:SheetEdgeRecord;
  @:id(4) var join:CornerJoin;
  @:id(5) var gap:Float;
  @:id(6) var overlap:Float;
  @:id(7) var relief:CornerRelief;
  @:id(8) var reliefSize:Float;
}
