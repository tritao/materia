package cadkit.sheetmetal;

import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;
import std.collections.ReadonlyArray;

/** One named finding keeps the measured rule and its exact geometry together. */
class SheetFinding {
  public final kind:SheetCheckKind;
  public final code:String;
  public final message:String;
  public final assumed:Bool;
  public final measure:SheetCheckMeasure;
  final geometryData:Array<SheetCheckGeometry>;
  public function new(kind:SheetCheckKind,
      message:String,
      assumed:Bool,
      measure:SheetCheckMeasure,
      geometry:Array<SheetCheckGeometry>) {
    this.kind = kind;
    this.message = message;
    this.assumed = assumed;
    this.measure = measure;
    geometryData = geometry.copy();
    code = switch (kind) {
      case FlatOverlap:
        "sheet.flat-overlap";
      case ShortFlange:
        "sheet.short-flange";
      case CutNearBend:
        "sheet.cut-near-bend";
      case MissingRelief:
        "sheet.missing-relief";
      case SmallRadius:
        "sheet.radius-below-minimum";
      case AlongGrain:
        "sheet.bend-along-grain";
      case ProcessRadius:
        "sheet.process-radius-mismatch";
      case ProcessLimit:
        "sheet.process-limit";
    };
  }
  public function geometry():ReadonlyArray<SheetCheckGeometry> {
    return geometryData;
  }
}

/** Finding measurements carry their units and the rule they were compared with. */
enum SheetCheckMeasure {
  DistanceMm(actual:Float, minimum:Float);
  AngleRadians(actual:Float, minimum:Float);
  AreaMm2(overlap:Float);
  InteriorPoint(position:Vec2);
  /** An authored dimension and the one a rule produces. */
  ExpectedMm(actual:Float, expected:Float);
  /** The named diagnosis a process gave for this bend. */
  Refusal(diagnosis:SheetDiagnosis);
}
