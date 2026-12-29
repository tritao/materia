package materia.robot.tool;

import materia.spatial.Transform3;

/** One grasped part at its pick-specific pose relative to the tool flange. */
class WorkpieceLoad {

  public function new(public final id:String, public final massProperties:MassProperties,
      public final flangeTWorkpiece:Transform3) {
    if (id == null || id == "" || massProperties == null || massProperties.massKg <= 0
      || flangeTWorkpiece == null) {
      throw "Workpiece load requires an id, positive mass and flange pose";
    }
  }

  public function atFlange():MassProperties return massProperties.transformed(flangeTWorkpiece);
}
