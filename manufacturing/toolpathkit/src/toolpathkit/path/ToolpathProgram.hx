package toolpathkit.path;

import std.collections.ReadonlyArray;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.path.WireOps.WireFinding;
import toolpathkit.setup.Setup;
import toolpathkit.tool.ToolLibrary;

/** Controller-independent operations and the tools referenced by changes. */
class ToolpathProgram {
  public final ops:Array<ToolpathOp>;
  public final tools:ToolLibrary;
  public final setups:Array<Setup>;
  /** Nonfatal wire geometry findings, including stationary-side pivots. */
  public final wireFindings:Array<WireFinding>;

  public function new(ops:ReadonlyArray<ToolpathOp>, tools:ToolLibrary, setups:Array<Setup>) {
    if (ops == null || tools == null
      || setups == null || setups.length == 0) {
      throw "toolpath program needs operations, tools and setups";
    }
    var ids = new Map<String, Bool>();
    for (setup in setups) {
      if (setup == null || ids.exists(setup.id)) throw "toolpath program has a duplicate or missing setup";
      ids.set(setup.id, true);
    }
    for (index in 0...ops.length) {
      var op = ops[index];
      switch op {
        case PositionJoint(joint, position, _):
          if (joint == null
            || joint == "" || !Math.isFinite(position)) {
            throw 'toolpath op $index: invalid auxiliary position';
          }
        case WaitSignal(channel, _, timeout, _):
          if (channel == null || channel == ""
            || !Math.isFinite(timeout) || timeout <= 0) {
            throw 'toolpath op $index: invalid measured barrier';
          }
        case FeedPerRevolution(master, axis, distance, _):
          if (master == null || master == "" || axis == null || axis == ""
            || !Math.isFinite(distance) || distance < 0) {
            throw 'toolpath op $index: invalid revolution feed';
          }
        case ElectronicGear(follower, terms, _):
          if (follower == null || follower == "" || terms == null || terms.length == 0
            || terms.length > 8) {
            throw 'toolpath op $index: electronic gear needs a follower and one to eight masters';
          }
          var masters:Array<String> = [];
          for (term in terms) {
            if (term == null || term.master == follower
              || masters.contains(term.master)) {
              throw 'toolpath op $index: invalid electronic gear master';
            }
            masters.push(term.master);
          }
        case ReleaseGear(follower, _):
          if (follower == null || follower == "") throw 'toolpath op $index: release gear needs a follower';
        case SetSetup(id, _):
          if (!ids.exists(id)) throw 'toolpath program names unknown setup $id';
        case _:
          PrinterOps.validate(op, index);
      }
    }
    this.ops = ops.copy();
    this.tools = tools;
    this.setups = setups.copy();
    this.wireFindings = WireOps.validate(ops, setups);
  }

  /**
    The volume, in m^3, of the beads the program lays: each `Cut` move's length times the bead
    area of the `Deposit` in force.
   **/
  public function depositedVolume():Float {
    var total = 0.0;
    walkDeposition((volume, _, _) -> {
      total += volume;
    });
    return total;
  }

  /** Deposited volume per layer, in the order the layers first appear. Beads before any `Layer` marker are layer -1. */
  public function layerVolumes():Array<LayerVolume> {
    var layers:Array<LayerVolume> = [];
    walkDeposition((volume, layer, _) -> {
      for (i in 0...layers.length) {
        var entry = layers[i];
        if (entry.index == layer.index) {
          layers[i] = entry with {volume: entry.volume + volume};
          return;
        }
      }
      layers.push(new LayerVolume(layer.index, layer.z, volume));
    });
    return layers;
  }

  /** Deposited volume per `PrintObject`, in the order the objects first appear. Beads outside any object are not listed. */
  public function objectVolumes():Array<ObjectVolume> {
    var objects:Array<ObjectVolume> = [];
    walkDeposition((volume, _, name) -> {
      if (name == null) return;
      for (i in 0...objects.length) {
        var entry = objects[i];
        if (entry.name == name) {
          objects[i] = entry with {volume: entry.volume + volume};
          return;
        }
      }
      objects.push(new ObjectVolume(name, volume));
    });
    return objects;
  }

  function walkDeposition(visit:(Float, {index: Int, z: Float}, Null<String>) -> Void):Void {
    var area = 0.0, layer = {index: -1, z: 0.0}, object:Null<String> = null;
    for (op in ops) {
      switch op {
        case Deposit(bead, _, _, _):
          area = bead;
        case DepositOff(_):
          area = 0.0;
        case Layer(index, z, _):
          layer = {index: index, z: z};
        case PrintObject(name, start, _):
          object = start ? name : null;
        case Move(Cut, geometry, _, _, _), MachineMove(Cut, geometry, _, _, _):
          if (area > 0.0) visit(area * GeometryTools.length(geometry), layer, object);
        case _:
      }
    }
  }
}
