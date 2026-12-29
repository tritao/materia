import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.motion.ServoMotor;
import materia.machine.testing.RobotArmFixture;
import materia.machine.testing.RobotArmPreviewFixture;
import materia.project.SceneArtifact;

/** Geometry builds, and forward kinematics puts the tool where the layout says. */
class RobotArmChecks {
  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (!(Math.abs(actual - expected) <= tolerance)) throw '$message: expected $expected, got $actual';
  }

  static function sizeClasses():Void {
    for (cls in [
      materia.machine.robotics.IndustrialArmClass.Reach700,
      materia.machine.robotics.IndustrialArmClass.Reach900,
      materia.machine.robotics.IndustrialArmClass.Reach1300
    ]) {
      final arm = RobotArmFixture(false, null, cls);
      arm.check().throwIfErrors();
      final model = AssemblyModel("mm");
      arm.addTo(model, "");
      final state = AssemblyState(model.definition("industrial-arm"));
      for (spec in arm.specs) state.setJoint(spec.id, 0);
      state.forwardKinematics();
      final upper = AssemblyFrames.transformVector(state.worldPose("upperArm"), 0, 0, 1);
      final forearm = AssemblyFrames.transformVector(state.worldPose("forearm"), 0, 0, 1);
      near(upper.z, 1, "industrial upper arm is vertical at zero");
      near(forearm.y, -1, "industrial forearm is horizontal and forward at zero");
      final centre = state.worldPose("hand");
      for (index in 3...6) {
        final frame = state.worldConnector('joint${index + 1}', index == 5 ? "tool" : "rotor");
        final axis = AssemblyFrames.transformVector(frame, 0, 1, 0);
        final dx = centre.x - frame.x;
        final dy = centre.y - frame.y;
        final dz = centre.z - frame.z;
        final cx = dy * axis.z - dz * axis.y;
        final cy = dz * axis.x - dx * axis.z;
        final cz = dx * axis.y - dy * axis.x;
        near(Math.sqrt(cx * cx + cy * cy + cz * cz), 0, "all wrist axes pass through the clevis centre", 1e-6);
      }
      final actuators:Array<materia.assembly.AssemblyDefinition.AssemblyActuator> =
        model.definition("industrial-arm").actuators ?? throw Exception("Missing actuators");
      if (actuators == null || actuators.length != 6) throw "Industrial class must retain all six drive actuators";
      println('industrial arm ${arm.reference.designation}: zero and spherical axes passed');
    }
  }

  public static function run():Void {
    sizeClasses();
    final scene = SceneArtifact.decode(RobotArmPreviewFixture.arm());
    final definition = scene.assemblyDefinition;
    if (scene.robotTools == null || scene.robotTools.length != 1
      || scene.robotTools[0].sensor == null) {
      throw "Robot arm should carry one suction tool with a vacuum sensor";
    }
    if (scene.missions == null
      || scene.missions[0].steps.length != 4) {
      throw "Robot arm should carry the workpiece to the other pad and back";
    }
    final robot = RobotArmFixture();
    if (definition == null || definition.occurrences.length
      != robot.components().length) {
      throw "Robot arm preview has the wrong number of occurrences";
    }
    for (part in scene.parts) {
      if (part.volume == null
        || part.volume <= 0 || part.inertia == null) {
        throw 'Robot arm part "${part.id}" has no mass properties';
      }
    }
    final revolutes = [for (joint in definition.joints) if ('${joint.type}' == "revolute") joint.id];
    if (revolutes.join(",") != "j1,j2,j3,j4,j5,j6") throw "Robot arm should have joints j1 to j6";

    final actuators = definition.actuators;
    if (actuators == null || actuators.length != 6) throw "Robot arm should have a servo on each of its six joints";
    for (spec in robot.specs) {
      final drive = [for (actuator in actuators) if (actuator.joint == spec.id) actuator];
      if (drive.length != 1
        || drive[0].drive != "servo") {
        throw 'Robot arm joint ${spec.id} should have one servo drive';
      }
      final peakValue = drive[0].peakTorque;
      final topValue = drive[0].maxSpeed;
      final ratioValue = drive[0].gearRatio;
      final efficiencyValue = drive[0].gearEfficiency;
      if (peakValue == null || topValue == null
        || ratioValue == null || efficiencyValue == null) {
        throw 'Robot arm joint ${spec.id} has an incomplete drive';
      }
      final peak:Float = peakValue;
      final top:Float = topValue;
      final ratio:Float = ratioValue;
      final efficiency:Float = efficiencyValue;
      near(ratio, spec.gearbox.ratio, '${spec.id} gearbox ratio');
      near(efficiency, RobotArmFixture.GEARBOX_EFFICIENCY, '${spec.id} gearbox efficiency');
      near(spec.gearbox.jointSpeed(ServoMotor.model(spec.servo).rating.maxSpeed),
        top / ratio,
        '${spec.id} speed limit is the servo\'s over the ratio',
        1e-9);
      near(spec.gearbox.jointTorque(ServoMotor.model(spec.servo).rating.peakTorque),
        peak * ratio * efficiency,
        '${spec.id} torque limit is the servo\'s through the gearbox',
        1e-9);
      final edge = [for (joint in definition.joints) if (joint.id == spec.id) joint][0];
      final edgeSpeed = edge.limits.velocity;
      final edgeEffort = edge.limits.effort;
      if (edgeSpeed != null
        || edgeEffort != null) {
        throw 'Joint ${spec.id} should derive its drive limits at compilation';
      }
    }
    near(robot.specs[0].gearbox.jointSpeed(ServoMotor.model(robot.specs[0].servo).rating.maxSpeed),
      2.094,
      "j1 runs at about 2.1 rad/s",
      1e-3);
    near(robot.specs[0].gearbox.jointTorque(ServoMotor.model(robot.specs[0].servo).rating.peakTorque),
      405.9,
      "and carries about 406 N m",
      0.1);
    final model = AssemblyModel("mm");
    robot.addTo(model, "");
    final straight = AssemblyState(model.definition(RobotArmPreviewFixture.ASSEMBLY_ID));
    for (spec in robot.specs) straight.setJoint(spec.id, 0);
    straight.forwardKinematics();
    final base = straight.worldPose("joint1");
    near(base.z, RobotArmFixture.PEDESTAL_HEIGHT + robot.flange.thickness, "arm base sits on the pedestal flange",
      1e-3);
    final tool = straight.worldPose("toolFlange");
    near(tool.x, 0, "spherical tool flange x at the straight pose", 1e-3);
    near(tool.y,
      -(robot.reference.forearm + robot.joints[3].length
      + robot.reference.wristBody + robot.reference.hand + robot.joints[5].length + robot.toolFlange.thickness),
      "tool flange forward reach at zero",
      1e-3);
    near(tool.z,
      base.z + robot.joints[0].length + robot.reference.turret + robot.reference.upperArm,
      "tool flange height at industrial zero",
      1e-3);
    near(AssemblyFrames.transformVector(tool, 0, 0, 1).y, -1, "tool axis points forward at industrial zero", 1e-6);

    final ready = AssemblyState(model.definition(RobotArmPreviewFixture.ASSEMBLY_ID));
    for (spec in robot.specs) ready.setJoint(spec.id, spec.initial);
    ready.forwardKinematics();
    final readyTool = ready.worldPose("toolFlange");
    near(AssemblyFrames.transformVector(readyTool, 0, 0, 1).z, -1, "tool axis points down in the ready pose", 1e-6);
    final contact = ready.worldConnector("tool/cup", "contact");
    final lift = readyTool.z - contact.z;
    if (!(lift > 80)) throw 'Suction cup should hang well below the tool flange, got $lift mm';
    final approach = AssemblyFrames.transformVector(contact, 0, 1, 0);
    println('robot arm: cup contact at ${Math.round(contact.x)}, ${Math.round(contact.y)}, ${Math.round(contact.z)} mm, '
      + 'axis ${approach.x.roundTo(2)}, ${approach.y.roundTo(2)}, ${approach.z.roundTo(2)}');
    var moving = robot.toolFlange.massProperties().mass;
    for (joint in robot.joints) moving += joint.massProperties().mass;
    for (spec in robot.specs) moving += spec.gearbox.massProperties().mass;
    for (link in robot.links) moving += link.massProperties().mass;
    moving += robot.tool.massPropertiesAtMount().mass;
    println('robot arm: ${moving.roundTo(1)} kg above the base flange, '
      + '${robot.massProperties().mass.roundTo(1)} kg in all');
    println('robot arm: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, tool at '
      + '${Math.round(readyTool.x)}, ${Math.round(readyTool.y)}, ${Math.round(readyTool.z)} mm in the ready pose');
  }
}
