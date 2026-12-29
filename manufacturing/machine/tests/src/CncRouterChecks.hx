import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentDetail;
import materia.machine.motion.LinearRail;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.testing.CncRouterFixture;
import materia.machine.testing.CncRouterPreviewFixture;
import materia.project.SceneArtifact;

/** Geometry builds, the axes move the tool where machine coordinates say, and nothing collides. */
class CncRouterChecks {
  public static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (!(Math.abs(actual - expected) <= tolerance)) throw '$message: expected $expected, got $actual';
  }

  public static function run():Void withGeometry(runChecks);

  /** Own the geometry cache for checks invoked from either standalone fixture. */
  public static function withGeometry(check:() -> Void):Void {
    PosedParts.scope(posed -> {
      clearance = posed;
      try check() catch (error:Exception) {
        clearance = null;
        throw error;
      }
      clearance = null;
    });
  }

  /** The members posed by this run, with their geometry built once each; closed when the run ends. */
  static var clearance:Null<PosedParts> = null;

  static function runChecks():Void {
    final scene = SceneArtifact.decode(CncRouterPreviewFixture.router());
    final definition = scene.assemblyDefinition;
    final router = CncRouterFixture();
    if (definition == null || definition.occurrences.length
      != router.components().length) {
      throw "CNC router preview has the wrong number of occurrences";
    }
    for (part in scene.parts) {
      if (part.volume == null
        || part.volume <= 0 || part.inertia == null) {
        throw 'CNC router part "${part.id}" has no mass properties';
      }
    }
    final prismatic = [for (joint in definition.joints) if ('${joint.type}' == "prismatic") joint.id];
    if (prismatic.join(",") != "y,x,z") throw 'CNC router should have prismatic joints y, x, z, got $prismatic';

    final model = AssemblyModel("mm");
    router.addTo(model, "");
    final state = AssemblyState(model.definition(CncRouterPreviewFixture.ASSEMBLY_ID));
    final fixed = ["sideLeft", "railYRight", "spoilboard", "stock", "clampLeft", "motorYRight"];
    final fixedPoses = [for (id in fixed) state.worldPose(id)];
    // Corners of the travel box and a point inside it.
    final positions = [
      [150.0, 150, 0],
      [0.0, 0, 0],
      [300.0, 300, -80],
      [0.0, 300, -80],
      [300.0, 0, -40],
      [37.5, 212, -12.5]
    ];
    for (position in positions) {
      state.setJoint("x", position[0]);
      state.setJoint("y", position[1]);
      state.setJoint("z", position[2]);
      state.forwardKinematics();
      final expected = CncRouterFixture.noseAt(position[0], position[1], position[2]);
      final nose = state.worldConnector("spindle", "nose");
      final tip = state.worldConnector("tool", "tip");
      final label = 'spindle nose at machine ${position.join(", ")}';
      near(nose.x, expected.x, '$label, x', 1e-6);
      near(nose.y, expected.y, '$label, y', 1e-6);
      near(nose.z, expected.z, '$label, z', 1e-6);
      near(tip.z, expected.z - router.tool.stickout, '$label: tool 1 tip is its length below', 1e-6);
      near(AssemblyFrames.transformVector(tip, 0, 1, 0).z, 1, '$label: tool axis points up', 1e-9);
      for (i in 0...fixed.length) {
        final pose = state.worldPose(fixed[i]);
        final start = fixedPoses[i];
        near(pose.x + pose.y + pose.z, start.x + start.y + start.z, '${fixed[i]} stays put', 1e-9);
      }
      checkBlocksOnRails(router, state);
      // Tr10 × 2 right-hand screws pointing against their axes: half a turn per millimetre.
      for (screw in [
        {id: "screwX", axis: 0},
        {id: "screwYLeft", axis: 1},
        {id: "screwYRight", axis: 1},
        {id: "screwZ", axis: 2}
      ]) {
        near(state.joint(screw.id + "-turn"),
          Math.PI * position[screw.axis],
          '$label: ${screw.id} turns with its axis',
          1e-9);
      }
    }

    // Z reaches through the stock into the spoilboard, and at the top of travel the tool clears the clamps.
    final longest = Math.max(router.tool.stickout, router.drill.stickout);
    final throughCut = CncRouterFixture.SPOILBOARD_TOP + router.tool.stickout - CncRouterFixture.MACHINE_ZERO_Z;
    if (!(throughCut >= router.specs[2].lower)) throw "Z should reach through the stock";
    if (!(CncRouterFixture.noseAt(0,
      0, 0).z - longest > CncRouterFixture.STOCK_TOP + 25)) {
      throw "at the top of Z every tool should clear the clamps";
    }
    final tools = router.tools();
    if (tools.length != 2 || Math.abs(tools[0].length - router.tool.stickout / 1000) > 1e-12
      || Math.abs(tools[1].profile().cuttingDiameter() - router.drill.diameter / 1000)
      > 1e-12) {
      throw "the tool table should list the end mill and the drill by their lengths and shapes";
    }
    // Cutting through the stock, the Z slide and spindle stay clear of it, and the flutes span it.
    if (!(router.tool.fluteLength >= CncRouterFixture.STOCK_HEIGHT))
      throw 'the end mill flutes (${router.tool.fluteLength} mm, stickout ${router.tool.stickout}, d ${router.tool.diameter}) should span the ${CncRouterFixture.STOCK_HEIGHT} mm stock';
    final moving = ["zPlate", "spindleClamp", "spindle", "blockZLeft", "blockZRight"];
    checkClear(router, state, [150, 150, throughCut], moving, ["stock", "clampLeft", "clampRight", "spoilboard"]);
    checkClear(router, state, [150, 150, router.specs[2].lower], moving, ["clampLeft", "clampRight", "spoilboard"]);
    // The tool is the one part meant to meet the stock.
    if (overlap(router, state, [150, 150, -60], "tool", "stock") <= 0) throw "at depth the tool should be in the stock";
    // Gantry and carriages at the ends of travel.
    final gantry = [
      "uprightLeft",
      "uprightRight",
      "nutBracketYLeft",
      "nutBracketYRight",
      "beamUpper",
      "beamLower",
      "blockYLeft",
      "blockYRight",
      "motorX"
    ];
    final frame = [
      "motorPlateYLeft",
      "motorPlateYRight",
      "motorYLeft",
      "motorYRight",
      "sideLeft",
      "sideRight",
      "railYLeft",
      "railYRight",
      "crossBack",
      "crossFront",
      "spoilboard"
    ];
    checkClear(router, state, [300, 300, 0], gantry, frame);
    checkClear(router, state, [0, 0, 0], gantry, frame);
    final carriage = ["xPlate", "nutBracketX", "motorBracketZ", "motorZ", "zPlate", "blockXUpper", "blockXLower"];
    checkClear(router, state, [0, 0, 0], carriage, ["uprightLeft", "beamUpper", "beamLower", "screwX"]);
    checkClear(router, state, [300, 0, 0], carriage, ["uprightRight", "motorX", "beamUpper", "beamLower"]);
    checkClear(router,
      state,
      [150, 150, 0],
      ["zPlate", "spindle", "spindleClamp"],
      ["motorBracketZ", "motorZ", "xPlate", "screwZ"]);
    checkClear(router,
      state,
      [150, 150, -80],
      ["zPlate", "spindle", "spindleClamp"],
      ["motorBracketZ", "motorZ", "xPlate", "screwZ"]);

    // Each screw's turn is a lead-screw drive, so its thread sets the ratio.
    checkClear(router, state, [150, 150, 0], ["screwZNut"], ["xPlate", "zPlate", "motorBracketZ"]);
    checkClear(router, state, [150, 150, -80], ["screwZNut"], ["xPlate", "zPlate", "motorBracketZ"]);
    for (screw in ["screwX", "screwYLeft", "screwYRight", "screwZ"]) {
      final drive = router.transmissionFor(screw + "-lead");
      if (drive == null || !switch drive.source {
        case LeadScrew(id, nut):
          id == screw && nut == screw + "Nut";
        default:
          false;
      }) {
        throw '$screw should turn through a lead-screw drive';
      }
    }
    // Each shaft coupling turns inside its mount's pilot bore, clear of the motor and the mount.
    checkClear(router, state, [150, 150, 0], ["screwYLeftCoupling"], ["motorPlateYLeft", "motorYLeft"]);
    checkClear(router, state, [150, 150, 0], ["motorYLeft"], ["motorPlateYLeft"]);
    checkClear(router, state, [150, 150, 0], ["motorX"], ["uprightRight"]);
    checkClear(router,
      state,
      [150, 150, 0],
      ["motorZ", "screwZCoupling"],
      ["motorBracketZ", "standoffZ1", "standoffZ2", "standoffZ3", "standoffZ4"]);
    checkClear(router, state, [150, 150, 0], ["screwYRightCoupling"], ["motorPlateYRight"]);
    checkClear(router, state, [0, 0, 0], ["screwXCoupling"], ["uprightRight", "xPlate", "nutBracketX"]);
    checkClear(router, state, [300, 0, -80], ["screwXCoupling"], ["uprightRight", "xPlate", "nutBracketX"]);
    checkClear(router,
      state,
      [150, 150, 0],
      ["screwZCoupling"],
      ["motorBracketZ", "zPlate", "blockZLeft", "blockZRight"]);
    checkClear(router, state, [150, 150, -80], ["screwZCoupling"], ["motorBracketZ", "zPlate"]);
    // Every axis has room past its travel before its blocks reach their rail ends.
    near(router.axisOvertravel("x"), 62.65, "x overtravel", 1e-6);
    near(router.axisOvertravel("y"), 6.65, "y overtravel", 1e-6);
    near(router.axisOvertravel("z"), 0.5, "z overtravel", 1e-6);
    // The part the router machines: its recesses' closed-form volume is what the solid loses.
    final plate = CncRouterPreviewFixture.motorPlate();
    final solid = plate.geometry(ComponentDetail.Preview);
    final block = CncRouterFixture.STOCK_WIDTH * CncRouterFixture.STOCK_DEPTH * CncRouterFixture.STOCK_HEIGHT;
    near(solid.volume(),
      block - plate.removedVolume(), "the motor plate is the block less its recesses and holes", 1.0);
    solid.close();
    final bom = router.billOfMaterials().lines();
    final motors = [for (entry in router.components()) if ((entry.component is NemaStepper)) entry.id];
    if (motors.length != 4) throw 'CNC router should have four stepper motors, got $motors';
    final mass = router.massProperties().mass;
    println('cnc router: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${bom.length} BOM lines, ${mass.roundTo(1)} kg');
    checkXHomeClearance(router);
    runBelts();
  }

  /**
   * The belt-driven router: its pulleys turn travel over their pitch radius (and the right way, by
   * the rule of a belt's strand), its belts are whole teeth long, clear the frame and are clamped on
   * exactly one strand each, and its motors, plates and idlers clear the gantry.
   */
  static function runBelts():Void {
    final router = CncRouterFixture(true);
    final scene = AssemblyPreview.scene(router, CncRouterPreviewFixture.ASSEMBLY_ID);
    final definition = scene.assemblyDefinition;
    if (definition == null || definition.occurrences.length
      != router.components().length) {
      throw "belt router preview has the wrong number of occurrences";
    }
    final prismatic = [for (joint in definition.joints) if ('${joint.type}' == "prismatic") joint.id];
    if (prismatic.join(",") != "y,x,z") throw 'belt router should have prismatic joints y, x, z, got $prismatic';
    final motors = [for (entry in router.components()) if ((entry.component is NemaStepper)) entry.id];
    if (motors.length != 4) throw 'belt router should have four stepper motors, got $motors';

    final model = AssemblyModel("mm");
    router.addTo(model, "");
    final state = AssemblyState(model.definition(CncRouterPreviewFixture.ASSEMBLY_ID));
    final radius = 2 * 20 / (2 * Math.PI);
    // Each pulley's drive is a belt drive of its pulley, and turns the way a belt clamped on the lower
    // strand makes it: the strand's point on the pulley moves along the axis with the carriage.
    final pulleys = [
      {id: "pulleyX", axis: 0, direction: [1.0, 0, 0]},
      {id: "idlerX", axis: 0, direction: [1.0, 0, 0]},
      {id: "pulleyYLeft", axis: 1, direction: [0.0, 1, 0]},
      {id: "idlerYLeft", axis: 1, direction: [0.0, 1, 0]},
      {id: "pulleyYRight", axis: 1, direction: [0.0, 1, 0]},
      {id: "idlerYRight", axis: 1, direction: [0.0, 1, 0]}
    ];
    for (pulley in pulleys) {
      final drive = beltDrive(router, pulley.id);
      final joint = [for (candidate in definition.joints) if (candidate.id == pulley.id + "-turn") candidate][0];
      // The lower strand's point on the pulley is straight below its axis.
      // Turning by about moves a point straight below the axis by about x (0, 0, -1) = (-about.y, about.x, 0).
      final about = joint.axis;
      final along = -about.y * pulley.direction[0] + about.x * pulley.direction[1];
      near(materia.machine.assembly.Sense.SenseTools.sign(drive.sense),
        along,
        '${pulley.id} turns the way its lower strand moves',
        1e-9);
    }
    final positions = [
      [150.0, 150, 0],
      [0.0, 0, 0],
      [300.0, 300, -80],
      [0.0, 300, -80],
      [300.0, 0, -40],
      [37.5, 212, -12.5]
    ];
    for (position in positions) {
      state.setJoint("x", position[0]);
      state.setJoint("y", position[1]);
      state.setJoint("z", position[2]);
      state.forwardKinematics();
      final expected = CncRouterFixture.noseAt(position[0], position[1], position[2]);
      final nose = state.worldConnector("spindle", "nose");
      near(nose.x, expected.x, 'belt router nose, x', 1e-6);
      near(nose.y, expected.y, 'belt router nose, y', 1e-6);
      near(nose.z, expected.z, 'belt router nose, z', 1e-6);
      for (pulley in pulleys) {
        final drive = beltDrive(router, pulley.id);
        final turned = state.joint(pulley.id + "-turn");
        near(turned,
          materia.machine.assembly.Sense.SenseTools.sign(drive.sense) * position[pulley.axis] / radius,
          '${pulley.id} turns travel over its pitch radius',
          1e-9);
      }
      near(state.joint("screwZ-turn"), Math.PI * position[2], "Z still turns its screw", 1e-9);
    }

    // Whole teeth: 20-tooth GT2 pulleys put the loop at the centre distance plus 20 teeth.
    final report:Array<String> = [];
    for (id in ["beltX", "beltYLeft", "beltYRight"]) {
      final loop = belt(router, id);
      near(loop.slack(), 0, '$id is a whole number of teeth long', 1e-6);
      near(loop.centreAdjustment(), 0, '$id needs no centre adjustment', 1e-6);
      report.push('$id ${loop.teeth} teeth, ${loop.length.roundTo(2)} mm');
    }
    near(belt(router, "beltX").length, 2 * 444 + 40, "X belt length", 1e-6);
    near(belt(router, "beltYLeft").length, 2 * 640 + 40, "Y belt length", 1e-6);

    // Each belt clears the frame, and its carriage's bracket holds exactly its lower strand: a band
    // 6 mm wide and 1.38 mm thick through the bracket's 40 mm.
    final clamp = 6 * 1.38 * 40;
    final xFrame = [
      "beamUpper",
      "beamLower",
      "uprightLeft",
      "uprightRight",
      "motorPlateX",
      "idlerPlateX",
      "xPlate",
      "blockXUpper",
      "blockXLower",
      "zPlate",
      "motorBracketZ",
      "motorZ",
      "screwZ",
      "spindle",
      "spindleClamp",
      "axleX"
    ];
    for (at in [[0.0, 0, 0], [300.0, 300, -80], [150.0, 150, 0]]) {
      checkClear(router, state, at, ["beltX"], xFrame);
      near(overlap(router, state, at, "beltX", "beltBracketX"), clamp, "the X bracket clamps one strand", 0.5);
    }
    final yFrame = [
      "sideLeft",
      "sideRight",
      "railYLeft",
      "railYRight",
      "crossFront",
      "crossMiddle",
      "crossBack",
      "spoilboard",
      "blockYLeft",
      "blockYRight",
      "uprightLeft",
      "uprightRight",
      "motorPlateYLeft",
      "motorPlateYRight",
      "idlerPlateYLeft",
      "idlerPlateYRight",
      "motorYLeft",
      "motorYRight",
      "axleYLeft",
      "axleYRight"
    ];
    for (at in [[150.0, 0, 0], [150.0, 300, 0], [150.0, 150, 0]]) {
      checkClear(router, state, at, ["beltYLeft", "beltYRight"], yFrame);
      near(overlap(router, state, at, "beltYLeft", "beltBracketYLeft"),
        clamp,
        "the left Y bracket clamps one strand",
        0.5);
      near(overlap(router, state, at, "beltYRight", "beltBracketYRight"),
        clamp,
        "the right Y bracket clamps one strand",
        0.5);
    }
    // Motors, plates and idlers clear the gantry and carriage at the ends of travel.
    final gantry = [
      "uprightLeft",
      "uprightRight",
      "beltBracketYLeft",
      "beltBracketYRight",
      "beamUpper",
      "beamLower",
      "blockYLeft",
      "blockYRight",
      "motorX",
      "motorPlateX",
      "idlerPlateX",
      "pulleyX",
      "idlerX"
    ];
    final ends = ["motorPlateYLeft", "motorPlateYRight", "motorYLeft", "motorYRight", "pulleyYLeft", "pulleyYRight"];
    checkClear(router, state, [150, 300, 0], gantry, ends);
    checkClear(router,
      state,
      [150, 0, 0],
      gantry,
      ["idlerPlateYLeft", "idlerPlateYRight", "idlerYLeft", "idlerYRight", "axleYLeft", "axleYRight"]);
    checkClear(router,
      state,
      [300, 300, -80],
      ["motorX", "motorPlateX", "idlerPlateX", "pulleyX", "idlerX"],
      ["crossBack", "sideLeft", "sideRight", "spoilboard"]);
    checkClear(router,
      state,
      [300, 0, 0],
      ["xPlate", "beltBracketX", "blockXUpper", "blockXLower"],
      ["pulleyX", "idlerX", "motorX", "motorPlateX", "idlerPlateX"]);
    checkClear(router,
      state,
      [0, 0, 0],
      ["xPlate", "beltBracketX", "blockXUpper", "blockXLower"],
      ["pulleyX", "idlerX", "motorX", "motorPlateX", "idlerPlateX"]);
    checkXHomeClearance(router);
    println('cnc router belts: ${report.join("; ")}');
  }

  static function beltDrive(router:CncRouterFixture,
      pulley:String):materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord {
    final drive = router.transmissionFor(pulley + "-belt");
    if (drive == null) throw '$pulley should turn through a belt drive';
    if (!switch drive.source {
      case TimingBelt(_, id), BeltIdler(_, id):
        id == pulley;
      default:
        false;
    }) {
      throw '$pulley should turn through a belt drive';
    }
    return drive;
  }

  static function belt(router:CncRouterFixture, id:String):TimingBelt {
    for (entry in router.components()) {
      if (entry.id == id) {
        return cast(entry.component,
          TimingBelt);
      }
    }
    throw 'belt router has no member "$id"';
  }

  /** Every rail block stays within its rail's usable length. */
  static function checkBlocksOnRails(router:CncRouterFixture, state:AssemblyState):Void {
    for (pair in [
      ["railYLeft", "blockYLeft"],
      ["railYRight", "blockYRight"],
      ["railXUpper", "blockXUpper"],
      ["railXLower", "blockXLower"],
      ["railZLeft", "blockZLeft"],
      ["railZRight", "blockZRight"]
    ]) {
      final local = AssemblyFrames.compose(AssemblyFrames.inverse(state.worldPose(pair[0])), state.worldPose(pair[1]));
      final rail = [for (entry in router.components()) if (entry.id == pair[0]) cast(entry.component, LinearRail)][0];
      final reach = rail.spec.railEndMargin + rail.spec.blockLength / 2;
      near(local.x, 0, '${pair[1]} centred on ${pair[0]}', 1e-6);
      near(local.y, 0, '${pair[1]} seated on ${pair[0]}', 1e-6);
      if (!(local.z >= reach - 1e-6 && local.z
        <= rail.length - reach + 1e-6)) {
        throw '${pair[1]} runs off ${pair[0]}: ${local.z} of ${rail.length} mm';
      }
    }
  }

  /** No member of `moving` intersects a member of `others` at machine position `at`. */
  static function checkXHomeClearance(router:CncRouterFixture):Void {
    final baseDefinition = router.definition();
    final updatedJoints = [for (joint in baseDefinition.joints) {
      final limits = joint.limits;
      final overtravel = limits.overtravel;
      if (overtravel == null) {
        joint;
      }
      else {
        final newLimits:materia.assembly.AssemblyDefinition.AssemblyJointLimits = {
          lower: limits.lower == null ? null : limits.lower - overtravel,
          upper: limits.upper == null ? null : limits.upper + overtravel,
          velocity: limits.velocity,
          effort: limits.effort,
          // This private geometry probe already includes physical overtravel in its bounds.
          // Keeping the allowance would make stiffness validation expand the travel twice.
          overtravel: 0,
          acceleration: limits.acceleration,
          jerk: limits.jerk,
          rackingTolerance: limits.rackingTolerance,
          assumptions: limits.assumptions,
          detents: limits.detents,
          rest: limits.rest
        };
        ({
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: newLimits,
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        }:materia.assembly.AssemblyDefinition.KinematicJoint);
      }
    }];
    final definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: baseDefinition.schemaVersion,
      id: baseDefinition.id,
      lengthUnit: baseDefinition.lengthUnit,
      definitions: baseDefinition.definitions,
      occurrences: baseDefinition.occurrences,
      joints: updatedJoints,
      couplings: baseDefinition.couplings,
      assemblies: baseDefinition.assemblies,
      exposedConnectors: baseDefinition.exposedConnectors,
      mates: baseDefinition.mates,
      actuators: baseDefinition.actuators,
      encoders: baseDefinition.encoders,
      elasticNetworks: baseDefinition.elasticNetworks,
      sensors: baseDefinition.sensors,
      switches: baseDefinition.switches
    };
    final state = AssemblyState(definition);
    // Include the interior pose that blocked physical homing, and both guide ends.
    for (x in [-router.axisOvertravel("x"), 0.0, 36.4, 150.0, 300.0, 300.0 + router.axisOvertravel("x")]) {
      for (z in [
        -80.0 - router.axisOvertravel("z"),
        -80.0,
        0.0,
        router.axisOvertravel("z")
      ]) {
        checkClear(router,
          state,
          [x, 150.0, z],
          ["xPlate", "zPlate", "blockZLeft", "blockZRight", "spindleClamp", "spindle", "tool", "homeTriggerZ"],
          ["homeX", "homeXMount"]);
        checkClear(router, state, [x, 150.0, z], ["homeTriggerX"], ["beamUpper", "railXUpper"]);
      }
    }
  }

  /** `checkClearWith` for this run's members; only for use while `run` is in progress. */
  public static function checkClear(router:CncRouterFixture,
      state:AssemblyState,
      at:Array<Float>,
      moving:Array<String>,
      others:Array<String>):Void {
    final parts = clearance;
    if (parts == null) throw "CncRouterChecks.withGeometry is not active";
    checkClearWith(parts,
      router,
      state,
      at,
      moving,
      others);
  }

  /**
   * Throws unless no member of `moving` intersects a member of `others` at machine position `at`. The members are posed
   * through `parts`, which the caller owns (see `PosedParts.scope`) and may reuse across calls.
   */
  public static function checkClearWith(parts:PosedParts,
      router:CncRouterFixture,
      state:AssemblyState,
      at:Array<Float>,
      moving:Array<String>,
      others:Array<String>):Void {
    moveTo(state, at);
    parts.checkClear(router,
      state,
      "CNC router",
      moving,
      others,
      (a, b, volume) -> '$a collides with $b at machine ${at.join(", ")}: ${Math.round(volume)} mm³');
  }

  static function moveTo(state:AssemblyState, at:Array<Float>):Void {
    state.setJoint("x", at[0]);
    state.setJoint("y", at[1]);
    state.setJoint("z", at[2]);
    state.forwardKinematics();
  }

  static function overlap(router:CncRouterFixture, state:AssemblyState, at:Array<Float>, a:String, b:String):Float {
    final parts = clearance;
    if (parts == null) throw "CncRouterChecks.withGeometry is not active";
    moveTo(state, at);
    return parts.volume(router, state, "CNC router", a, b);
  }
}
