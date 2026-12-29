package materia.machine.pressbrake.planning;

import materia.cad.sheetmetal.WallEdge;

/** Authored wall boundary used for registration; native edge numbering is never a datum. */
class GaugeEdge {
  public function new(public final wall:Int, public final edge:WallEdge) {
    if (wall <= 0 || edge == null) throw "Gauge edge needs a wall identity and authored boundary";
  }
}
