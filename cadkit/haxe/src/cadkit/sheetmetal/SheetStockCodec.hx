package cadkit.sheetmetal;

import cadkit.sheetmetal.process.ProcessBendRule;
import materia.sheetmetal.SheetStockRecord;
import materia.sheetmetal.SheetStockRecord.SheetSavedBendRule;

/** Feature documents and portable sheet graphs use one stock conversion. */
class SheetStockCodec {
	public static function describe(stock:SheetMaterial):SheetStockRecord {
		var rule:Null<SheetSavedBendRule> = null;
		if (stock.bendRule != null) switch stock.bendRule {
			case KFactor(table): rule = SheetSavedBendRule.KFactor(table.rows());
			case Process(setup): rule = SheetSavedBendRule.Process(setup.record());
		}
		return {id: stock.id, rule: rule, mechanical: stock.mechanical,
			defaultRadiusRatio: stock.defaultRadiusRatio, minRadiusRatio: stock.minRadiusRatio,
			grainAngle: stock.grainAngle};
	}
	public static function restore(record:SheetStockRecord, thickness:Float):SheetMaterial {
		var rule:Null<BendRule> = null;
		if (record.rule != null) switch record.rule {
			case KFactor(rows): rule = BendRule.KFactor(new KFactorTable(
				[for (row in rows) row.ratio], [for (row in rows) row.k]));
			case Process(setup): rule = BendRule.Process(ProcessBendRule.fromRecord(setup));
		}
		return new SheetMaterial(record.id, thickness, rule, record.mechanical,
			record.defaultRadiusRatio, record.minRadiusRatio, record.grainAngle);
	}
}
