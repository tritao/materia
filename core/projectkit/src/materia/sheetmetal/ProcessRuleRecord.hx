package materia.sheetmetal;

/** Authored tooling and measurements only; predictions are derived on every rebuild. */
@:wire typedef ProcessRuleRecord = {
  @:id(1) var tooling:ProcessToolingRecord;
  @:id(2) var lot:Null<String>;
  @:id(3) var calibration:Array<ProcessCalibrationRecord>;
}

@:wire typedef ProcessToolingRecord = {
  @:id(1) var punchId:String;
  @:id(2) var dieId:String;
  @:id(3) var punchRadius:Float;
  @:id(4) var punchAngle:Float;
  @:id(5) var vWidth:Float;
  @:id(6) var dieAngle:Float;
  @:id(7) var shoulderRadius:Float;
}

@:wire typedef ProcessCalibrationRecord = {
  @:id(1) var lot:String;
  @:id(2) var thickness:Float;
  @:id(3) var punchId:String;
  @:id(4) var dieId:String;
  @:id(5) var firstAngle:Float;
  @:id(6) var lastAngle:Float;
  @:id(7) var depthOffset:Float;
  @:id(8) var innerRadius:Float;
}

/** Contact data has the same validity contract in a material rule and an installed station. */
class ProcessToolingRecords {
  public static function invalid(record:ProcessToolingRecord):Null<String> {
    if (record == null) return "Tool contact data is missing";
    if (record.punchId == null || record.punchId.length == 0) return "Punch identity is missing";
    if (record.dieId == null || record.dieId.length == 0) return "Die identity is missing";
    if (!Math.isFinite(record.punchRadius) || record.punchRadius < 0)
      return "Punch radius must be finite and nonnegative";
    if (!Math.isFinite(record.shoulderRadius) || record.shoulderRadius < 0)
      return "Die shoulder radius must be finite and nonnegative";
    if (!Math.isFinite(record.vWidth) || record.vWidth <= 0) return "Die opening must be finite and positive";
    if (!Math.isFinite(record.punchAngle) || record.punchAngle <= 0 || record.punchAngle >= Math.PI)
      return "Punch included angle must be finite and between zero and pi";
    if (!Math.isFinite(record.dieAngle) || record.dieAngle <= 0 || record.dieAngle >= Math.PI)
      return "Die included angle must be finite and between zero and pi";
    return null;
  }
}
