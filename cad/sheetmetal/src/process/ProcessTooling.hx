package materia.cad.sheetmetal.process;

import materia.cad.sheetmetal.SheetDiagnosis;
import materia.cad.sheetmetal.ir.ProcessRuleRecord.ProcessToolingRecord;
import materia.cad.sheetmetal.ir.ProcessRuleRecord.ProcessToolingRecords;

/** Tool contact dimensions in millimetres; included tool angles are radians. */
class ProcessTooling {

  public function new(public final punchId:String,
      public final dieId:String,
      public final punchRadius:Float,
      public final punchAngle:Float,
      public final vWidth:Float,
      public final dieAngle:Float,
      public final shoulderRadius:Float) {
    final error = ProcessToolingRecords.invalid({
      punchId: punchId,
      dieId: dieId,
      punchRadius: punchRadius,
      punchAngle: punchAngle,
      vWidth: vWidth,
      dieAngle: dieAngle,
      shoulderRadius: shoulderRadius
    });
    if (error != null) throw SheetDiagnosis("sheet.invalid-process-tooling", error);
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
    return ProcessTooling(record.punchId,
      record.dieId,
      record.punchRadius,
      record.punchAngle,
      record.vWidth,
      record.dieAngle,
      record.shoulderRadius);
}
