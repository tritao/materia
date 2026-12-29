import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.structural.FrameAnalysis;
import materia.machine.structural.FrameAnalysis.NodeLoad;
import materia.machine.structural.FrameAssembly.StructuralProfile;
import materia.machine.structural.RectTube;
import materia.machine.structural.Sections;
import materia.machine.testing.FoamCutterFixture;
import materia.machine.testing.FoamCutterFixture.FrameFamily;
import materia.machine.testing.FoamCutterHeatingFixture;
import materia.machine.testing.FoamCutterJobsFixture;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.project.SceneArtifact;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.path.HeatSetpoint;

/** What `FoamCutterChecks.frameStudy` found: the cut's worst movement under the wires' pull and its parts, mm, and the column's first mode. */
typedef FrameStudy = {
  var cut:Float;
  var across:Float;
  var along:Float;
  var slope:Float;
  var worstX:Float;
  var firstMode:Float;
  var carried:Float;
}

/**
 * The cutter is put together (`AssemblyIntegrity`: every part held by what it is mounted on, nothing interpenetrating,
 * nothing colliding through travel, every drive agreeing with its parts), its welds are real seams, its axes put the wire
 * where the joints say, and its wire, spring and supply agree with each other.
 */
class FoamCutterChecks {
  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (!(Math.abs(actual - expected) <= tolerance))
      throw '$message: expected $expected, got $actual';
  }

  /** Every live part of `cutter` (its combs and the springs its wires tie to), each kept apart from the frame. */
  static function liveApart(cutter:FoamCutterFixture):Array<{live:String, ground:String}> {
    final live = [
      for (entry in cutter.components())
        if (entry.id.startsWith("comb") || entry.id.startsWith("springSlot")) entry.id
    ];
    if (live.length != 2 + cutter.wireSlots.length) throw 'Foam cutter live parts: $live';
    return [for (id in live) {live: id, ground: "frame"}];
  }

  public static function run():Void {
    final scene = SceneArtifact.decode(FoamCutterJobsFixture.cutter());
    final definition = scene.assemblyDefinition;
    final cutter = FoamCutterFixture();
    if (definition == null || definition.occurrences.length != cutter.components().length)
      throw "Foam cutter preview has the wrong number of occurrences";
    for (part in scene.parts) {
      if (part.volume == null || part.volume <= 0 || part.inertia == null)
        throw 'Foam cutter part "${part.id}" has no mass properties';
    }
    // The axes are the prismatic joints nothing drives from another; the cable chains' folds follow their carriages at
    // one half.
    final followers = Map<String, materia.assembly.AssemblyDefinition.AssemblyJointCoupling>();
    if (definition.couplings != null) {
      for (coupling in definition.couplings) followers.set(coupling.target, coupling);
    }
    final prismatic = [
      for (joint in definition.joints)
        if (joint.type == AssemblyJointType.Prismatic && !followers.exists(joint.id)) joint.id
    ];
    if (prismatic.join(",") != "x,y,u,v")
      throw 'Foam cutter should have prismatic axes x, y, u, v, got $prismatic';
    for (entry in [
      {fold: "chainLeftFoldTravel", axis: "x"},
      {fold: "chainRightFoldTravel", axis: "u"},
      {fold: "chainLeftUpFoldTravel", axis: "y"},
      {fold: "chainRightUpFoldTravel", axis: "v"}
    ]) {
      final coupling = followers.get(entry.fold);
      if (coupling == null || coupling.source != entry.axis || Math.abs(coupling.ratio - 0.5) > 1e-12)
        throw 'Cable chain fold ${entry.fold} should follow ${entry.axis} at one half';
    }
    final motors = [
      for (entry in cutter.components())
        if ((entry.component is materia.machine.motion.NemaStepper)) entry.id
    ];
    if (motors.join(",") != "motorLeftX,motorLeftV,motorRightX,motorRightV")
      throw 'Foam cutter should have a motor per axis, got $motors';
    if (!cutter.hasMember("emergencyStop") || !(cutter.component("emergencyStop") is materia.machine.hmi.EmergencyStop))
      throw "Foam cutter should mount a physical HMI emergency stop";
    // Mach3 wiring: at each axis's home end one switch is home and limit, at the far end a limit (X and U home at the
    // start of travel, Y and V at the top).
    final switches = definition.switches ?? [];
    for (axis in ["x", "y", "u", "v"]) {
      final homeSide = axis == "x" || axis == "u" ? -1 : 1;
      final homes = [for (contact in switches) if (contact.joint == axis && contact.role == "home") contact];
      final limits = [for (contact in switches) if (contact.joint == axis && contact.role == "limit") contact];
      if (homes.length != 1 || homes[0].side != homeSide || homes[0].limitOnceReferenced != true)
        throw 'Foam cutter axis $axis should home at its ${homeSide < 0 ? "start" : "top"} on a switch that is its limit too';
      if (limits.length != 1 || limits[0].side != -homeSide)
        throw 'Foam cutter axis $axis should have one limit switch at its far end';
    }

    // Put together: support from the floor, no interference at rest or through sampled travel, drives that agree.
    // The combs and the springs the wires tie to carry the wires' current: no chain of touching metal may join them to
    // the frame.
    final integrity = AssemblyIntegrity.check(cutter, {floorZ: 0, electricallyApart: liveApart(cutter)});
    integrity.require();
    materia.machine.welding.Weldment.requireStructuralJoints(cutter.structuralFrame());

    final model = AssemblyModel("mm");
    cutter.addTo(model, "");
    final state = AssemblyState(model.definition(FoamCutterJobsFixture.ASSEMBLY_ID));
    final pinionRatio = 2 / (FoamCutterFixture.RACK_MODULE * FoamCutterFixture.PINION_TEETH);
    final screwRatio = 2 * Math.PI / materia.machine.motion.BallScrew.race().lead;
    // The slits follow the joints exactly, each side on its own, and the drives turn with them.
    for (at in [[0.0, 0, 0, 0], [2000.0, 1200, 2000, 1200], [700.0, 250, 1300, 900], [1500.0, 1000, 200, 40]]) {
      setAxes(state, at);
      final label = 'axes at ${at.join(", ")}';
      for (sign in [-1, 1]) {
        final name = sign < 0 ? "Left" : "Right";
        final along = at[sign < 0 ? 0 : 2];
        final up = at[sign < 0 ? 1 : 3];
        final notch = state.worldConnector('comb$name', "slot0");
        final expected = cutter.notchAt(sign, 0, along, up);
        near(notch.x, expected.x, '$label: $name slit along the machine', 1e-6);
        near(notch.y, expected.y, '$label: $name slit across the machine (its wire plane)', 1e-6);
        near(notch.z, expected.z, '$label: $name slit height', 1e-6);
        near(Math.abs(state.joint('pinion$name-turn')), along * pinionRatio,
          '$label: $name pinion rolls along its rack',
          1e-9);
        near(Math.abs(state.joint('screw${name}V-turn')), up * screwRatio, '$label: $name screw turns with the slide',
          1e-6);
      }
    }
    // Slot 0's wire lies on the table at y = 0, and the wire planes are the wire's span apart and clear of the table.
    setAxes(state, [0.0, 0, 0, 0]);
    near(state.worldConnector("combLeft", "slot0").z, FoamCutterFixture.TABLE_TOP, "slot 0 lies on the table at y = 0",
      1e-9);
    near(state.worldConnector("combRight", "slot0").y - state.worldConnector("combLeft", "slot0").y,
      2 * cutter.wirePlaneY, "the wire planes are a span apart", 1e-9);
    if (!(cutter.wirePlaneY > FoamCutterFixture.TABLE_WIDTH / 2 + 50))
      throw "The wire planes must clear the table's sides";

    // The wire, its spring and its supply agree with each other.
    final wire = cutter.wires[0];
    near(wire.length, 2 * cutter.wirePlaneY, "the wire is cut to the span between the planes", 1e-9);
    final spring = cutter.spring;
    if (!(spring.tension(spring.spec.maxExtension) < wire.breakingLoad() / 2))
      throw "The spring's full pull must stay under half the wire's breaking load";
    final hot = wire.thermalElongation(FoamCutterFixture.WORKING_CELSIUS);
    if (!(hot < spring.spec.maxExtension)) throw "The spring must take up the wire's growth when hot";
    final supply = cutter.wireSupply();
    final watts = 30 * wire.length / 1000;
    final one = supply.setting(watts, wire.resistance(), 1);
    final six = supply.setting(watts, wire.resistance(), 6);
    final heating = FoamCutterHeatingFixture.plant(cutter);
    near(heating.wires[0].resistance, wire.resistance(20), "wire heat resistance comes from the actual wire", 1e-12);
    near(heating.wires[0].capacity, wire.mass() * wire.spec.specificHeat, "wire heat capacity comes from its material",
      1e-12);
    near(FoamCutterHeatingFixture.binding(cutter).command(HeatSetpoint.Power(watts)),
      Math.sqrt(watts * wire.resistance(FoamCutterFixture.WORKING_CELSIUS)), "heat binding uses nominal hot resistance",
      1e-9);
    // The wire kinematics come from the machine: its guides are the notches, the straight wire at working heat hangs on
    // the springs' initial tension and pulls the installed stretch's more when cold, and a taper past the stroke is
    // refused, naming the spring.
    final kinematics = cutter.wireKinematics(cutter.wireSlots[0], FoamCutterFixture.WORKING_CELSIUS, -500, 500);
    final q = [0.8, 0.3, 0.8, 0.3];
    final guides = kinematics.guides(q);
    final leftNotch = cutter.notchAt(-1, cutter.wireSlots[0], 800, 300);
    final rightNotch = cutter.notchAt(1, cutter.wireSlots[0], 800, 300);
    for (i in 0...3) {
      near(guides.left[i] * 1000, [leftNotch.x, leftNotch.y, leftNotch.z][i], "the left guide is the left notch", 1e-9);
      near(guides.right[i] * 1000, [rightNotch.x, rightNotch.y, rightNotch.z][i], "the right guide is the right notch",
        1e-9);
    }
    near(kinematics.springExtension(q), 0, "a straight wire at working heat hangs on the springs' initial tension",
      1e-12);
    final cold = cutter.wireKinematics(cutter.wireSlots[0], 20, -500, 500);
    near(cold.springExtension(q) * 1000, hot, "cold, the springs keep the stretch they were installed with", 1e-9);
    final tapered = kinematics.forward([0.3, 0.1, 1.7, 0.9]);
    if (kinematics.solvePose(tapered, q, materia.motion.kinematics.IkTolerance(1e-9, 1e-9)) != null)
      throw "A taper past the spring's stroke must be refused";
    // The block's stop stands outside everywhere the wire goes (it reaches down to the table across its width), and the
    // table names the stock origin at the stop's corner.
    final stop = cutter.memberBounds("blockStop");
    if (!(stop.max[0] <= FoamCutterFixture.X_ZERO - FoamCutterFixture.STOP_CLEARANCE + 1e-9))
      throw 'The block stop reaches x = ${stop.max[0]}, into the wire\'s travel from ${FoamCutterFixture.X_ZERO}';
    final origin = cutter.component("table").connector("stockOrigin").frame;
    if (Math.abs(origin.z - FoamCutterFixture.TABLE_THICKNESS) > 1e-9) throw "The stock origin lies on the table's top";
    // The wire's power: every service connected and supplied; mains reaches the transformer only through the regulator,
    // the contactor and the isolator; the contactor's coil is held through the emergency stop by the controller's
    // enable; the switchgear carries the transformer's full mains draw and each comb's cable six wires' current.
    cutter.check().throwIfErrors();
    final mains = cutter.upstreamChain("wireSupply", "mains").join(" ");
    for (step in ["regulator/load", "contactor/load", "isolator/load"]) {
      if (!mains.contains(step))
        throw 'The transformer\'s mains must come through $step: $mains';
    }
    final regulator = mains.find("regulator/");
    final contactor = mains.find("contactor/");
    final isolator = mains.find("isolator/");
    if (regulator == null || contactor == null || isolator == null || contactor.isBefore(regulator)
      || isolator.isBefore(contactor)) {
      throw 'The mains runs isolator, contactor, regulator to the transformer: $mains';
    }
    final coil = cutter.upstreamChain("contactor", "control");
    if (!coil.join(" ").contains("emergencyStopBox/out") || coil[coil.length - 1] != "controller/output1")
      throw 'The contactor\'s coil must be held through the emergency stop by the controller\'s enable: $coil';
    final mainsAmps = supply.spec.maxVolts * supply.spec.ratedCurrent / supply.spec.mainsVolts;
    for (id in ["isolator", "contactor", "regulator"]) {
      final device = cutter.component(id) as? materia.machine.control.power.PowerSwitch
        ?? throw '$id is not a power switch';
      if (device.ratedCurrent < mainsAmps)
        throw '$id is rated ${device.ratedCurrent} A, under the transformer\'s $mainsAmps A';
    }
    if (cutter.wireCables.length != 2) throw "Each comb needs its cable from the transformer";
    for (cable in cutter.wireCables) {
      if (cable.ratedCurrent() < six.amps)
        throw 'A comb cable is rated ${cable.ratedCurrent()} A, under six wires\' ${six.amps} A';
    }
    final multi = FoamCutterFixture([0, 5, 10, 15, 20, 25]);
    AssemblyIntegrity.check(multi, {floorZ: 0, sweepStates: [], electricallyApart: liveApart(multi)}).require();
    // Both CAD-owned hot-wire job entrypoints compile, post, and pass wire-cutting scene validation.
    for (entry in [
      {name: "star", bytes: FoamCutterJobsFixture.star()},
      {name: "wing", bytes: FoamCutterJobsFixture.wing()}
    ]) {
      final decoded = SceneArtifact.decode(entry.bytes);
      final job = WireCuttingArtifact.wireCutting(decoded.extensions);
      if (job == null) throw 'Foam cutter ${entry.name} preview has no wire-cutting job';
      WireCuttingArtifact.validate(decoded);
    }
    // The frame by numbers: within budget as built, and a deliberately undersized column fails naming its bend.
    final study = frameStudy(cutter);
    requireFrameBudgets(study);
    final undersized = frameStudy(cutter, RectTube(40, 40, 2));
    var refused = "";
    try requireFrameBudgets(undersized) catch (error:Exception) refused = '$error';
    if (!refused.contains("column"))
      throw 'A 40 x 40 x 2 column must fail the frame budgets, naming the column: $refused';
    // The aluminium extrusion frame: put together and joined like the steel one, and measured the same way.
    final extrusion = FoamCutterFixture(null, BoltedAluminium);
    AssemblyIntegrity.check(extrusion, {floorZ: 0, sweepStates: [], electricallyApart: liveApart(extrusion)}).require();
    materia.machine.welding.Weldment.requireStructuralJoints(extrusion.structuralFrame());
    // By the numbers it misses the budget: its open sections twist under the columns' moment. The generic profiles have
    // solid cores, stiffer than real extrusions', so a real frame of these sizes would miss it by more; the welded steel
    // frame is the one chosen.
    final extrusionStudy = frameStudy(extrusion);
    var rejected = "";
    try requireFrameBudgets(extrusionStudy) catch (error:Exception) rejected = '$error';
    if (!rejected.contains("moves the cut"))
      throw 'The extrusion frame of the steel one\'s sizes should miss the cut budget: $rejected';
    final mass = cutter.massProperties().mass;
    println('foam cutter: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${cutter.billOfMaterials().lines().length} BOM lines, ${Math.round(mass)} kg, ${integrity.statesChecked} states swept, '
      + 'wire span ${wire.length.roundTo(1)} mm, ${wire.resistance().roundTo(1)} ohm, ${Math.round(watts)} W at '
      + '${one.volts.roundTo(1)} V (${one.amps.roundTo(2)} A one wire, ${six.amps.roundTo(1)} A six), '
      + 'hot growth ${hot.roundTo(1)} mm, spring ${spring.spec.preload}-${spring.tension(spring.spec.maxExtension)} N, '
      + 'wire breaks at ${Math.round(wire.breakingLoad())} N; frame: cut moves ${study.cut.roundTo(3)} mm (guide '
      + '${study.along.roundTo(3)} mm along the wire at slope ${study.slope.roundTo(2)}), column mode '
      + '${study.firstMode.roundTo(1)} Hz carrying ${study.carried.roundTo(1)} kg; extrusion frame: cut moves '
      + '${extrusionStudy.cut.roundTo(3)} mm (guide ${extrusionStudy.along.roundTo(3)} mm along), '
      + '${Math.round(extrusion.massProperties().mass)} kg');
  }

  /**
   * The frame by numbers. The wires' pull (six wires at their cold tension, their resultant at their mean
   * height with the slides at the top of travel) bends each column, a cantilever from its carriage, and reaches the base
   * through the carriage as a force and the column's moment, which twists the beam. That moves each wire guide: along the
   * wire it does not move the cut, except on a tapered wire, where a guide's plane that moves `d` shifts the line by `d`
   * times the wire's slope; across the wire it moves the cut one for one. So the cut error is the guide's movement across
   * the wire plus its movement along it times the steepest slope the springs allow, worst along the travel. The column
   * with everything its slide carries has its first mode. Carriages, rails and blocks are taken as rigid. `column`
   * replaces the column's section (to size it); the budgets are `FoamCutterFixture`'s.
   */
  public static function frameStudy(cutter:FoamCutterFixture, ?column:StructuralProfile):FrameStudy {
    final profile:StructuralProfile = column ?? FoamCutterFixture.columnProfile();
    final slots = [0, 5, 10, 15, 20, 25];
    final spring = cutter.spring;
    final wire = cutter.wires[0];
    final installed = wire.thermalElongation(FoamCutterFixture.WORKING_CELSIUS);
    final pull = slots.length * spring.tension(installed);
    // The steepest taper: cold, the guides may part by the span plus the stroke left after the installed stretch.
    final span = wire.length;
    final reach = span + spring.spec.maxExtension - installed;
    final slope = Math.sqrt(reach * reach - span * span) / span;
    var height = 0.0;
    for (slot in slots) height += cutter.notchAt(1, slot, 0, FoamCutterFixture.Y_TRAVEL).z / slots.length;
    // The column: fixed on its carriage, the pull at the wires' height.
    final section = Sections.of(profile);
    final bar = FrameAnalysis();
    bar.node("foot", 0, 0, cutter.carriageTop);
    bar.node("load", 0, 0, height);
    bar.node("top", 0, 0, Math.max(cutter.columnTop, height + 1));
    bar.member("lower", "foot", "load", section, materia.cad.modeling.Vector(0, 1, 0));
    bar.member("upper", "load", "top", section, materia.cad.modeling.Vector(0, 1, 0));
    bar.fix("foot");
    final bend = bar.solve([{node: "load", force: [0.0, pull, 0]}]).translation("load");
    // What the slide carries rides on the column at the wires' height.
    final model = AssemblyModel("mm");
    cutter.addTo(model, "");
    final state = AssemblyState(model.definition(FoamCutterJobsFixture.ASSEMBLY_ID));
    setAxes(state, [0.0, 0, 0, 0]);
    final before = [for (entry in cutter.components()) entry.id => state.worldPose(entry.id).z];
    setAxes(state, [0.0, 0, 0, 10]);
    var carried = 0.0;
    for (entry in cutter.components()) {
      final start = before.get(entry.id);
      if (start != null && Math.abs(state.worldPose(entry.id).z - start - 10) < 1e-6)
        carried += entry.component.massProperties().mass;
    }
    bar.addMass("load", carried);
    final firstMode = bar.firstFrequency();
    // The base: both sides pulled in at once, at carriage positions along the travel; its feet stand pinned on the floor.
    final structure = cutter.structuralFrame();
    final material = cutter.frameFamily == WeldedSteel ? FrameAnalysis.STEEL : FrameAnalysis.ALUMINIUM;
    final base = FrameAnalysis.joined(structure.frame, [for (joint in structure.joints) {a: joint.a, b: joint.b}],
      material);
    for (sign in [-1, 1]) {
      for (index in 0...3)
        base.fix('leg${sign < 0 ? "Left" : "Right"}$index-foot', [true, true, true, false, false, false]);
    }
    var worst:FrameStudy = {
      cut: 0.0,
      across: 0.0,
      along: 0.0,
      slope: slope,
      worstX: 0.0,
      firstMode: firstMode,
      carried: carried
    };
    for (step in 0...9) {
      final x = FoamCutterFixture.X_ZERO + step * FoamCutterFixture.X_TRAVEL / 8;
      final loads:Array<NodeLoad> = [];
      final nodes = Map<Int, String>();
      for (sign in [-1, 1]) {
        final node = base.nearestNode(x, sign * FoamCutterFixture.SIDE_Y,
          FoamCutterFixture.BEAM_TOP - FoamCutterFixture.BEAM_HEIGHT / 2);
        final lever = height - base.position(node)[2];
        final force = -sign * pull;
        loads.push({node: node, force: [0.0, force, 0], moment: [-lever * force, 0, 0]});
        nodes.set(sign, node);
      }
      final solved = base.solve(loads);
      for (sign in [-1, 1]) {
        final node = nodes.get(sign);
        if (node == null) throw "Frame study lost its beam load node";
        final lever = height - base.position(node)[2];
        final t = solved.translation(node);
        final r = solved.rotation(node);
        // The guide `lever` above the node: the node's translation, its rotation's sweep (r x (0, 0, lever)), the column's bend.
        final guide = [t[0] + r[1] * lever, t[1] - r[0] * lever - sign * bend[1], t[2]];
        final across = Math.sqrt(guide[0] * guide[0] + guide[2] * guide[2]);
        final along = Math.abs(guide[1]);
        final cut = across + along * slope;
        if (cut > worst.cut) {
          worst = {
            cut: cut,
            across: across,
            along: along,
            slope: slope,
            worstX: x,
            firstMode: firstMode,
            carried: carried
          };
        }
      }
    }
    return worst;
  }

  /** Throws, naming what failed, when `study` misses a budget. */
  public static function requireFrameBudgets(study:FrameStudy):Void {
    if (study.cut > FoamCutterFixture.CUT_ERROR_BUDGET) {
      throw 'The wires\' pull moves the cut ${study.cut} mm (a wire guide ${study.across} mm across the wire and ${study.along} mm along '
        + 'it at the steepest taper\'s slope ${study.slope}, carriage at x = ${study.worstX}: the column and beam bend), over its '
        + '${FoamCutterFixture.CUT_ERROR_BUDGET} mm budget';
    }
    if (study.firstMode < FoamCutterFixture.FIRST_MODE_MIN_HZ)
      throw 'The column\'s first mode, carrying ${study.carried} kg, is ${study.firstMode} Hz, under its ${FoamCutterFixture.FIRST_MODE_MIN_HZ} Hz budget';
  }

  static function setAxes(state:AssemblyState, at:Array<Float>):Void {
    final ids = ["x", "y", "u", "v"];
    for (i in 0...4) state.setJoint(ids[i], at[i]);
    state.forwardKinematics();
  }
}
