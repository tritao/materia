package materia.cad.sheetmetal;

import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.material.sheetmetal.KFactorTable;
import materia.sheetmetal.SheetStockRecord;

/** Feature documents and portable sheet graphs use one stock conversion. */
class SheetStockCodec {
  public static function describe(stock:SheetMaterial):SheetStockRecord {
    final table = stock.kFactors;
    final process = stock.process;
    return {
      id: stock.id,
      kFactors: table?.rows(),
      process: process?.record(),
      mechanical: stock.mechanical,
      defaultRadiusRatio: stock.defaultRadiusRatio,
      minRadiusRatio: stock.minRadiusRatio,
      grainAngle: stock.grainAngle
    };
  }

  public static function restore(record:SheetStockRecord, thickness:Float):SheetMaterial {
    final rows = record.kFactors;
    final process = record.process;
    return SheetMaterial(record.id, thickness, {
      kFactors: rows == null ? null : KFactorTable([for (row in rows) row.ratio], [for (row in rows) row.k]),
      process: process == null ? null : ProcessBendRule.fromRecord(process),
      mechanical: record.mechanical,
      defaultRadiusRatio: record.defaultRadiusRatio,
      minRadiusRatio: record.minRadiusRatio,
      grainAngle: record.grainAngle
    });
  }
}
