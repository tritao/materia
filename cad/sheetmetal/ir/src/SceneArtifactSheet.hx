package materia.cad.sheetmetal.ir;

import materia.cad.sheetmetal.ir.SheetDefinition;

/** Authored stock for one free occurrence; physical density belongs to its existing material record. */
@:wire typedef SceneArtifactSheet = {
  @:id(1) var occurrence:String;
  @:id(2) var graph:SheetDefinition;
  /** Actual starting angles in radians; omitted bend identities mean an unbent strip. */
  @:id(3) var initialAngles:Array<SceneArtifactSheetAngle>;
  /** Maximum rigid-patch surface error in millimetres. */
  @:id(4) var maximumErrorMm:Float;
}

@:wire typedef SceneArtifactSheetAngle = {
  @:id(1) var bend:Int;
  @:id(2) var angle:Float;
}
