package materia.robot.runtime;

typedef PowerUpSidePlacement = {
  final offsets:Array<Float>;
  /** Explicit motor followers exempted from shared-axis displacement propagation. */
  final drives:Array<Int>;
};

/** Resolve startup racking in axis SI units, identified by physical home switch. */
class PowerUpSideOffsets {
  public static function resolve(blueprint:RobotRuntimeBlueprint,
      base:Array<Float>, named:Map<String, Float>):PowerUpSidePlacement {
    if (blueprint == null || base == null || base.length != blueprint.jointCount
      || named == null) {
      throw "Side startup offsets require a full machine offset vector";
    }
    final offsets = base.copy();
    final drives:Array<Int> = [];
    for (value in offsets) {
      if (!Math.isFinite(value)) throw "Startup offsets must be finite";
    }
    for (id => entry in named) {
      var contact:Null<materia.robot.model.JointSwitch> = null;
      for (candidate in blueprint.switches) {
        if (candidate.id == id) contact = candidate;
      }
      if (contact == null || contact.role != "home"
        || contact.driveJoint == null) {
        throw 'Startup side "$id" requires a home switch with an explicit motor';
      }
      final binding = SwitchDriveBinding.resolve(blueprint, contact);
      if (contact.driveJoint == contact.joint
        || drives.contains(binding.joint)) {
        throw "Startup racking requires distinct motor followers";
      }
      final value = entry;
      if (value == null || !Math.isFinite(value)) throw "Startup side displacement must be finite";
      final position = offsets[binding.joint] + binding.ratio * value;
      if (!Math.isFinite(position)) throw "Startup motor displacement overflow";
      offsets[binding.joint] = position;
      drives.push(binding.joint);
    }
    drives.sort((a, b) -> std.Comparison.compare(a, b));
    return {offsets: offsets, drives: drives};
  }
}
