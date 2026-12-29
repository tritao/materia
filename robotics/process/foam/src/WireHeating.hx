package materia.process.foam;

import materia.robot.simulation.VirtualHeaters;
import materia.stock.CutMove;
import materia.stock.CutReport;
import materia.stock.Stock;

/** Runtime glue: board output duty drives simulation truth; an explicit foam
    boundary admits intact wires with cutting heat, including residual heat.
    Without that boundary the legacy gate requires power. Motion is independent
    of wire continuity. */
class WireHeating {

  public function new(public final plant:WireSupplyPlant, final outputs:VirtualHeaters,
      public final heater:String = "wire") {
    final scale = outputs.outputFullScale(heater);
    if (scale == null || scale != plant.maxVolts)
      throw "Wire heating needs an open-loop output matching the supply voltage";
  }

  public function step(seconds:Float):Void {
    outputs.observe();
    plant.step(seconds, outputs.reading(heater).duty);
  }

  public function cut(stock:Stock, wire:Int, moves:Array<CutMove>):CutReport {
    for (move in moves) {
      switch move.motion {
        case Wire(_):
        case _:
          throw "Wire heating only submits wire slabs";
      }
    }
    return plant.canCut(wire) ? stock.cut(moves) : CutReport([]);
  }

  public function report():{brokenWires:Array<String>, supplyTripped:Bool, temperatures:Array<Float>} {
    return {
      brokenWires: plant.brokenWires(),
      supplyTripped: plant.tripped,
      temperatures: [for (i in 0...plant.wires.length) plant.temperature(i)]
    };
  }
}
