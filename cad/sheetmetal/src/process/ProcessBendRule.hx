package materia.cad.sheetmetal.process;

import materia.cad.sheetmetal.SheetDiagnosis;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.ir.ProcessRuleRecord;

/** Immutable air-bending setup; geometry and allowances follow its current stock and measurements. */
class ProcessBendRule {
  public final calibration:CalibrationTable;
  public final lot:Null<String>;
  final process:BendProcess;

  public function new(public final tooling:ProcessTooling, ?calibration:CalibrationTable, ?lot:String) {
    if (lot != null && lot == "") {
      throw SheetDiagnosis("sheet.invalid-calibration-key",
        "A process lot must be explicit or omitted");
    }
    this.calibration = calibration ?? CalibrationTable([]);
    this.lot = lot;
    process = AirBending(this.calibration);
  }
  public function predict(material:SheetMaterial, angle:Float, length:Float):BendProcessResult {
    return process.predict(material, tooling, angle, length, lot);
  }
  /** Released inner radius this tooling gives an air bend of signed `angle`. */
  public function innerRadius(material:SheetMaterial, angle:Float):Float {
    return process.radii(material, tooling, angle, lot).innerRadius;
  }
  public function record():ProcessRuleRecord {
    return {
      tooling: tooling.record(),
      lot: lot,
      calibration: [for (entry in calibration.entries()) {
        lot: entry.lot, thickness: entry.thickness, punchId: entry.punchId, dieId: entry.dieId,
        firstAngle: entry.firstAngle,
        lastAngle: entry.lastAngle, depthOffset: entry.depthOffset, innerRadius: entry.innerRadius
      }]
    };
  }
  public static function fromRecord(record:ProcessRuleRecord):ProcessBendRule {
    return ProcessBendRule(ProcessTooling.fromRecord(record.tooling),
      CalibrationTable([for (entry in record.calibration) CalibrationEntry({
        lot: entry.lot,
        thickness: entry.thickness,
        punchId: entry.punchId,
        dieId: entry.dieId,
        firstAngle: entry.firstAngle,
        lastAngle: entry.lastAngle,
        depthOffset: entry.depthOffset,
        innerRadius: entry.innerRadius
      })]),
      record.lot);
  }
}
