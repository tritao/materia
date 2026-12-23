package cadkit.sheetmetal.process;

import cadkit.sheetmetal.SheetMaterial;
import materia.sheetmetal.ProcessRuleRecord;
import materialkit.sheetmetal.SheetDiagnosis;

/** Immutable air-bending setup; geometry and allowances follow its current stock and measurements. */
class ProcessBendRule {
  public final tooling:ProcessTooling;
  public final calibration:CalibrationTable;
  public final lot:Null<String>;
  final process:BendProcess;

  public function new(tooling:ProcessTooling, ?calibration:CalibrationTable, ?lot:String) {
    if (lot != null && lot.length == 0) throw new SheetDiagnosis("sheet.invalid-calibration-key",
      "A process lot must be explicit or omitted");
    this.tooling = tooling;
    this.calibration = calibration == null ? new CalibrationTable([]) : calibration;
    this.lot = lot;
    process = new AirBending(this.calibration);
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
    return new ProcessBendRule(ProcessTooling.fromRecord(record.tooling),
      new CalibrationTable([for (entry in record.calibration) new CalibrationEntry(entry.lot,
      entry.thickness,
      entry.punchId,
      entry.dieId,
      entry.firstAngle,
      entry.lastAngle,
      entry.depthOffset,
      entry.innerRadius)]),
      record.lot);
  }
}
