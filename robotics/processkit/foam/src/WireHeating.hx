package processkit.foam;

import robotkit.simulation.VirtualHeaters;
import stockkit.CutMove;
import stockkit.CutReport;
import stockkit.Stock;

/** Runtime glue: board output duty drives simulation truth; an explicit foam
    boundary admits intact wires with cutting heat, including residual heat.
    Without that boundary the legacy gate requires power. Motion is independent
    of wire continuity. */
class WireHeating {
  public final plant:WireSupplyPlant;
  public final heater:String;
  final outputs:VirtualHeaters;

  public function new(plant:WireSupplyPlant, outputs:VirtualHeaters, heater:String = "wire") {
    var scale = outputs.outputFullScale(heater);
    if (scale == null || scale != plant.maxVolts)
      throw "Wire heating needs an open-loop output matching the supply voltage";
    this.plant = plant;
    this.outputs = outputs;
    this.heater = heater;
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
    return plant.canCut(wire) ? stock.cut(moves) : new CutReport([]);
  }

  public function report():{brokenWires:Array<String>, supplyTripped:Bool, temperatures:Array<Float>} {
    return {
      brokenWires: plant.brokenWires(),
      supplyTripped: plant.tripped,
      temperatures: [for (i in 0...plant.wires.length) plant.temperature(i)]
    };
  }
}
