import materia.assembly.AssemblyFrames;
import materia.machine.gantry.Gantry;
import materia.machine.gantry.GantrySpec;
import materia.machine.gantry.GantrySpec.GantryDrive;
import materia.machine.motion.LeadScrewThread;
import materia.machine.operator.OperatorAxis;
import materia.machine.operator.OperatorKey;
import materia.machine.operator.OperatorProfile;
import materia.machine.operator.OperatorProfileCodec;
import materia.machine.operator.PendantDisplaySignals;
import materia.machine.hmi.pendant.PendantMachine;
import materia.machine.hmi.pendant.PendantScene;
import materia.machine.hmi.pendant.ReferencePendant;
import materia.machine.structural.LinearAxis;
import materia.project.SceneArtifact;

private class PendantStageFixture extends Gantry {
  public static inline final TRAVEL_X:Float = 200;
  public static inline final TRAVEL_Y:Float = 150;
  public static inline final TRAVEL_Z:Float = 100;

  public function new() {
    final screw:GantryDrive = Screw(LeadScrewThread(MetricTrapezoidal, 12, 3));
    super(GantrySpec(TRAVEL_X, TRAVEL_Y, TRAVEL_Z, {
      driveX: screw,
      driveY: screw,
      driveZ: screw,
      dualY: false,
      motorFrame: 17,
      tableMounted: true
    }), "XYZ");
  }
}

private class PendantLinearAxisFixture {
  public static inline final TRAVEL:Float = 200;
  public static inline final JOINT:String = "carriage-slide";

  public static function axis():LinearAxis return LinearAxis.forRailProfile("MGN12C", 23, 10, TRAVEL);

  public static function operator():OperatorProfile return OperatorProfile("linear-stage", {
    axes: [OperatorAxis("x", "X")],
    pendantAxes: ["x", null, null, null, null, null, null, null, null, null, null],
    keys: [OperatorKey(Unused, ""), OperatorKey(Unused, ""), OperatorKey(Unused, "")],
    modes: [Jog],
    hasSpindle: false,
    hasDoor: false,
    jogRules: []
  });

  public static function axisJoints():Map<String, String> return ["x" => JOINT];
}

/** The pendant attached to a real machine: its profile comes from the machine's joints, they are what its wheel jogs, and a machine with none is refused. */
class PendantAttachTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw message;
  }

  public static function main():Void {
    final stage = PendantStageFixture();
    final machine = PendantMachine.attachedTo(stage);
    check(machine.prefix == "pendant/", "the pendant is included under its own id");
    // The profile is the machine's own: its three actuated joints, in order, on the selector's first three positions.
    final profile = machine.operator;
    check([for (a in profile.axes) a.id].join(",") == "x,y,z",
      "the profile's axes are the stage's joints: " + [for (a in profile.axes) a.id].join(","));
    check(profile.pendantAxes[0] == "x" && profile.pendantAxes[1] == "y" && profile.pendantAxes[2] == "z"
      && profile.pendantAxes[3] == null, "on the first positions of the selector");
    check(!profile.hasSpindle && !profile.hasDoor, "a stage has no spindle or door");
    check(machine.jogs.length == 3, "one jog binding for each axis");
    final joints = [for (j in stage.definition().joints) j.id => j];
    for (binding in machine.jogs) {
      final axis = binding.signal.removePrefix(PendantDisplaySignals.jog(""));
      final joint = joints.get(binding.joint);
      if (joint == null) throw "the stage has the joint " + binding.joint;
      check(binding.joint == axis, "an axis jogs the joint of its id");
      check(joint.type == Prismatic && joint.limits.lower == 0.0, "a prismatic joint from zero: " + binding.joint);
    }
    final x = joints.get("x");
    final z = joints.get("z");
    if (x == null || z == null) throw "the stage has x and z";
    check(x.limits.upper == PendantStageFixture.TRAVEL_X && z.limits.upper == PendantStageFixture.TRAVEL_Z,
      "the joints carry the stage's travel");
    // The profile travels as data, and reads back the same.
    final back = OperatorProfileCodec.decode(std.bytes.Bytes.ofString(machine.profile));
    check(back.name == profile.name && back.axes.length == 3 && back.pendantAxes[2] == "z",
      "the encoded profile round trips");
    // The pendant's own bindings are prefixed to where the pendant sits in the machine.
    final bindings = ReferencePendant.displayBindings(machine);
    check([for (b in bindings) if (b.signal == PendantDisplaySignals.WHEEL) b.joint].join(",")
      == "pendant/jog/wheel/encoder", "the wheel's joint is prefixed");
    // A machine with no joint to jog is refused, not left with a dead wheel; so is a profile axis the machine lacks.
    var refused = false;
    try PendantMachine.attachedTo(materia.machine.assembly.MachineAssembly()) catch (_:Exception) refused = true;
    check(refused, "a machine without a joint cannot take a pendant");
    refused = false;
    try PendantMachine.attachedTo(stage,
      materia.machine.operator.ReferenceOperatorProfiles.drillTap()) catch (_:Exception) refused = true;
    check(refused, "a profile with an axis the stage lacks is refused");
    // The whole scene builds with the pendant's joints under the machine's, and the display carries the machine's profile.
    final scene = SceneArtifact.decode(SceneArtifact.encode(PendantScene.attach(PendantStageFixture(),
      AssemblyFrames.translation(-150, 75, 50))));
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "the scene has an assembly";
    final ids = [for (j in definition.joints) j.id => true];
    for (id in ["x", "y", "z", "pendant/jog/wheel/encoder", "pendant/estop/press", "pendant/cycle-keys/start/press"])
      check(ids.exists(id), "the scene has the joint " + id);
    // A one-axis stage: the machine's own profile names its joint (a library axis whose carriage joint is not called "x").
    final axis = PendantLinearAxisFixture.axis();
    final linear = PendantMachine.attachedTo(axis, PendantLinearAxisFixture.operator(),
      PendantLinearAxisFixture.axisJoints());
    check(linear.jogs.length == 1 && linear.jogs[0].joint == PendantLinearAxisFixture.JOINT,
      "the carriage's joint is what the single axis jogs");
    final carriage = [for (j in axis.definition().joints) if (j.id == PendantLinearAxisFixture.JOINT) j][0];
    final low = carriage.limits.lower;
    final high = carriage.limits.upper;
    if (low == null || high == null) throw "the carriage joint is limited";
    check(carriage.type == Prismatic && Math.abs(high - low - PendantLinearAxisFixture.TRAVEL) < 1e-6,
      "the carriage travels the stage's stroke");
    var wrong = false;
    try PendantMachine.attachedTo(axis, PendantLinearAxisFixture.operator(),
      ["x" => "no-such-joint"]) catch (_:Exception) wrong = true;
    check(wrong, "an axis bound to a joint the machine lacks is refused");
    // Without a binding, the profile's axis id has to be a joint's id.
    var unbound = false;
    try PendantMachine.attachedTo(axis, PendantLinearAxisFixture.operator()) catch (_:Exception) unbound = true;
    check(unbound, "a profile axis with no binding and no joint of that id is refused");
    final linearScene = SceneArtifact.decode(SceneArtifact.encode(PendantScene.attach(PendantLinearAxisFixture.axis(),
      AssemblyFrames.translation(-260, 0, 200),
      null,
      PendantLinearAxisFixture.operator(),
      PendantLinearAxisFixture.axisJoints())));
    final linearDefinition = linearScene.assemblyDefinition;
    if (linearDefinition == null) throw "the linear stage scene has an assembly";
    final linearIds = [for (j in linearDefinition.joints) j.id => true];
    for (id in [PendantLinearAxisFixture.JOINT, "pendant/jog/wheel/encoder"]) {
      check(linearIds.exists(id),
        "the linear stage scene has the joint " + id);
    }
    println("pendant attach tests passed");
  }
}
