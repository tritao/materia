package materia.bim.core;

import std.collections.ReadonlyArray;

struct Wall {
  public final id:String;
  public final label:String;
  public final owner:String;
  public final face:String;
  public final neighbor:String;
  public final assembly:Assembly;
  public final x:Int;
  public final y:Int;
  public final vertical:Bool;
  public final length:Int;
  public final openings:Array<Opening>;
  public final startTrim:Float;
  public final endTrim:Float;
  public final cabinetRun:Null<CabinetRun> = null;
  public final machining:Null<WallMachining> = null;
  public final steelPreset:String = "";
  public final exteriorPositive:Bool = true;
  public final panelBreak:Null<WallPanelBreak> = null;
  public final backingStuds:Array<WallBackingStud> = [];
  public final studOverrides:Array<WallStudOverride> = [];
  public final steelRoofHead:Bool = false;
  public final steelBase:String = "none";
  public final fastening:Null<WallFastening> = null;
  public final bracing:Null<WallBracing> = null;

  public final bearing:String = "auto";
  public final steelTrack:String = "";
  public final studSpacing:Int = 400;
  public final wallCabinetRuns:ReadonlyArray<CabinetRun> = [];

  /** All cabinet runs hosted on this wall: the floor `cabinetRun` (if any) followed by any `wallCabinetRuns`. */
  public function allCabinetRuns():Array<CabinetRun> {
    final result:Array<CabinetRun> = [];
    if (cabinetRun != null) result.push(cabinetRun);
    for (run in wallCabinetRuns) result.push(run);
    return result;
  }

  /** True when this wall hosts at least one floor or upper cabinet run. */
  public function hasCabinets():Bool return cabinetRun != null || wallCabinetRuns.length > 0;

  /** A standalone baseline belongs to its storey without a room boundary. */
  public function independent():Bool return owner == "" && face == "" && neighbor == "";
  public function endX():Int return vertical ? x : x + length;
  public function endY():Int return vertical ? y + length : y;

  public function span():Float return length - startTrim - endTrim;
  public function faceDepth(positive:Bool):Float {
    if (assembly.coreThickness == 0) return assembly.thickness / 2;
    return assembly.coreThickness / 2 + (positive == exteriorPositive
      ? assembly.exteriorFinish : assembly.interiorFinish);
  }
  public function left():Float return x + (vertical ? -faceDepth(true) : startTrim);
  public function bottom():Float return y + (vertical ? startTrim : -faceDepth(false));
  public function right():Float return left() + (vertical ? assembly.thickness : span());
  public function top():Float return bottom() + (vertical ? span() : assembly.thickness);
}
