package cadkit.sheetmetal.process;

import materia.sheetmetal.ProcessRuleRecord.ProcessToolingRecord;
import materia.sheetmetal.ProcessRuleRecord.ProcessToolingRecords;
import materialkit.sheetmetal.SheetDiagnosis;

/** Tool contact dimensions in millimetres; included tool angles are radians. */
class ProcessTooling {
  public final punchId:String;
  public final dieId:String;
  public final punchRadius:Float;
  public final punchAngle:Float;
  public final vWidth:Float;
  public final dieAngle:Float;
  public final shoulderRadius:Float;

  public function new(punchId:String,
      dieId:String,
      punchRadius:Float,
      punchAngle:Float,
      vWidth:Float,
      dieAngle:Float,
      shoulderRadius:Float) {
    var error = ProcessToolingRecords.invalid({
      punchId: punchId,
      dieId: dieId,
      punchRadius: punchRadius,
      punchAngle: punchAngle,
      vWidth: vWidth,
      dieAngle: dieAngle,
      shoulderRadius: shoulderRadius
    });
    if (error != null) throw new SheetDiagnosis("sheet.invalid-process-tooling", error);
    this.punchId = punchId;
    this.dieId = dieId;
    this.punchRadius = punchRadius;
    this.punchAngle = punchAngle;
    this.vWidth = vWidth;
    this.dieAngle = dieAngle;
    this.shoulderRadius = shoulderRadius;
  }

  /** Portable contact dimensions are shared by material rules and installed press stations. */
  public function record():ProcessToolingRecord return {
    punchId: punchId,
    dieId: dieId,
    punchRadius: punchRadius,
    punchAngle: punchAngle,
    vWidth: vWidth,
    dieAngle: dieAngle,
    shoulderRadius: shoulderRadius
  };

  public static function fromRecord(record:ProcessToolingRecord):ProcessTooling
    return new ProcessTooling(record.punchId,
      record.dieId,
      record.punchRadius,
      record.punchAngle,
      record.vWidth,
      record.dieAngle,
      record.shoulderRadius);
}
