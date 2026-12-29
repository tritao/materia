package materia.cad.sheetmetal.ir;

import materia.material.MaterialDef.MaterialMechanical;

/** ANSI K factor at one nonnegative inner-radius/thickness ratio. */
@:wire typedef KFactorRow = {
  @:id(1) var ratio:Float;
  @:id(2) var k:Float;
}

/** Authored stock parameters shared by feature documents and portable sheet graphs. */
@:wire typedef SheetStockRecord = {
  @:id(1) var id:String;
  /** Neutral-axis rows (ANSI K by R/T); every bend's development uses them. */
  @:id(2) var kFactors:Null<Array<KFactorRow>>;
  /** Tooling that sets air-bend radii; absent when radii are authored. */
  @:id(3) var process:Null<ProcessRuleRecord>;
  @:id(4) var mechanical:Null<MaterialMechanical>;
  @:id(5) var defaultRadiusRatio:Null<Float>;
  @:id(6) var minRadiusRatio:Null<Float>;
  @:id(7) var grainAngle:Null<Float>;
}
