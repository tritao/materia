import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.PosedParts;
import materia.machine.motion.LinearRail;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.testing.CoreXyPrinterFixture;
import materia.machine.testing.CoreXyPrinterPreviewFixture;
import materia.project.SceneArtifact;

/** A pulley's coefficients on x and y: it turns `x * x + y * y` pitch radii per millimetre. */
class PrinterPulleyTerm {

  public function new(public final id:String, public final x:Int, public final y:Int) {}
}

/** Geometry builds, the axes put the nozzle where machine coordinates say, belts, screws and gears agree, and nothing collides. */
class CoreXyPrinterChecks {
  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (!(Math.abs(actual - expected) <= tolerance)) throw '$message: expected $expected, got $actual';
  }

  /** Each pulley's angle per millimetre of x and of y, in pitch radii. */
  static final TERMS:Array<PrinterPulleyTerm> = [
    PrinterPulleyTerm("pulleyA", 1, -1),
    PrinterPulleyTerm("idlerAFront", 1, -1),
    PrinterPulleyTerm("idlerARear", 1, -1),
    PrinterPulleyTerm("pulleyB", 1, 1),
    PrinterPulleyTerm("idlerBFront", 1, 1),
    PrinterPulleyTerm("idlerBRear", 1, 1),
    PrinterPulleyTerm("idlerAStart", 1, 0),
    PrinterPulleyTerm("idlerAEnd", -1, 0),
    PrinterPulleyTerm("idlerBStart", 1, 0),
    PrinterPulleyTerm("idlerBEnd", -1, 0)
  ];

  public static function run():Void {
    PosedParts.scope(posed -> {
      clearance = posed;
      try runChecks() catch (error:Exception) {
        clearance = null;
        throw error;
      }
      clearance = null;
    });
  }

  /** The members posed by this run, with their geometry built once each; closed when the run ends. */
  static var clearance:Null<PosedParts> = null;

  /** `joint` with its lower travel limit at `lower`. */
  static function withLower(joint:materia.assembly.AssemblyDefinition.KinematicJoint,
      lower:Float):materia.assembly.AssemblyDefinition.KinematicJoint {
    final limits = joint.limits;
    return {
      id: joint.id,
      type: joint.type,
      role: joint.role,
      parent: joint.parent,
      parentConnector: joint.parentConnector,
      child: joint.child,
      childConnector: joint.childConnector,
      axis: joint.axis,
      limits: {
        lower: lower,
        upper: limits.upper,
        velocity: limits.velocity,
        effort: limits.effort,
        overtravel: limits.overtravel,
        acceleration: limits.acceleration,
        jerk: limits.jerk,
        rackingTolerance: limits.rackingTolerance,
        assumptions: limits.assumptions,
        detents: limits.detents,
        rest: limits.rest
      },
      defaultValue: joint.defaultValue,
      closureTolerance: joint.closureTolerance,
      driven: joint.driven,
      includePath: joint.includePath,
      passive: joint.passive,
      stop: joint.stop,
      biasForce: joint.biasForce
    };
  }

  static function runChecks():Void {
    final scene = SceneArtifact.decode(CoreXyPrinterPreviewFixture.printer());
    final definition = scene.assemblyDefinition;
    final printer = CoreXyPrinterFixture();
    if (definition == null || definition.occurrences.length
      != printer.components().length) {
      throw "CoreXY printer preview has the wrong number of occurrences";
    }
    for (part in scene.parts) {
      if (part.volume == null
        || part.volume <= 0 || part.inertia == null) {
        throw 'CoreXY printer part "${part.id}" has no mass properties';
      }
    }
    final prismatic = [for (joint in definition.joints) if ('${joint.type}' == "prismatic") joint.id];
    std.Comparison.sort(prismatic);
    if (prismatic.join(",") != "x,y,z") throw 'CoreXY printer should have prismatic joints x, y, z, got $prismatic';
    final turning = [for (joint in definition.joints) if ('${joint.type}' == "continuous") joint.id];
    std.Comparison.sort(turning);
    final expected = [for (term in TERMS) term.id + "-turn"].concat([
      "e",
      "motorE-turn",
      "screwZFront-turn",
      "screwZRearLeft-turn",
      "screwZRearRight-turn"
    ]);
    std.Comparison.sort(expected);
    if (turning.join(",") != expected.join(","))
      throw 'CoreXY printer turning joints should be ${expected.join(",")}, got ${turning.join(",")}';
    final motors = [for (entry in printer.components()) if ((entry.component is NemaStepper)) entry.id];
    std.Comparison.sort(motors);
    if (motors.join(",")
      != "motorA,motorB,motorE,motorZFront,motorZRearLeft,motorZRearRight") {
      throw 'CoreXY printer should have six steppers, got $motors';
    }

    // Every pulley follows its belt: one coupling per axis it sees, of the pulley's pitch radius.
    final radius = printer.pulleyRadius;
    final couplings = definition.couplings;
    if (couplings == null) throw "CoreXY printer has no couplings";
    var beltCouplings = 0;
    for (term in TERMS) beltCouplings += (term.x != 0 ? 1 : 0) + (term.y != 0 ? 1 : 0);
    final screwCouplings = 3;
    final gearCouplings = 1;
    if (couplings.length != beltCouplings + screwCouplings
      + gearCouplings) {
      throw 'CoreXY printer should have ${beltCouplings + screwCouplings + gearCouplings} couplings, got ${couplings.length}';
    }
    final leaders = Map<String, Int>();
    for (coupling in couplings) {
      leaders.set(coupling.target,
        (leaders.exists(coupling.target) ? leaders.get(coupling.target) : 0) + 1);
    }
    for (term in TERMS) {
      final count = leaders.get(term.id + "-turn");
      final wanted = (term.x != 0 ? 1 : 0) + (term.y != 0 ? 1 : 0);
      if (count != wanted) throw '${term.id} should follow $wanted axes, got $count';
    }
    for (coupling in couplings) {
      final drive = printer.transmissionFor(coupling.id);
      if (drive == null) throw 'coupling ${coupling.id} has no transmission';
      switch drive.source {
        case TimingBelt(_, _), BeltIdler(_, _):
          near(Math.abs(coupling.ratio), 1 / radius, '${coupling.id} turns one pitch radius per radian', 1e-12);
          // The belts state their damping, and it rides on the coupling a belt's stiffness does (a carriage rings on it).
          if (drive.source is TimingBelt(_, _)) {
            if (coupling.dampingRatio == null) throw '${coupling.id} carries no damping ratio from its belt';
            near(coupling.dampingRatio,
              CoreXyPrinterFixture.SHAPER_DAMPING,
              '${coupling.id} carries its belt\'s damping ratio',
              1e-12);
          }
        case LeadScrew(_, _):
          near(Math.abs(coupling.ratio),
            2 * Math.PI / 8,
            '${coupling.id}: a T8 screw turns 2 pi per 8 mm of bed travel',
            1e-12);
        case GearMesh(_, _):
          near(coupling.ratio, -3, "the extruder gears turn the motor three times as far as the hobbed gear", 1e-12);
        default:
          throw 'unexpected transmission for ${coupling.id}';
      }
    }
    // The three screws all follow z; the extruder's hobbed gear turns the motor, so `e` leads.
    for (id in ["screwZFront", "screwZRearLeft", "screwZRearRight"]) {
      final found = [for (coupling in couplings) if (coupling.target == id + "-turn") coupling];
      if (found.length != 1 || found[0].source != "z") throw '$id should follow z alone';
    }
    final gear = [for (coupling in couplings) if (coupling.target == "motorE-turn") coupling];
    if (gear.length != 1 || gear[0].source != "e") throw "the extruder motor should follow the hobbed gear's joint e";
    near(printer.extruder.rotationPerMillimetre() * 1.0,
      2 / 7.3,
      "the hobbed gear turns 2 / hob diameter radians per millimetre of filament",
      1e-12);

    // The switches: X and Y at the low ends, Z at the bottom, with Z first.
    final homes = definition.switches ?? [];
    final byJoint = Map<String, materia.assembly.AssemblyDefinition.AssemblySwitch>();
    for (contact in homes) byJoint.set(contact.joint, contact);
    function contactOn(joint:String):materia.assembly.AssemblyDefinition.AssemblySwitch {
      final contact = byJoint.get(joint);
      if (contact == null) throw 'the printer has no home switch on $joint';
      return contact;
    }
    if (homes.length != 3 || contactOn("x").side != -1 || contactOn("y").side != -1
      || contactOn("z").side != 1) {
      throw "the printer homes X and Y at their low ends and Z at the bottom";
    }
    final after = function(joint:String):String {
      final list = contactOn(joint).homeAfter;
      return list == null ? "" : list.join(",");
    };
    if (after("z") != ""
      || after("x") != "z" || after("y") != "z") {
      throw "Z homes first; X and Y wait for the bed to be down";
    }

    // The nozzle goes where machine coordinates say, and the bed where z says.
    final model = AssemblyModel("mm");
    printer.addTo(model, "");
    final state = AssemblyState(model.definition(CoreXyPrinterPreviewFixture.ASSEMBLY_ID));
    final frame = ["sideBottomLeft", "railYRight", "basePlate", "motorZFront", "crossTopFront"];
    final framePoses = [for (id in frame) state.worldPose(id)];
    for (at in [[110.0, 110, 10], [0.0, 0, 0], [220.0, 220, 220], [0.0, 220, 100], [220.0, 0, 5], [37.5, 112, 12.5]]) {
      state.setJoint("x", at[0]);
      state.setJoint("y", at[1]);
      state.setJoint("z", at[2]);
      state.forwardKinematics();
      final label = 'at machine ${at.join(", ")}';
      final tip = state.worldConnector("nozzle", "tip");
      near(tip.x, CoreXyPrinterFixture.MACHINE_ZERO_X + at[0], '$label: nozzle x');
      near(tip.y, CoreXyPrinterFixture.MACHINE_ZERO_Y + at[1], '$label: nozzle y');
      near(tip.z, CoreXyPrinterFixture.NOZZLE_Z, '$label: nozzle height');
      final surface = state.worldConnector("bed", "surface");
      near(surface.x, 0, '$label: the bed does not move in x');
      near(surface.y, 0, '$label: the bed does not move in y');
      near(surface.z, CoreXyPrinterFixture.NOZZLE_Z - at[2], '$label: the bed is z below the nozzle tip');
      for (i in 0...frame.length) {
        final pose = state.worldPose(frame[i]);
        final start = framePoses[i];
        near(pose.x + pose.y + pose.z, start.x + start.y + start.z, '${frame[i]} stays put', 1e-9);
      }
      checkBlocksOnRails(printer, state);
      for (term in TERMS) {
        near(state.joint(term.id + "-turn"),
          (term.x * at[0] + term.y * at[1]) / radius,
          '$label: ${term.id}',
          1e-9);
      }
      near(state.joint("pulleyA-turn"), (at[0] - at[1]) / radius, '$label: motor A', 1e-9);
      near(state.joint("pulleyB-turn"), (at[0] + at[1]) / radius, '$label: motor B', 1e-9);
      for (id in ["screwZFront", "screwZRearLeft", "screwZRearRight"]) {
        near(Math.abs(state.joint(id + "-turn")),
          2 * Math.PI / 8 * at[2],
          '$label: $id turns with the bed',
          1e-9);
      }
    }
    // Clearances: the gantry and the carriage clear the frame, the motors and the pulleys at the corners of travel;
    // the bed clears the frame, the motors and the screws' hardware at both ends of its travel, and the nozzle meets it only at z = 0.
    final gantry = [
      "blockYLeft",
      "blockYRight",
      "bracketLeft",
      "bracketRight",
      "crossbar",
      "railX",
      "idlerAStartPin",
      "idlerAEndPin",
      "idlerBStartPin",
      "idlerBEndPin",
      "idlerAStart",
      "idlerAEnd",
      "idlerBStart",
      "idlerBEnd",
      "homeTriggerY",
      "homeXMount",
      "homeX"
    ];
    final carriage = [
      "blockX",
      "carriagePlate",
      "clamp",
      "toolheadMount",
      "hotend",
      "nozzle",
      "cartridge",
      "thermistor",
      "hotendFan",
      "partBlower",
      "extruderMountPlate",
      "extruder",
      "motorE",
      "extruderGear",
      "extruderPinion",
      "probeMount",
      "probe",
      "homeTriggerX"
    ];
    final fixed = [
      "sideTopLeft",
      "sideTopRight",
      "crossTopFront",
      "crossTopRear",
      "postLeftFront",
      "postRightFront",
      "postLeftRear",
      "postRightRear",
      "railYLeft",
      "railYRight",
      "motorA",
      "motorB",
      "motorPlateA",
      "motorPlateB",
      "pulleyA",
      "pulleyB",
      "idlerAFront",
      "idlerARear",
      "idlerBFront",
      "idlerBRear",
      "idlerAFrontPin",
      "idlerARearPin",
      "idlerBFrontPin",
      "idlerBRearPin",
      "homeYMount",
      "homeY"
    ];
    for (at in [[0.0, 0, 0], [220.0, 0, 0], [0.0, 220, 0], [220.0, 220, 0], [110.0, 110, 0]]) {
      checkClear(printer, state, at, gantry.concat(carriage), fixed);
      checkClear(printer,
        state,
        at,
        carriage,
        gantry.filter(id -> id != "railX" && id != "homeTriggerY" && id != "homeXMount" && id != "homeX"));
    }
    // The toolhead meets the bed only at z = 0, and the bed's carrier clears the base, the motors and their couplings at both ends.
    final bedParts = ["bed", "bedSupport", "carrier", "wingLeft", "wingRight", "bedThermistor", "homeTriggerZ"];
    final toolhead = carriage.filter(id -> id != "homeTriggerX");
    for (at in [[0.0, 0, 0], [220.0, 220, 0], [110.0, 110, 0], [0.0, 220, 0], [220.0, 0, 0]]) {
      checkClear(printer,
        state,
        at,
        toolhead,
        bedParts);
    }
    final below = [
      "basePlate",
      "motorZFront",
      "motorZRearLeft",
      "motorZRearRight",
      "screwZFrontCoupling",
      "screwZRearLeftCoupling",
      "screwZRearRightCoupling",
      "powerSupply",
      "thermistorInput",
      "motorADriver",
      "homeZ",
      "homeZMount",
      "postLeftFront",
      "postRightFront",
      "postLeftRear",
      "postRightRear",
      "sideBottomLeft",
      "sideBottomRight",
      "crossBottomFront",
      "crossBottomRear"
    ];
    checkClear(printer,
      state,
      [110.0, 110, 10],
      ["thermistorInput"],
      [
        "basePlate",
        "powerSupply",
        "motorADriver",
        "motorBDriver",
        "motorEDriver",
        "motorZFrontDriver",
        "motorZRearLeftDriver",
        "motorZRearRightDriver"
      ]);
    for (z in [0.0, 100, 220]) {
      checkClear(printer, state, [110.0, 110, z], bedParts.filter(id -> id != "homeTriggerZ"), below);
      checkClear(printer,
        state,
        [110.0, 110, z],
        ["blockZLeft", "blockZRight"],
        ["postLeftRear", "postRightRear", "crossTopRear", "crossBottomRear"]);
    }
    checkClear(printer, state, [110.0, 110, 220], ["homeTriggerZ"], ["basePlate", "motorZFront", "powerSupply"]);
    // The check has teeth: three millimetres further and the nozzle is in the bed.
    final widened = printer.definition();
    for (i in 0...widened.joints.length) {
      final joint = widened.joints[i];
      final lower = joint.limits.lower;
      if (joint.id == "z" && lower != null) widened.joints[i] = withLower(joint, lower - 5);
    }
    final beyond = AssemblyState(widened);
    beyond.setJoint("x", 110);
    beyond.setJoint("y", 110);
    beyond.setJoint("z", -3);
    beyond.forwardKinematics();
    final active = clearance;
    if (active == null) throw "PosedParts scope is not initialized";
    if (!(active.volume(printer,
      beyond, "CoreXY printer", "nozzle", "bed") > 1)) {
      throw "the nozzle should meet the bed when z goes below zero";
    }
    // The gear pair meshes at its pitch circles' distance.
    moveTo(state, [110.0, 110, 10]);
    final gearPose = state.worldPose("extruderGear");
    final pinionPose = state.worldPose("extruderPinion");
    near(Math.sqrt(Math.pow(gearPose.x - pinionPose.x, 2) + Math.pow(gearPose.y - pinionPose.y,
      2) + Math.pow(gearPose.z - pinionPose.z,
      2)),
      (printer.pinion.pitchDiameter + printer.bigGear.pitchDiameter) / 2,
      "the extruder gears sit at their pitch circles' distance",
      1e-9);
    // At the joints' zero the belts are clamped by the carriage's pad on exactly their one strand, and clear of the rest.
    final clamp = 24.0 * 1.38 * CoreXyPrinterFixture.BELT_WIDTH;
    for (letter in ["A", "B"]) {
      near(overlap(printer, state, [0, 0, 10], "belt" + letter, "clamp"),
        clamp,
        'the clamp holds belt $letter\'s one strand',
        0.5);
      // The belt wraps its own pulleys; everything else it must clear.
      for (other in gantry.concat(carriage).concat(fixed)) {
        final wrapped = other.startsWith("pulley") || (other.startsWith("idler") && !other.contains("Pin"));
        if (other != "clamp" && !wrapped && overlap(printer,
          state, [0, 0, 10], "belt" + letter, other) > 1e-3) {
          throw 'belt $letter runs through $other';
        }
      }
    }
    println('corexy printer: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${printer.billOfMaterials().lines().length} BOM lines, ${printer.massProperties().mass.roundTo(1)} kg');
  }

  /** No member of `moving` intersects a member of `others` at machine position `at` (x, y, z). */
  static function checkClear(printer:CoreXyPrinterFixture,
      state:AssemblyState,
      at:Array<Float>,
      moving:Array<String>,
      others:Array<String>):Void {
    moveTo(state, at);
    final active = clearance;
    if (active == null) throw "PosedParts scope is not initialized";
    active.checkClear(printer,
      state,
      "CoreXY printer",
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

  static function overlap(printer:CoreXyPrinterFixture, state:AssemblyState, at:Array<Float>, a:String,
      b:String):Float {
    moveTo(state, at);
    final active = clearance;
    if (active == null) throw "PosedParts scope is not initialized";
    return active.volume(printer, state, "CoreXY printer", a, b);
  }

  /** Every rail block stays within its rail's usable length. */
  static function checkBlocksOnRails(printer:CoreXyPrinterFixture, state:AssemblyState):Void {
    for (pair in [
      ["railYLeft", "blockYLeft"],
      ["railYRight", "blockYRight"],
      ["railX", "blockX"],
      ["railZLeft", "blockZLeft"],
      ["railZRight", "blockZRight"]
    ]) {
      final local = AssemblyFrames.compose(AssemblyFrames.inverse(state.worldPose(pair[0])), state.worldPose(pair[1]));
      final rail = [for (entry in printer.components()) if (entry.id == pair[0]) cast(entry.component, LinearRail)][0];
      final reach = rail.spec.railEndMargin + rail.spec.blockLength / 2;
      near(local.x, 0, '${pair[1]} centred on ${pair[0]}', 1e-6);
      near(local.y, 0, '${pair[1]} seated on ${pair[0]}', 1e-6);
      if (!(local.z >= reach - 1e-6 && local.z
        <= rail.length - reach + 1e-6)) {
        throw '${pair[1]} runs off ${pair[0]}: ${local.z} of ${rail.length} mm';
      }
    }
  }
}
