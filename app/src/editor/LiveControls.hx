package app.editor;

import app.MachineControlModel.MachineControlAxis;

/** The model's joint positions in display units (degrees or millimetres), as a live display's driver reads its controls. */
class LiveControls implements materia.project.LiveDisplay.LiveInputs {
  /** Joints already reported as missing: controls are made anew for every frame, and one message is enough. */
  static final reported:Map<String, Bool> = [];

  final axes:Map<String, MachineControlAxis> = [];
  final empty:Bool;

  public function new(list:Array<MachineControlAxis>) {
    empty = list.length == 0;
    for (axis in list) axes.set(axis.id, axis);
  }

  /** The joint, or null when the model has none called `id`: a display bound to it would otherwise just look idle. */
  function find(id:String):Null<MachineControlAxis> {
    var axis = axes.get(id);
    // A signal without a binding reads the empty joint, and a model has no joints at all until its assembly loads.
    if (axis != null || id.length == 0 || empty || reported.exists(id)) return axis;
    reported.set(id, true);
    println('materia: a live display reads joint "$id", which this model does not have; it stays at 0');
    return null;
  }

  /** The joint's position, or 0 when the model has no such joint. */
  public function position(id:String):Float {
    var axis = find(id);
    return axis == null ? 0.0 : axis.value;
  }

  /** True when a momentary button's joint is in the lower half of its travel; false for a joint the model lacks. */
  public function pressed(id:String):Bool {
    var axis = find(id);
    if (axis == null || axis.minimum == null || axis.maximum == null) return false;
    return axis.value < (axis.minimum + axis.maximum) / 2;
  }

  /** Which of a clicking joint's positions it is at (0 for the first); 0 for a joint without detents. */
  public function detentIndex(id:String):Int {
    var axis = find(id);
    if (axis == null || axis.detents.length == 0) return 0;
    var best = 0;
    for (i in 1...axis.detents.length) if (Math.abs(axis.detents[i] - axis.value)
      < Math.abs(axis.detents[best] - axis.value)) best = i;
    return best;
  }
}
