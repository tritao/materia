package pickingstation;

import machinekit.assembly.MachineAssembly;
import machinekit.component.Bom;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;
import pickingstation.StorageRack.StoragePosition;
import std.collections.ReadonlyArray;

/** One rack plus one adjacent operator bench, derived from station parameters. */
class PickingStation {
  public final config:PickingStationConfig;
  public final rack:StorageRack;
  public final bench:OperatorBench;
  final benchX:Float;

  public function new(?config:PickingStationConfig) {
    this.config = config == null ? PickingStationConfig.defaults() : config;
    rack = new StorageRack(this.config);
    bench = new OperatorBench("PICK-STATION-OPERATOR-BENCH", this.config.benchWidth, this.config.benchDepth,
      this.config.benchHeight);
    benchX = this.config.rackWidth / 2 + this.config.benchWidth / 2 + 180;
  }

  public function storagePositions():ReadonlyArray<StoragePosition> return rack.positions();

  public function instances():Array<StationInstance> {
    var result = rack.instances();
    result.push({
      id: "operator-bench",
      label: "Operator bench",
      component: bench,
      pose: AssemblyFrames.translation(benchX, 0, 0)
    });
    return result;
  }

  /** The station's physical inventory, including hardware without a placed model. */
  public function assembly():MachineAssembly {
    var result = new MachineAssembly();
    result.group("Picking station");
    result.include("rack", rack);
    result.addComponent("operator-bench", bench, AssemblyFrames.translation(benchX, 0, 0));
    result.addBomItem(SocketHeadCapScrew.metric("M5", 12).bom, 4);
    return result;
  }

  public function billOfMaterials():Bom return assembly().billOfMaterials();

  public function componentByInstanceId(id:String):StationInstance {
    for (entry in instances()) if (entry.id == id) return entry;
    throw 'Unknown picking-station instance "$id"';
  }
}
