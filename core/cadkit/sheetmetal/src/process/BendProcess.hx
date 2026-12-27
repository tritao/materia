package cadkit.sheetmetal.process;

import cadkit.sheetmetal.SheetMaterial;

/** A process predicts one bend from stock, tooling, signed target angle and bend length in mm. */
interface BendProcess {
  /** The radii alone: what development and default radii need, without machine feasibility. */
  function radii(material:SheetMaterial, tooling:ProcessTooling, targetAngle:Float, ?lot:String):BendRadii;
  function predict(material:SheetMaterial,
      tooling:ProcessTooling, targetAngle:Float, length:Float, ?lot:String):BendProcessResult;
}
