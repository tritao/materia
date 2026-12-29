package materia.sheetmetal;

import materia.material.MaterialDef.MaterialKFactorRow;
import materia.material.MaterialDef.MaterialMechanical;

/** Authored stock parameters shared by feature documents and portable sheet graphs. */
@:wire typedef SheetStockRecord = {
  @:id(1) var id:String;
  /** Neutral-axis rows (ANSI K by R/T); every bend's development uses them. */
  @:id(2) var kFactors:Null<Array<MaterialKFactorRow>>;
  /** Tooling that sets air-bend radii; absent when radii are authored. */
  @:id(3) var process:Null<ProcessRuleRecord>;
  @:id(4) var mechanical:Null<MaterialMechanical>;
  @:id(5) var defaultRadiusRatio:Null<Float>;
  @:id(6) var minRadiusRatio:Null<Float>;
  @:id(7) var grainAngle:Null<Float>;
}
