import MobileBase.LidarPuck;
import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import machinekit.robot.RobotScene;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import std.bytes.Bytes;

/** Materia project entrypoint for the differential-drive mobile base. */
class MobileBasePreview {
  public static inline final ASSEMBLY_ID:String = "mobile-base";
  public static inline final CELL_ID:String = "mobile-base-cell";

  /**
   * Geometry, joints and initial pose of the base (parts with equal designations share geometry), and
   * its drive: the wheel joints, with the wheel radius and track measured from the assembly.
   */
  public static function base():Bytes {
    var robot = new MobileBase();
    var scene = AssemblyPreview.scene(robot, ASSEMBLY_ID);
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: drive(robot, ""),
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: RobotScene.robotSensors(robot, ""),
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  /** The base at work in its room, driving its round of the shelves and the dock on its own. */
  public static function cell():Bytes {
    var cell = new MobileBaseCell();
    var scene = AssemblyPreview.scene(cell, CELL_ID);
    var baseSection = drive(cell.robot, "robot/");
    var section:SceneArtifactMobileBase = {
      leftWheel: baseSection.leftWheel,
      rightWheel: baseSection.rightWheel,
      wheelRadius: baseSection.wheelRadius,
      trackWidth: baseSection.trackWidth,
      maxLinearSpeed: baseSection.maxLinearSpeed,
      maxAngularSpeed: baseSection.maxAngularSpeed,
      maxLinearAcceleration: baseSection.maxLinearAcceleration,
      maxAngularAcceleration: baseSection.maxAngularAcceleration,
      footprintLength: baseSection.footprintLength,
      footprintWidth: baseSection.footprintWidth,
      robot: "robot",
      origin: metres(MobileBaseCell.ORIGIN),
      energy: baseSection.energy
    };
    scene = {sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: section,
      missions: [{loop: true, steps: [for (step in MobileBaseCell.ROUND) switch step {
        case GoTo(pose):
          {kind: "goTo", pose: metres(pose)};
        case Pick(part, grasp):
          {kind: "pick", at: {occurrence: part, connector: grasp}};
        case Place(table, seat):
          {kind: "place", at: {occurrence: table, connector: seat}};
      }]}],
        robotTools: robotTools(cell.robot, "robot/"),
        robotSensors: RobotScene.robotSensors(cell.robot, "robot/"),
        machineMotion: scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: scene.project,
        printing: scene.printing,
        wireCutting: scene.wireCutting};
    return SceneArtifact.encode(scene);
  }

  /** The tools of the arm the base carries, if any. */
  static function robotTools(robot:MobileBase,
      prefix:String):Array<materia.project.SceneArtifact.SceneArtifactRobotTool> return robot.arm == null
    ? [] : RobotScene.robotTools(robot.arm.tool,
    prefix + "arm/tool");

  /** The drive of `robot`, whose joints carry `prefix`: wheel radius and track measured from its assembly. */
  static function drive(robot:MobileBase, prefix:String):SceneArtifactMobileBase return {
    leftWheel: prefix + "wheel_l",
    rightWheel: prefix + "wheel_r",
    wheelRadius: robot.wheel.radius / 1000,
    trackWidth: robot.trackWidth() / 1000,
    maxLinearSpeed: MobileBase.MAX_LINEAR_SPEED,
    maxAngularSpeed: MobileBase.MAX_ANGULAR_SPEED,
    maxLinearAcceleration: MobileBase.MAX_LINEAR_ACCELERATION,
    maxAngularAcceleration: MobileBase.MAX_ANGULAR_ACCELERATION,
    footprintLength: robot.length / 1000,
    footprintWidth: robot.width / 1000
  };

  static function metres(pose:MobileBaseCell.FloorPose):materia.project.SceneArtifact.SceneArtifactFloorPose return {
    x: pose.x / 1000,
    y: pose.y / 1000,
    yaw: pose.yaw
  };
}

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

  /** The members posed by this run, with their geometry built once each; closed when the run ends. */
  static var clearance:Null<PosedParts> = null;

  static function runChecks():Void {
    var scene = SceneArtifact.decode(MobileBasePreview.base());
    var definition = scene.assemblyDefinition;
    var robot = new MobileBase();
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
    var continuous = [for (joint in definition.joints) if ('${joint.type}' == "continuous") joint.id];
    if (continuous.join(",")
      != "wheel_l,wheel_r") {
      throw 'Mobile base should have wheel joints wheel_l, wheel_r, got $continuous';
    }
    if (definition.joints.length
      != robot.components().length - 1) {
      throw "Every member but the base plate should hang off one joint";
    }

    var model = new AssemblyModel("mm");
    robot.addTo(model, "");
    var state = new AssemblyState(model.definition(MobileBasePreview.ASSEMBLY_ID));
    state.forwardKinematics();
    // It stands on the floor: wheel axles a radius up, caster wheels touching it.
    for (id in ["wheelLeft", "wheelRight"]) {
      var centre = state.worldConnector(id, "centre");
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
    var drive = scene.mobileBase;
    if (drive == null) throw "Mobile base preview should declare its drive";
    near(drive.wheelRadius, robot.wheel.radius / 1000, "declared wheel radius", 1e-12);
    near(drive.trackWidth, 0.38, "declared track width", 1e-12);
    // The wheel limits come from the wheels' drive: each stepper through its gearhead.
    var wheelDrives = scene.assemblyDefinition?.actuators;
    if (wheelDrives == null || wheelDrives.length != 2) throw "Mobile base should drive each wheel with a motor";
    for (motor in wheelDrives) {
      var ratioValue = motor.gearRatio, efficiencyValue = motor.gearEfficiency;
      if (ratioValue == null || efficiencyValue == null || (motor.joint != "wheel_l"
        && motor.joint != "wheel_r")) {
        throw 'Mobile base motor ${motor.id} should drive a wheel through a gearhead';
      }
      var ratio:Float = ratioValue, efficiency:Float = efficiencyValue;
      near(ratio, MobileBase.WHEEL_GEARBOX.ratio, "wheel gearhead ratio");
      near(motor.maxRate / ratio, robot.wheelSpeed(), "wheel speed is the stepper's over the gearhead ratio", 1e-9);
      near(motor.maxEffort * ratio * efficiency,
        robot.wheelTorque(),
        "wheel torque is the stepper's through the gearhead",
        1e-9);
    }
    near(robot.wheelSpeed(), 13.71, "the wheels turn at most about 13.7 rad/s", 0.01);
    near(robot.wheelSpeed() * drive.wheelRadius, 1.03, "which is about 1 m/s on the ground", 0.01);
    var envelope = new kinematicskit.UnicycleEnvelope(robot.wheelSpeed() * drive.wheelRadius, drive.trackWidth);
    var bounded = envelope.constrain(MobileBase.MAX_LINEAR_SPEED, MobileBase.MAX_ANGULAR_SPEED);
    if (Math.abs(bounded.linear) + Math.abs(bounded.angular) * drive.trackWidth / 2
      > robot.wheelSpeed() * drive.wheelRadius + 1e-12) {
      throw "Combined base motion exceeds its wheel limits";
    }
    var higherVoltage = new MobileBase(null, 48);
    if (!(higherVoltage.wheelSpeed() > robot.wheelSpeed())) throw "A 48 V battery must raise the resolved wheel speed";
    var scan = state.worldConnector("lidar", "scan");
    near(scan.z, MobileBase.DECK_Z + MobileBase.DECK_THICKNESS + LidarPuck.SCAN_HEIGHT, "lidar scan height", 1e-9);
    near(scan.x, MobileBase.LIDAR_X, "lidar position along the robot", 1e-9);
    var zero = AssemblyFrames.transformVector(scan, 1, 0, 0), up = AssemblyFrames.transformVector(scan, 0, 0, 1);
    near(zero.x, 1, "lidar zero bearing points ahead", 1e-9);
    near(up.z, 1, "lidar scans a horizontal plane", 1e-9);
    // The scene mounts the lidar where the puck says, scanning the full circle of its connector's plane.
    var sensors = scene.robotSensors;
    if (sensors == null || sensors.length != 1) throw "Mobile base preview should declare its lidar";
    if (sensors[0].mount.occurrence != "lidar" || sensors[0].mount.connector != "scan"
      || sensors[0].kind != "lidar") {
      throw "Mobile base lidar should be mounted at the puck's scan connector";
    }
    var lidar = sensors[0].lidar;
    if (lidar == null) throw "Mobile base lidar should carry its scan model";
    near(lidar.maxRange, LidarPuck.RANGE, "declared lidar range", 1e-12);

    // Each wheel joint turns its wheel about its own motor's shaft, which points outward. Spinning
    // about +Y rolls a wheel forward, so a positive speed drives the left wheel forward and the right one back.
    for (side in [
      {joint: "wheel_l", wheel: "wheelLeft", motor: "motorLeft", forward: 1},
      {joint: "wheel_r", wheel: "wheelRight", motor: "motorRight", forward: -1}
    ]) {
      var shaft = AssemblyFrames.transformVector(state.worldConnector(side.motor, "shaftAxis"), 0, 1, 0);
      near(shaft.y, side.forward, '${side.joint} shaft points outward', 1e-9);
      var start = AssemblyFrames.transformVector(state.worldPose(side.wheel), 1, 0, 0);
      for (angle in [Math.PI / 2, 2.0]) {
        state.setJoint(side.joint, angle);
        state.forwardKinematics();
        var turned = AssemblyFrames.transformVector(state.worldPose(side.wheel), 1, 0, 0);
        // Rodrigues: start turned by `angle` about the shaft (start is perpendicular to it).
        var cross = {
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

    // No two members intersect, with the wheels at rest and turned.
    var ids = [for (entry in robot.components()) entry.id];
    for (angle in [0.0, 0.7]) {
      state.setJoint("wheel_l", angle);
      state.setJoint("wheel_r", -angle);
      state.forwardKinematics();
      var solids = [for (id in ids) posed(robot, state, id)];
      var boxes = [for (solid in solids) PosedParts.boxOf(solid)];
      for (i in 0...ids.length) {
        for (j in i + 1...ids.length) {
          var volume = PosedParts.commonVolume(solids[i], boxes[i], solids[j], boxes[j]);
          if (volume > 1e-3) throw '${ids[i]} collides with ${ids[j]} at wheel angle $angle: ${Math.round(volume)} mm³';
        }
      }
      for (solid in solids) solid.close();
    }

    checkCell();
    var mass = robot.massProperties().mass;
    var bom = robot.billOfMaterials().lines();
    println('mobile base: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${bom.length} BOM lines, ${mass.roundTo(1)} kg, track ${robot.trackWidth()} mm');
  }

  /**
   * In its room the robot starts clear of everything, and every goal leaves a disc as wide as the chassis'
   * corners, plus margin, clear of the room's fixed blocks: the planner can stand the robot there.
   */
  static function checkCell():Void {
    var scene = SceneArtifact.decode(MobileBasePreview.cell());
    if (scene.mobileBase == null || scene.missions == null) throw "Mobile base cell should carry its drive and mission";
    if (scene.robotSensors == null || scene.robotSensors[0].mount.occurrence
      != "robot/lidar") {
      throw "Mobile base cell should carry its lidar, mounted on the robot's puck";
    }
    var cell = new MobileBaseCell();
    var model = new AssemblyModel("mm");
    cell.addTo(model, "");
    var state = new AssemblyState(model.definition(MobileBasePreview.CELL_ID));
    state.forwardKinematics();
    var plate = state.worldPose("robot/basePlate");
    near(plate.x, MobileBaseCell.ORIGIN.x, "the robot stands at its origin, x", 1e-9);
    near(plate.y, MobileBaseCell.ORIGIN.y, "the robot stands at its origin, y", 1e-9);
    var blocks = [for (entry in cell.components()) if (!entry.id.startsWith("robot/")) entry];
    var robotIds = [for (entry in cell.components()) if (entry.id.startsWith("robot/")) entry.id];
    var robotSolids = [for (id in robotIds) posed(cell, state, id)];
    var robotBoxes = [for (solid in robotSolids) PosedParts.boxOf(solid)];
    for (block in blocks) {
      var a = posed(cell, state, block.id), boxA = PosedParts.boxOf(a);
      for (index in 0...robotIds.length) {
        var volume = PosedParts.commonVolume(a, boxA, robotSolids[index], robotBoxes[index]);
        if (volume > 1e-3) {
          a.close();
          PosedParts.closeAll(robotSolids);
          throw 'At its origin the robot\'s ${robotIds[index]} hits ${block.id}';
        }
      }
      a.close();
    }
    PosedParts.closeAll(robotSolids);
    // The chassis' corner radius plus the planner's half-cell margin.
    var radius = Math.sqrt(Math.pow(MobileBase.LENGTH / 2, 2) + Math.pow(MobileBase.WIDTH / 2, 2)) + 40;
    for (goal in MobileBaseCell.GOALS) {
      for (block in blocks) {
        if (block.id == "workpiece") continue;
        var solid = posed(cell, state, block.id);
        var box = solid.shape.bounds();
        // The floor slab lies under the robot, not in its way.
        if (box.get_max().get_z() <= 1e-6) {
          solid.close();
          continue;
        }
        var minX = box.get_min().get_x(), maxX = box.get_max().get_x();
        var minY = box.get_min().get_y(), maxY = box.get_max().get_y();
        solid.close();
        var dx = Math.max(0, Math.max(minX - goal.x, goal.x - maxX));
        var dy = Math.max(0, Math.max(minY - goal.y, goal.y - maxY));
        if (!(Math.sqrt(dx * dx + dy * dy)
          >= radius)) {
          throw 'Goal at ${goal.x}, ${goal.y} is within ${Math.round(radius)} mm of ${block.id}';
        }
      }
    }
    // At each table the place seat is where the arm reaches, on the table top.
    for (table in ["tableNorth", "tableEast"]) {
      var seat = state.worldConnector(table, "placeSeat");
      near(seat.z, MobileBaseCell.TABLE_TOP, '$table seat height', 1e-9);
    }
    checkArm(cell.robot);
    println('mobile base cell: ${scene.parts.length} definitions, ${MobileBaseCell.GOALS.length} goals');
  }

  /**
   * The arm stands on the deck working ahead of the robot: in its ready pose the cup hangs ahead of the
   * chassis on the centre line, and no arm part meets a part of the base.
   */
  static function checkArm(robot:MobileBase):Void {
    var model = new AssemblyModel("mm");
    robot.addTo(model, "");
    var state = new AssemblyState(model.definition("mobile-manipulator"));
    state.forwardKinematics();
    var cup = state.worldConnector("arm/tool/cup", "contact");
    if (!(cup.x > MobileBase.LENGTH / 2) || !(Math.abs(cup.y)
      < 50)) {
      throw 'The arm should work ahead of the robot, its cup is at ${Math.round(cup.x)}, ${Math.round(cup.y)} mm';
    }
    var floor = state.worldConnector("arm/pedestal", "floor");
    near(floor.z, MobileBase.DECK_Z + MobileBase.DECK_THICKNESS, "the arm stands on the deck", 1e-9);
    var armIds = [for (entry in robot.components()) if (entry.id.startsWith("arm/")) entry.id];
    var baseIds = [for (entry in robot.components()) if (!entry.id.startsWith("arm/")) entry.id];
    var armSolids = [for (id in armIds) posed(robot, state, id)],
      baseSolids = [for (id in baseIds) posed(robot,
        state,
        id)];
    var armBoxes = [for (solid in armSolids) PosedParts.boxOf(solid)],
      baseBoxes = [for (solid in baseSolids) PosedParts.boxOf(solid)];
    for (a in 0...armIds.length) {
      for (b in 0...baseIds.length) {
        if (armIds[a] == "arm/pedestal" && baseIds[b] == "deck") continue;
        var volume = PosedParts.commonVolume(armSolids[a], armBoxes[a], baseSolids[b], baseBoxes[b]);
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
    var active = clearance;
    if (active == null) throw "PosedParts scope is not initialized";
    return active.member(robot, state, "Mobile base", id);
  }
}

/** Standalone check of the mobile base example. */
function main():Void MobileBaseChecks.run();
