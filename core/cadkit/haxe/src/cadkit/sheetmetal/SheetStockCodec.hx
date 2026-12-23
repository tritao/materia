package cadkit.sheetmetal;

import cadkit.sheetmetal.process.ProcessBendRule;
import materia.sheetmetal.SheetStockRecord;
import materialkit.sheetmetal.KFactorTable;

/** Feature documents and portable sheet graphs use one stock conversion. */
class SheetStockCodec {
  public static function describe(stock:SheetMaterial):SheetStockRecord {
    var table = stock.kFactors, process = stock.process;
    return {
      id: stock.id,
      kFactors: table == null ? null : table.rows(),
      process: process == null ? null : process.record(),
      mechanical: stock.mechanical,
      defaultRadiusRatio: stock.defaultRadiusRatio,
      minRadiusRatio: stock.minRadiusRatio,
      grainAngle: stock.grainAngle
    };
  }

  public static function restore(record:SheetStockRecord, thickness:Float):SheetMaterial {
    var rows = record.kFactors, process = record.process;
    return new SheetMaterial(record.id, thickness,
      rows == null ? null : new KFactorTable([for (row in rows) row.ratio], [for (row in rows) row.k]),
      process == null ? null : ProcessBendRule.fromRecord(process), record.mechanical,
      record.defaultRadiusRatio, record.minRadiusRatio, record.grainAngle);
  }
}
