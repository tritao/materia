import FoamCutter.FrameFamily;
import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyIntegrity;
import machinekit.assembly.AssemblyPreview;
import machinekit.foam.WireSupply;
import machinekit.structural.FrameAnalysis;
import machinekit.structural.FrameAnalysis.NodeLoad;
import machinekit.structural.FrameAssembly.StructuralProfile;
import machinekit.structural.RectTube;
import machinekit.structural.Sections;
import machinekit.structural.StructuralFrame;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneWireCutting.SceneWireCuttingCodec;
import std.bytes.Bytes;
import toolpathkit.path.HeatSetpoint;

/** Materia project entrypoint for the hot-wire foam cutter. */
class FoamCutterPreview {
  public static inline var ASSEMBLY_ID:String = "foam-cutter";

  public static function star():Bytes return FoamCutterJobs.star();
  public static function wing():Bytes return FoamCutterJobs.wing();

  /**
   * Apply commissioning stepper jerk ceilings to the four independent hot-wire axes from their
   * installed NEMA motors and assembly inertia.
   */
  public static function applyAxisJerk(cutter:FoamCutter, scene:SceneArtifactData):Void {
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Foam cutter preview lost its assembly";
    var physical = cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    var model = cadbridge.AssemblySimulationBridge.toRobotModel(definition, physical, scene.assemblyState).model;
    var motors = new Map<String, machinekit.motion.NemaStepper>();
    for (row in cutter.components())
      if ((row.component is machinekit.motion.NemaStepper)) motors.set(row.id,
        cast(row.component, machinekit.motion.NemaStepper));
    cadbridge.StepperJerkAssumptions.apply(definition,
      model,
      motors,
      ["x", "y", "u", "v"],
      FoamCutter.SUPPLY_VOLTS,
      0.1,
      physical.metresPerUnit,
      "foam-cutter commissioning; configuration-invariant Cartesian inertia");
  }

  /**
   * Geometry, joints and initial pose of the cutter. The demo program moves the wire's two ends round a tapered
   * rectangle, the right end's smaller than the left's (axis units are metres).
   */
  public static function cutter():Bytes {
    var cutter = new FoamCutter();
    var scene = AssemblyPreview.scene(cutter, ASSEMBLY_ID);
    applyAxisJerk(cutter, scene);
    var machine = scene.machineMotion;
    if (machine == null) throw "Foam cutter preview lost its machine motion";
    return SceneArtifact.encode(AssemblyPreview.withWork(scene, machineMotion: {
      belts: machine.belts,
      program: {
        positionTolerance: 2.5e-5,
        axes: ["x", "y", "u", "v"],
        loop: true,
        waypoints: [
          [1.0, 0.3, 1.0, 0.3],
          [1.3, 0.3, 1.25, 0.35],
          [1.3, 0.6, 1.25, 0.55],
          [1.0, 0.6, 1.05, 0.55],
          [1.0, 0.3, 1.05, 0.35],
          [1.0, 0.3, 1.0, 0.3]
        ]
      },
      virtualDevice: true,
      contacts: machine.contacts,
      digitalProgram: machine.digitalProgram,
      pressBrake: machine.pressBrake,
      hobbing: machine.hobbing,
      enclosureGuard: machine.enclosureGuard,
      cableChains: machine.cableChains,
      printedPatterns: machine.printedPatterns
    }));
  }
}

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
  static function liveApart(cutter:FoamCutter):Array<{live:String, ground:String}> {
    var live = [
      for (entry in cutter.components())
        if (entry.id.indexOf("comb") == 0 || entry.id.indexOf("springSlot") == 0) entry.id
    ];
    if (live.length != 2 + cutter.wireSlots.length) throw 'Foam cutter live parts: $live';
    return [for (id in live) {live: id, ground: "frame"}];
  }

  public static function run():Void {
    var scene = SceneArtifact.decode(FoamCutterPreview.cutter());
    var definition = scene.assemblyDefinition;
    var cutter = new FoamCutter();
    if (definition == null || definition.occurrences.length != cutter.components().length)
      throw "Foam cutter preview has the wrong number of occurrences";
    for (part in scene.parts) if (part.volume == null || part.volume <= 0 || part.inertia == null)
      throw 'Foam cutter part "${part.id}" has no mass properties';
    // The axes are the prismatic joints nothing drives from another; the cable chains' folds follow their carriages at
    // one half.
    var followers = new Map<String, materia.assembly.AssemblyDefinition.AssemblyJointCoupling>();
    if (definition.couplings != null) for (coupling in definition.couplings) followers.set(coupling.target, coupling);
    var prismatic = [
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
      var coupling = followers.get(entry.fold);
      if (coupling == null || coupling.source != entry.axis || Math.abs(coupling.ratio - 0.5) > 1e-12)
        throw 'Cable chain fold ${entry.fold} should follow ${entry.axis} at one half';
    }
    var motors = [
      for (entry in cutter.components())
        if ((entry.component is machinekit.motion.NemaStepper)) entry.id
    ];
    if (motors.join(",") != "motorLeftX,motorLeftV,motorRightX,motorRightV")
      throw 'Foam cutter should have a motor per axis, got $motors';
    if (!cutter.hasMember("emergencyStop") || !(cutter.component("emergencyStop") is machinekit.hmi.EmergencyStop))
      throw "Foam cutter should mount a physical HMI emergency stop";
    // Mach3 wiring: at each axis's home end one switch is home and limit, at the far end a limit (X and U home at the
    // start of travel, Y and V at the top).
    var switches = definition.switches == null ? [] : definition.switches;
    for (axis in ["x", "y", "u", "v"]) {
      var homeSide = axis == "x" || axis == "u" ? -1 : 1;
      var homes = [for (contact in switches) if (contact.joint == axis && contact.role == "home") contact];
      var limits = [for (contact in switches) if (contact.joint == axis && contact.role == "limit") contact];
      if (homes.length != 1 || homes[0].side != homeSide || homes[0].limitOnceReferenced != true)
        throw 'Foam cutter axis $axis should home at its ${homeSide < 0 ? "start" : "top"} on a switch that is its limit too';
      if (limits.length != 1 || limits[0].side != -homeSide)
        throw 'Foam cutter axis $axis should have one limit switch at its far end';
    }

    // Put together: support from the floor, no interference at rest or through sampled travel, drives that agree.
    // The combs and the springs the wires tie to carry the wires' current: no chain of touching metal may join them to
    // the frame.
    var integrity = AssemblyIntegrity.check(cutter, {floorZ: 0, electricallyApart: liveApart(cutter)});
    integrity.require();
    var frame:StructuralFrame = cast cutter.component("frame");
    frame.requireJoints();

    var model = new AssemblyModel("mm");
    cutter.addTo(model, "");
    var state = new AssemblyState(model.definition(FoamCutterPreview.ASSEMBLY_ID));
    var pinionRatio = 2 / (FoamCutter.RACK_MODULE * FoamCutter.PINION_TEETH);
    var screwRatio = 2 * Math.PI / machinekit.motion.BallScrew.race().lead;
    // The slits follow the joints exactly, each side on its own, and the drives turn with them.
    for (at in [[0.0, 0, 0, 0], [2000.0, 1200, 2000, 1200], [700.0, 250, 1300, 900], [1500.0, 1000, 200, 40]]) {
      setAxes(state, at);
      var label = 'axes at ${at.join(", ")}';
      for (sign in [-1, 1]) {
        var name = sign < 0 ? "Left" : "Right";
        var along = at[sign < 0 ? 0 : 2], up = at[sign < 0 ? 1 : 3];
        var notch = state.worldConnector('comb$name', "slot0");
        var expected = cutter.notchAt(sign, 0, along, up);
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
    near(state.worldConnector("combLeft", "slot0").z, FoamCutter.TABLE_TOP, "slot 0 lies on the table at y = 0", 1e-9);
    near(state.worldConnector("combRight", "slot0").y - state.worldConnector("combLeft", "slot0").y,
      2 * cutter.wirePlaneY, "the wire planes are a span apart", 1e-9);
    if (!(cutter.wirePlaneY > FoamCutter.TABLE_WIDTH / 2 + 50))
      throw "The wire planes must clear the table's sides";

    // The wire, its spring and its supply agree with each other.
    var wire = cutter.wires[0];
    near(wire.length, 2 * cutter.wirePlaneY, "the wire is cut to the span between the planes", 1e-9);
    var spring = cutter.spring;
    if (!(spring.tension(spring.spec.maxExtension) < wire.breakingLoad() / 2))
      throw "The spring's full pull must stay under half the wire's breaking load";
    var hot = wire.thermalElongation(FoamCutter.WORKING_CELSIUS);
    if (!(hot < spring.spec.maxExtension)) throw "The spring must take up the wire's growth when hot";
    var supply:WireSupply = cast cutter.component("wireSupply");
    var watts = 30 * wire.length / 1000;
    var one = supply.setting(watts, wire.resistance(), 1);
    var six = supply.setting(watts, wire.resistance(), 6);
    var heating = FoamCutterHeating.plant(cutter);
    near(heating.wires[0].resistance, wire.resistance(20), "wire heat resistance comes from the actual wire", 1e-12);
    near(heating.wires[0].capacity, wire.mass() * wire.spec.specificHeat, "wire heat capacity comes from its material",
      1e-12);
    near(FoamCutterHeating.binding(cutter).command(HeatSetpoint.Power(watts)),
      Math.sqrt(watts * wire.resistance(FoamCutter.WORKING_CELSIUS)), "heat binding uses nominal hot resistance", 1e-9);
    // The wire kinematics come from the machine: its guides are the notches, the straight wire at working heat hangs on
    // the springs' initial tension and pulls the installed stretch's more when cold, and a taper past the stroke is
    // refused, naming the spring.
    var kinematics = cutter.wireKinematics(cutter.wireSlots[0], FoamCutter.WORKING_CELSIUS, -500, 500);
    var q = [0.8, 0.3, 0.8, 0.3];
    var guides = kinematics.guides(q);
    var leftNotch = cutter.notchAt(-1, cutter.wireSlots[0], 800, 300);
    var rightNotch = cutter.notchAt(1, cutter.wireSlots[0], 800, 300);
    for (i in 0...3) {
      near(guides.left[i] * 1000, [leftNotch.x, leftNotch.y, leftNotch.z][i], "the left guide is the left notch", 1e-9);
      near(guides.right[i] * 1000, [rightNotch.x, rightNotch.y, rightNotch.z][i], "the right guide is the right notch",
        1e-9);
    }
    near(kinematics.springExtension(q), 0, "a straight wire at working heat hangs on the springs' initial tension",
      1e-12);
    var cold = cutter.wireKinematics(cutter.wireSlots[0], 20, -500, 500);
    near(cold.springExtension(q) * 1000, hot, "cold, the springs keep the stretch they were installed with", 1e-9);
    var tapered = kinematics.forward([0.3, 0.1, 1.7, 0.9]);
    if (kinematics.solvePose(tapered, q, new motionkit.kinematics.IkTolerance(1e-9, 1e-9)) != null)
      throw "A taper past the spring's stroke must be refused";
    // The block's stop stands outside everywhere the wire goes (it reaches down to the table across its width), and the
    // table names the stock origin at the stop's corner.
    var stop = cutter.memberBounds("blockStop");
    if (!(stop.max[0] <= FoamCutter.X_ZERO - FoamCutter.STOP_CLEARANCE + 1e-9))
      throw 'The block stop reaches x = ${stop.max[0]}, into the wire\'s travel from ${FoamCutter.X_ZERO}';
    var origin = cutter.component("table").connector("stockOrigin").frame;
    if (Math.abs(origin.z - FoamCutter.TABLE_THICKNESS) > 1e-9) throw "The stock origin lies on the table's top";
    // The wire's power: every service connected and supplied; mains reaches the transformer only through the regulator,
    // the contactor and the isolator; the contactor's coil is held through the emergency stop by the controller's
    // enable; the switchgear carries the transformer's full mains draw and each comb's cable six wires' current.
    cutter.check().throwIfErrors();
    var mains = cutter.upstreamChain("wireSupply", "mains").join(" ");
    for (step in ["regulator/load", "contactor/load", "isolator/load"]) if (mains.indexOf(step) < 0)
      throw 'The transformer\'s mains must come through $step: $mains';
    if (mains.indexOf("regulator/") > mains.indexOf("contactor/")
      || mains.indexOf("contactor/") > mains.indexOf("isolator/"))
      throw 'The mains runs isolator, contactor, regulator to the transformer: $mains';
    var coil = cutter.upstreamChain("contactor", "control");
    if (coil.join(" ").indexOf("emergencyStopBox/out") < 0 || coil[coil.length - 1] != "controller/output1")
      throw 'The contactor\'s coil must be held through the emergency stop by the controller\'s enable: $coil';
    var mainsAmps = supply.spec.maxVolts * supply.spec.ratedCurrent / supply.spec.mainsVolts;
    for (id in ["isolator", "contactor", "regulator"]) {
      var device:machinekit.power.PowerSwitch = cast cutter.component(id);
      if (device.ratedCurrent < mainsAmps)
        throw '$id is rated ${device.ratedCurrent} A, under the transformer\'s $mainsAmps A';
    }
    if (cutter.wireCables.length != 2) throw "Each comb needs its cable from the transformer";
    for (cable in cutter.wireCables) if (cable.ratedCurrent() < six.amps)
      throw 'A comb cable is rated ${cable.ratedCurrent()} A, under six wires\' ${six.amps} A';
    var multi = new FoamCutter([0, 5, 10, 15, 20, 25]);
    AssemblyIntegrity.check(multi, {floorZ: 0, sweepStates: [], electricallyApart: liveApart(multi)}).require();
    // Both CAD-owned hot-wire job entrypoints compile, post, and pass wire-cutting scene validation.
    for (entry in [{name: "star", bytes: FoamCutterPreview.star()}, {name: "wing", bytes: FoamCutterPreview.wing()}]) {
      var decoded = SceneArtifact.decode(entry.bytes);
      var job = decoded.wireCutting;
      if (job == null) throw 'Foam cutter ${entry.name} preview has no wire-cutting job';
      SceneWireCuttingCodec.validate(job, decoded);
    }
    // The frame by numbers: within budget as built, and a deliberately undersized column fails naming its bend.
    var study = frameStudy(cutter);
    requireFrameBudgets(study);
    var undersized = frameStudy(cutter, new RectTube(40, 40, 2));
    var refused = "";
    try requireFrameBudgets(undersized) catch (error:Exception) refused = '$error';
    if (refused.indexOf("column") < 0)
      throw 'A 40 x 40 x 2 column must fail the frame budgets, naming the column: $refused';
    // The aluminium extrusion frame: put together and joined like the steel one, and measured the same way.
    var extrusion = new FoamCutter(null, BoltedAluminium);
    AssemblyIntegrity.check(extrusion, {floorZ: 0, sweepStates: [], electricallyApart: liveApart(extrusion)}).require();
    var extruded:StructuralFrame = cast extrusion.component("frame");
    extruded.requireJoints();
    // By the numbers it misses the budget: its open sections twist under the columns' moment. The generic profiles have
    // solid cores, stiffer than real extrusions', so a real frame of these sizes would miss it by more; the welded steel
    // frame is the one chosen.
    var extrusionStudy = frameStudy(extrusion);
    var rejected = "";
    try requireFrameBudgets(extrusionStudy) catch (error:Exception) rejected = '$error';
    if (rejected.indexOf("moves the cut") < 0)
      throw 'The extrusion frame of the steel one\'s sizes should miss the cut budget: $rejected';
    var mass = cutter.massProperties().mass;
    println('foam cutter: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${cutter.billOfMaterials().lines().length} BOM lines, ${Math.round(mass)} kg, ${integrity.statesChecked} states swept, '
      + 'wire span ${Math.round(wire.length * 10) / 10} mm, ${Math.round(wire.resistance() * 10) / 10} ohm, ${Math.round(watts)} W at '
      + '${Math.round(one.volts * 10) / 10} V (${Math.round(one.amps * 100) / 100} A one wire, ${Math.round(six.amps * 10) / 10} A six), '
      + 'hot growth ${Math.round(hot * 10) / 10} mm, spring ${spring.spec.preload}-${spring.tension(spring.spec.maxExtension)} N, '
      + 'wire breaks at ${Math.round(wire.breakingLoad())} N; frame: cut moves ${Math.round(study.cut * 1000) / 1000} mm (guide '
      + '${Math.round(study.along * 1000) / 1000} mm along the wire at slope ${Math.round(study.slope * 100) / 100}), column mode '
      + '${Math.round(study.firstMode * 10) / 10} Hz carrying ${Math.round(study.carried * 10) / 10} kg; extrusion frame: cut moves '
      + '${Math.round(extrusionStudy.cut * 1000) / 1000} mm (guide ${Math.round(extrusionStudy.along * 1000) / 1000} mm along), '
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
   * replaces the column's section (to size it); the budgets are `FoamCutter`'s.
   */
  public static function frameStudy(cutter:FoamCutter, ?column:StructuralProfile):FrameStudy {
    var profile:StructuralProfile = column == null ? FoamCutter.columnProfile() : column;
    var slots = [0, 5, 10, 15, 20, 25];
    var spring = cutter.spring, wire = cutter.wires[0];
    var installed = wire.thermalElongation(FoamCutter.WORKING_CELSIUS);
    var pull = slots.length * spring.tension(installed);
    // The steepest taper: cold, the guides may part by the span plus the stroke left after the installed stretch.
    var span = wire.length, reach = span + spring.spec.maxExtension - installed;
    var slope = Math.sqrt(reach * reach - span * span) / span;
    var height = 0.0;
    for (slot in slots) height += cutter.notchAt(1, slot, 0, FoamCutter.Y_TRAVEL).z / slots.length;
    // The column: fixed on its carriage, the pull at the wires' height.
    var section = Sections.of(profile);
    var bar = new FrameAnalysis();
    bar.node("foot", 0, 0, cutter.carriageTop);
    bar.node("load", 0, 0, height);
    bar.node("top", 0, 0, Math.max(cutter.columnTop, height + 1));
    bar.member("lower", "foot", "load", section, new cadkit.modeling.Vector(0, 1, 0));
    bar.member("upper", "load", "top", section, new cadkit.modeling.Vector(0, 1, 0));
    bar.fix("foot");
    var bend = bar.solve([{node: "load", force: [0.0, pull, 0]}]).translation("load");
    // What the slide carries rides on the column at the wires' height.
    var model = new AssemblyModel("mm");
    cutter.addTo(model, "");
    var state = new AssemblyState(model.definition(FoamCutterPreview.ASSEMBLY_ID));
    setAxes(state, [0.0, 0, 0, 0]);
    var before = [for (entry in cutter.components()) entry.id => state.worldPose(entry.id).z];
    setAxes(state, [0.0, 0, 0, 10]);
    var carried = 0.0;
    for (entry in cutter.components()) {
      var start = before.get(entry.id);
      if (start != null && Math.abs(state.worldPose(entry.id).z - start - 10) < 1e-6)
        carried += entry.component.massProperties().mass;
    }
    bar.addMass("load", carried);
    var firstMode = bar.firstFrequency();
    // The base: both sides pulled in at once, at carriage positions along the travel; its feet stand pinned on the floor.
    var structure:StructuralFrame = cast cutter.component("frame");
    var material = cutter.frameFamily == WeldedSteel ? FrameAnalysis.STEEL : FrameAnalysis.ALUMINIUM;
    var base = FrameAnalysis.joined(structure.frame, [for (joint in structure.joints) {a: joint.a, b: joint.b}],
      material);
    for (sign in [-1, 1]) for (index in 0...3)
      base.fix('leg${sign < 0 ? "Left" : "Right"}$index-foot', [true, true, true, false, false, false]);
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
      var x = FoamCutter.X_ZERO + step * FoamCutter.X_TRAVEL / 8;
      var loads:Array<NodeLoad> = [], nodes = new Map<Int, String>();
      for (sign in [-1, 1]) {
        var node = base.nearestNode(x, sign * FoamCutter.SIDE_Y, FoamCutter.BEAM_TOP - FoamCutter.BEAM_HEIGHT / 2);
        var lever = height - base.position(node)[2], force = -sign * pull;
        loads.push({node: node, force: [0.0, force, 0], moment: [-lever * force, 0, 0]});
        nodes.set(sign, node);
      }
      var solved = base.solve(loads);
      for (sign in [-1, 1]) {
        var node = nodes.get(sign);
        if (node == null) throw "Frame study lost its beam load node";
        var lever = height - base.position(node)[2];
        var t = solved.translation(node), r = solved.rotation(node);
        // The guide `lever` above the node: the node's translation, its rotation's sweep (r x (0, 0, lever)), the column's bend.
        var guide = [t[0] + r[1] * lever, t[1] - r[0] * lever - sign * bend[1], t[2]];
        var across = Math.sqrt(guide[0] * guide[0] + guide[2] * guide[2]), along = Math.abs(guide[1]);
        var cut = across + along * slope;
        if (cut > worst.cut)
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
    return worst;
  }

  /** Throws, naming what failed, when `study` misses a budget. */
  public static function requireFrameBudgets(study:FrameStudy):Void {
    if (study.cut > FoamCutter.CUT_ERROR_BUDGET)
      throw 'The wires\' pull moves the cut ${study.cut} mm (a wire guide ${study.across} mm across the wire and ${study.along} mm along '
        + 'it at the steepest taper\'s slope ${study.slope}, carriage at x = ${study.worstX}: the column and beam bend), over its '
        + '${FoamCutter.CUT_ERROR_BUDGET} mm budget';
    if (study.firstMode < FoamCutter.FIRST_MODE_MIN_HZ)
      throw 'The column\'s first mode, carrying ${study.carried} kg, is ${study.firstMode} Hz, under its ${FoamCutter.FIRST_MODE_MIN_HZ} Hz budget';
  }

  static function setAxes(state:AssemblyState, at:Array<Float>):Void {
    var ids = ["x", "y", "u", "v"];
    for (i in 0...4) state.setJoint(ids[i], at[i]);
    state.forwardKinematics();
  }
}

/** Standalone check of the foam cutter example. */
function main():Void FoamCutterChecks.run();
