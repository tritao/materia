package materia.sheetmetal;

import materia.project.MaterialDef.MaterialKFactorRow;
import materia.project.MaterialDef.MaterialMechanical;

/** Authored stock parameters shared by feature documents and portable sheet graphs. */
@:wire typedef SheetStockRecord = {
	@:id(1) var id:String;
	@:id(2) var rule:Null<SheetSavedBendRule>;
	@:id(3) var mechanical:Null<MaterialMechanical>;
	@:id(4) var defaultRadiusRatio:Null<Float>;
	@:id(5) var minRadiusRatio:Null<Float>;
	@:id(6) var grainAngle:Null<Float>;
}

@:wire enum SheetSavedBendRule {
	@:id(1) KFactor(rows:Array<MaterialKFactorRow>);
	@:id(2) Process(setup:ProcessRuleRecord);
}
