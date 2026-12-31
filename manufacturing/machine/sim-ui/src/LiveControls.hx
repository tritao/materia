package materia.machine.sim.ui;

import materia.machine.sim.ui.MachineControlModel.MachineControlAxis;
import materia.machine.sim.ui.MachineSimulationSurface;

/**
 * The model's joint positions in display units (degrees or millimetres), as a live display's driver reads its controls:
 * where a running simulation has the joints, and the design pose otherwise.
 */
class LiveControls implements materia.project.LiveDisplay.LiveInputs {
  /** Joints already reported as missing: controls are made anew for every frame, and one message is enough. */
  @:processWide("joints already warned about, one message a run, on the editor's thread")
  static final reported:Map<String, Bool> = [];

  final axes:Map<String, MachineControlAxis> = [];
  final empty:Bool;
  /** Joint positions that replace the design pose's, in metres and radians. */
  final livePositions:Null<Map<String, Float>>;

  /**
   * `livePositions` (see `simulated`) are joint displacements from the design pose in metres and radians;
   * a joint missing from them keeps its design position.
   */
  public function new(list:Array<MachineControlAxis>, ?livePositions:Map<String, Float>) {
    empty = list.length == 0;
    this.livePositions = livePositions;
    for (axis in list) axes.set(axis.id, axis);
  }

  /** Where `simulation` has its robots' joints relative to the design pose, in metres and radians; null when inactive. */
  public static function simulated(simulation:MachineSimulationSurface):Null<Map<String, Float>> {
    if (!simulation.isActive()) return null;
    final positions:Map<String, Float> = [];
    final ids = simulation.simulatedRobotIds();
    for (robot in simulation.world.robots()) {
      if (!ids.contains(robot.id())) continue;
      final joints = robot.description().joints;
      final measured = robot.snapshot().positions;
      if (joints.length != measured.length) continue;
      for (index in 0...joints.length) positions.set(joints[index], measured.get(index));
    }
    return positions;
  }

  function valueOf(axis:MachineControlAxis):Float {
    final live = livePositions?.get(axis.id);
    return if (live == null) axis.value else axis.value
      + (if (axis.unit == "mm") live * 1000.0 else live * 180.0 / Math.PI);
  }

  /** The joint, or null when the model has none called `id`: a display bound to it would otherwise just look idle. */
  function find(id:String):Null<MachineControlAxis> {
    final axis = axes.get(id);
    // A signal without a binding reads the empty joint, and a model has no joints at all until its assembly loads.
    if (axis != null || id == "" || empty || reported.exists(id)) return axis;
    reported.set(id, true);
    println('materia: a live display reads joint "$id", which this model does not have; it stays at 0');
    return null;
  }

  /** The joint's position, or 0 when the model has no such joint. */
  public function position(id:String):Float {
    final axis = find(id);
    return axis == null ? 0.0 : valueOf(axis);
  }

  /** True when a momentary button's joint is in the lower half of its travel; false for a joint the model lacks. */
  public function pressed(id:String):Bool {
    final axis = find(id);
    if (axis == null) return false;
    final minimum = axis.minimum;
    final maximum = axis.maximum;
    return minimum != null && maximum != null && valueOf(axis) < (minimum + maximum) / 2;
  }

  /** Which of a clicking joint's positions it is at (0 for the first); 0 for a joint without detents. */
  public function detentIndex(id:String):Int {
    final axis = find(id);
    if (axis == null || axis.detents.length == 0) return 0;
    var best = 0;
    final value = valueOf(axis);
    for (i in 1...axis.detents.length) {
      if (Math.abs(axis.detents[i] - value)
        < Math.abs(axis.detents[best] - value)) {
        best = i;
      }
    }
    return best;
  }
}
