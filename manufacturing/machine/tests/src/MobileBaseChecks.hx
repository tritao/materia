import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.testing.MobileBaseCellFixture;
import materia.machine.testing.MobileBaseFixture;
import materia.machine.testing.MobileBaseFixture.LidarPuck;
import materia.machine.testing.MobileBasePreviewFixture;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;

/** Geometry builds, the base stands on its wheels and casters, the wheels roll, and nothing collides. */
class MobileBaseChecks {
  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (!(Math.abs(actual - expected) <= tolerance)) throw '$message: expected $expected, got $actual';
  }

  public static function run():Void {
    PosedParts.scope(posed -> {
      clearance = posed;
      runChecks();
    });
  }

  static var clearance:Null<PosedParts> = null;

  static function runChecks():Void {
    final scene = SceneArtifact.decode(MobileBasePreviewFixture.base());
    final definition = scene.assemblyDefinition;
    final robot = MobileBaseFixture();
    if (definition == null || definition.occurrences.length
      != robot.components().length) {
      throw "Mobile base preview has the wrong number of occurrences";
    }
    for (part in scene.parts) {
      if (part.volume == null
        || part.volume <= 0 || part.inertia == null) {
        throw 'Mobile base part "${part.id}" has no mass properties';
      }
    }
    final continuous = [for (joint in definition.joints) if ('${joint.type}' == "continuous") joint.id];
    if (continuous.join(",")
      != "wheel_l,wheel_r") {
      throw 'Mobile base should have wheel joints wheel_l, wheel_r, got $continuous';
    }
    if (definition.joints.length
      != robot.components().length - 1) {
      throw "Every member but the base plate should hang off one joint";
    }

    final model = AssemblyModel("mm");
    robot.addTo(model, "");
    final state = AssemblyState(model.definition(MobileBasePreviewFixture.ASSEMBLY_ID));
    state.forwardKinematics();
    for (id in ["wheelLeft", "wheelRight"]) {
      final centre = state.worldConnector(id, "centre");
      near(centre.z, robot.wheel.radius, '$id axle height', 1e-9);
      near(centre.x, 0, '$id sits on the centre line of the base', 1e-9);
    }
    for (id in ["casterFront", "casterRear"]) {
      near(state.worldConnector(id, "floor").z,
        0,
        '$id touches the floor',
        1e-9);
    }
    near(robot.trackWidth(), 380, "track width", 1e-9);
    near(state.worldConnector("wheelLeft", "centre").y,
      -state.worldConnector("wheelRight", "centre").y,
      "the wheels are symmetric about the centre line",
      1e-9);
    final drive = scene.mobileBase;
    if (drive == null) throw "Mobile base preview should declare its drive";
    near(drive.wheelRadius, robot.wheel.radius / 1000, "declared wheel radius", 1e-12);
    near(drive.trackWidth, 0.38, "declared track width", 1e-12);
    final wheelDrives = scene.assemblyDefinition?.actuators;
    if (wheelDrives == null || wheelDrives.length != 2) throw "Mobile base should drive each wheel with a motor";
    for (motor in wheelDrives) {
      final ratioValue = motor.gearRatio;
      final efficiencyValue = motor.gearEfficiency;
      if (ratioValue == null || efficiencyValue == null || (motor.joint != "wheel_l"
        && motor.joint != "wheel_r")) {
        throw 'Mobile base motor ${motor.id} should drive a wheel through a gearhead';
      }
      final ratio:Float = ratioValue;
      final efficiency:Float = efficiencyValue;
      near(ratio, MobileBaseFixture.WHEEL_GEARBOX.ratio, "wheel gearhead ratio");
      near(motor.maxRate / ratio, robot.wheelSpeed(), "wheel speed is the stepper's over the gearhead ratio", 1e-9);
      near(motor.maxEffort * ratio * efficiency,
        robot.wheelTorque(),
        "wheel torque is the stepper's through the gearhead",
        1e-9);
    }
    near(robot.wheelSpeed(), 13.71, "the wheels turn at most about 13.7 rad/s", 0.01);
    near(robot.wheelSpeed() * drive.wheelRadius, 1.03, "which is about 1 m/s on the ground", 0.01);
    final envelope = materia.kinematics.UnicycleEnvelope(robot.wheelSpeed() * drive.wheelRadius, drive.trackWidth);
    final bounded = envelope.constrain(MobileBaseFixture.MAX_LINEAR_SPEED, MobileBaseFixture.MAX_ANGULAR_SPEED);
    if (Math.abs(bounded.linear) + Math.abs(bounded.angular) * drive.trackWidth / 2
      > robot.wheelSpeed() * drive.wheelRadius + 1e-12) {
      throw "Combined base motion exceeds its wheel limits";
    }
    final higherVoltage = MobileBaseFixture(null, 48);
    if (!(higherVoltage.wheelSpeed() > robot.wheelSpeed())) throw "A 48 V battery must raise the resolved wheel speed";
    final scan = state.worldConnector("lidar", "scan");
    near(scan.z,
      MobileBaseFixture.DECK_Z + MobileBaseFixture.DECK_THICKNESS + LidarPuck.SCAN_HEIGHT,
      "lidar scan height",
      1e-9);
    near(scan.x, MobileBaseFixture.LIDAR_X, "lidar position along the robot", 1e-9);
    final zero = AssemblyFrames.transformVector(scan, 1, 0, 0);
    final up = AssemblyFrames.transformVector(scan, 0, 0, 1);
    near(zero.x, 1, "lidar zero bearing points ahead", 1e-9);
    near(up.z, 1, "lidar scans a horizontal plane", 1e-9);
    final sensors = scene.robotSensors;
    if (sensors == null || sensors.length != 1) throw "Mobile base preview should declare its lidar";
    if (sensors[0].mount.occurrence != "lidar" || sensors[0].mount.connector != "scan"
      || sensors[0].kind != "lidar") {
      throw "Mobile base lidar should be mounted at the puck's scan connector";
    }
    final lidar = sensors[0].lidar;
    if (lidar == null) throw "Mobile base lidar should carry its scan model";
    near(lidar.maxRange, LidarPuck.RANGE, "declared lidar range", 1e-12);

    for (side in [
      {joint: "wheel_l", wheel: "wheelLeft", motor: "motorLeft", forward: 1},
      {joint: "wheel_r", wheel: "wheelRight", motor: "motorRight", forward: -1}
    ]) {
      final shaft = AssemblyFrames.transformVector(state.worldConnector(side.motor, "shaftAxis"), 0, 1, 0);
      near(shaft.y, side.forward, '${side.joint} shaft points outward', 1e-9);
      final start = AssemblyFrames.transformVector(state.worldPose(side.wheel), 1, 0, 0);
      for (angle in [Math.PI / 2, 2.0]) {
        state.setJoint(side.joint, angle);
        state.forwardKinematics();
        final turned = AssemblyFrames.transformVector(state.worldPose(side.wheel), 1, 0, 0);
        final cross = {
          x: shaft.y * start.z - shaft.z * start.y,
          y: shaft.z * start.x - shaft.x * start.z,
          z: shaft.x * start.y - shaft.y * start.x
        };
        near(turned.x, Math.cos(angle) * start.x + Math.sin(angle) * cross.x, '${side.joint} at $angle, x', 1e-9);
        near(turned.y, Math.cos(angle) * start.y + Math.sin(angle) * cross.y, '${side.joint} at $angle, y', 1e-9);
        near(turned.z, Math.cos(angle) * start.z + Math.sin(angle) * cross.z, '${side.joint} at $angle, z', 1e-9);
        near(state.worldConnector(side.wheel, "centre").z,
          robot.wheel.radius,
          '${side.joint} at $angle keeps its axle',
          1e-9);
      }
      state.setJoint(side.joint, 0);
    }

    final ids = [for (entry in robot.components()) entry.id];
    for (angle in [0.0, 0.7]) {
      state.setJoint("wheel_l", angle);
      state.setJoint("wheel_r", -angle);
      state.forwardKinematics();
      final solids = [for (id in ids) posed(robot, state, id)];
      final boxes = [for (solid in solids) PosedParts.boxOf(solid)];
      for (i in 0...ids.length) {
        for (j in i + 1...ids.length) {
          final volume = PosedParts.commonVolume(solids[i], boxes[i], solids[j], boxes[j]);
          if (volume > 1e-3) throw '${ids[i]} collides with ${ids[j]} at wheel angle $angle: ${Math.round(volume)} mm³';
        }
      }
      for (solid in solids) solid.close();
    }

    checkCell();
    final mass = robot.massProperties().mass;
    final bom = robot.billOfMaterials().lines();
    println('mobile base: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${bom.length} BOM lines, ${mass.roundTo(1)} kg, track ${robot.trackWidth()} mm');
  }

  static function checkCell():Void {
    final scene = SceneArtifact.decode(MobileBasePreviewFixture.cell());
    if (scene.mobileBase == null || scene.missions == null) throw "Mobile base cell should carry its drive and mission";
    if (scene.robotSensors == null || scene.robotSensors[0].mount.occurrence
      != "robot/lidar") {
      throw "Mobile base cell should carry its lidar, mounted on the robot's puck";
    }
    final cell = MobileBaseCellFixture();
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition(MobileBasePreviewFixture.CELL_ID));
    state.forwardKinematics();
    final plate = state.worldPose("robot/basePlate");
    near(plate.x, MobileBaseCellFixture.ORIGIN.x, "the robot stands at its origin, x", 1e-9);
    near(plate.y, MobileBaseCellFixture.ORIGIN.y, "the robot stands at its origin, y", 1e-9);
    final blocks = [for (entry in cell.components()) if (!entry.id.startsWith("robot/")) entry];
    final robotIds = [for (entry in cell.components()) if (entry.id.startsWith("robot/")) entry.id];
    final robotSolids = [for (id in robotIds) posed(cell, state, id)];
    final robotBoxes = [for (solid in robotSolids) PosedParts.boxOf(solid)];
    for (block in blocks) {
      final a = posed(cell, state, block.id);
      final boxA = PosedParts.boxOf(a);
      for (index in 0...robotIds.length) {
        final volume = PosedParts.commonVolume(a, boxA, robotSolids[index], robotBoxes[index]);
        if (volume > 1e-3) {
          a.close();
          PosedParts.closeAll(robotSolids);
          throw 'At its origin the robot\'s ${robotIds[index]} hits ${block.id}';
        }
      }
      a.close();
    }
    PosedParts.closeAll(robotSolids);
    final radius = Math.sqrt(Math.pow(MobileBaseFixture.LENGTH / 2, 2) + Math.pow(MobileBaseFixture.WIDTH / 2, 2)) + 40;
    for (goal in MobileBaseCellFixture.GOALS) {
      for (block in blocks) {
        if (block.id == "workpiece") continue;
        final solid = posed(cell, state, block.id);
        final box = solid.shape.bounds();
        if (box.get_max().get_z() <= 1e-6) {
          solid.close();
          continue;
        }
        final minX = box.get_min().get_x();
        final maxX = box.get_max().get_x();
        final minY = box.get_min().get_y();
        final maxY = box.get_max().get_y();
        solid.close();
        final dx = Math.max(0, Math.max(minX - goal.x, goal.x - maxX));
        final dy = Math.max(0, Math.max(minY - goal.y, goal.y - maxY));
        if (!(Math.sqrt(dx * dx + dy * dy)
          >= radius)) {
          throw 'Goal at ${goal.x}, ${goal.y} is within ${Math.round(radius)} mm of ${block.id}';
        }
      }
    }
    for (table in ["tableNorth", "tableEast"]) {
      final seat = state.worldConnector(table, "placeSeat");
      near(seat.z, MobileBaseCellFixture.TABLE_TOP, '$table seat height', 1e-9);
    }
    checkArm(cell.robot);
    println('mobile base cell: ${scene.parts.length} definitions, ${MobileBaseCellFixture.GOALS.length} goals');
  }

  static function checkArm(robot:MobileBaseFixture):Void {
    final model = AssemblyModel("mm");
    robot.addTo(model, "");
    final state = AssemblyState(model.definition("mobile-manipulator"));
    state.forwardKinematics();
    final cup = state.worldConnector("arm/tool/cup", "contact");
    if (!(cup.x > MobileBaseFixture.LENGTH / 2) || !(Math.abs(cup.y)
      < 50)) {
      throw 'The arm should work ahead of the robot, its cup is at ${Math.round(cup.x)}, ${Math.round(cup.y)} mm';
    }
    final floor = state.worldConnector("arm/pedestal", "floor");
    near(floor.z, MobileBaseFixture.DECK_Z + MobileBaseFixture.DECK_THICKNESS, "the arm stands on the deck", 1e-9);
    final armIds = [for (entry in robot.components()) if (entry.id.startsWith("arm/")) entry.id];
    final baseIds = [for (entry in robot.components()) if (!entry.id.startsWith("arm/")) entry.id];
    final armSolids = [for (id in armIds) posed(robot, state, id)];
    final baseSolids = [for (id in baseIds) posed(robot,
      state,
      id)];
    final armBoxes = [for (solid in armSolids) PosedParts.boxOf(solid)];
    final baseBoxes = [for (solid in baseSolids) PosedParts.boxOf(solid)];
    for (a in 0...armIds.length) {
      for (b in 0...baseIds.length) {
        if (armIds[a] == "arm/pedestal" && baseIds[b] == "deck") continue;
        final volume = PosedParts.commonVolume(armSolids[a], armBoxes[a], baseSolids[b], baseBoxes[b]);
        if (volume > 1e-3) {
          PosedParts.closeAll(armSolids);
          PosedParts.closeAll(baseSolids);
          throw '${armIds[a]} collides with ${baseIds[b]} on the mobile manipulator: ${Math.round(volume)} mm³';
        }
      }
    }
    PosedParts.closeAll(armSolids);
    PosedParts.closeAll(baseSolids);
    println('mobile manipulator: cup ahead at ${Math.round(cup.x)}, ${Math.round(cup.y)}, ${Math.round(cup.z)} mm');
  }

  static function posed(robot:MachineAssembly, state:AssemblyState, id:String):Part {
    final active = clearance;
    if (active == null) throw "PosedParts scope is not initialized";
    return active.member(robot, state, "Mobile base", id);
  }
}
