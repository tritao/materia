package app;

import app.Present;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.machine.sim.runtime.PrintDevice;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.sim.ui.SensorConfiguration;
import app.core.testing.UiQuery;
import app.ProjectSourceTestSupport.check;
import app.project.ProjectDocumentSession;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cad.modeling.AssemblyState;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.theme.Theme;
import materia.machine.printing.KlipperConfig;
import materia.machine.testing.CoreXyPrinterPreviewFixture;
import materia.machine.printing.ui.PrinterMirror;
import materia.machine.printing.ui.PrintJobCapability;
import materia.machine.artifacts.MachineJobs;
import materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind;
import materia.process.moonraker.MoonrakerStatus;
import materia.process.moonraker.PrinterLink;
import materia.process.moonraker.PrinterLink.PrinterPhase;
import materia.process.testing.FakeMoonrakerServer;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import materia.robot.device.DeviceBinding;
import materia.robot.device.DeviceLayout;
import materia.robot.model.JointType;
import materia.robot.model.RobotModel;
import materia.robot.model.SteadyLoads;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import materia.robot.world.RobotWorld;
import materia.sim.runtime.SimulationPoseVisual;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;
import std.Int64;
import materia.machine.process.printing.PrintProgramPlayer;
import materia.machine.process.printing.PrintSessionProvider;
import materia.machine.process.printing.PrintingStock;

/** One printed part, measured: its material, how far the nozzle was from where it was commanded, and what the run cost. */
typedef PartRun = {
  volume:Float,
  low:Array<Float>,
  high:Array<Float>,
  deviation:Float,
  deviationAt:Float,
  printSeconds:Float,
  wallSeconds:Float,
  /** The most the drives' springs let an axis stretch at the print's accelerations, m a / K, in metres. */
  stretch:Float
}

/** A printed cube: the part, and the hole through it. */
typedef CubeRun = {
  volume:Float,
  low:Array<Float>,
  high:Array<Float>,
  holeDiameter:Float,
  holeOffCentre:Float,
  deviation:Float,
  deviationAt:Float,
  printSeconds:Float,
  wallSeconds:Float,
  stretch:Float
}

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(app.EditorApp)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class PrinterProjectTests {
  /**
   * The CoreXY printer: its motors follow two axes each (belts), its bed follows z through three screws, its extruder
   * through a gear pair; the shared simulation (MuJoCo) builds it, and it homes on its switches in the order the
   * assembly states: the bed down first, then X and Y.
   */
  public static function checkPrinterStiffness(_root:String):Void {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
    final model = AssemblySimulationBridge.toRobotModel(Present.of(generated.assemblyDefinition),
      generated.physical,
      generated.assemblyState).model;
    final laws = [for (coupling in model.couplings) if (coupling.stiffnessLaw != null) coupling];
    check(laws.length >= 4, "the printer's moving belt paths reach the physical model as constitutive laws");
    final soft = materia.robot.model.DriveLoads.of(model, null, ["x", "y"]);
    final hard = materia.robot.model.DriveLoads.stiffest(model, null, ["x", "y"]);
    for (axis in ["x", "y"]) {
      final low = [for (load in soft) if (load.axis == axis) load][0];
      final high = [for (load in hard) if (load.axis == axis) load][0];
      final joint = [for (joint in model.joints) if (joint.id == axis) joint][0];
      final frequencies:Array<Float> = [];
      for (position in [joint.limits.lower, (joint.limits.lower + joint.limits.upper) * 0.5, joint.limits.upper]) {
        final at = materia.robot.model.DriveLoads.atPosition(model, id -> id == axis ? position : 0.0, null, [axis])[0];
        check(at.stiffness >= low.stiffness * (1 - 1e-8) && at.stiffness <= high.stiffness * (1 + 1e-8),
          "physical pose stiffness is inside the certified planning envelope");
        frequencies.push(Math.sqrt(at.stiffness / at.mass) / (2 * Math.PI));
      }
      check(high.stiffness > low.stiffness * 1.001, "moving belt spans must change stiffness over travel");
      final job = MachineJobs.printJob(generated);
      if (job == null || job.shaping == null) throw "The printer needs its derived fixed band tuning";
      final tune = [for (shaper in job.shaping) if (shaper.axis == axis) shaper][0];
      final fixed = materia.motion.trajectory.InputShaper.named(tune.kind, tune.frequency, tune.damping);
      final band = fixed.impulses.residualBound(0.9 * Math.sqrt(low.stiffness / low.mass) / (2 * Math.PI),
        1.1 * Math.sqrt(high.stiffness / high.mass) / (2 * Math.PI),
        tune.damping);
      check(band <= 0.2, "the fixed shaper covers the full physical stiffness range plus ten percent uncertainty");
      println('printer $axis stiffness: ${low.stiffness}..${high.stiffness} N/m, frequency ${Math.sqrt(low.stiffness/low.mass)/(2*Math.PI)}..${Math.sqrt(high.stiffness/high.mass)/(2*Math.PI)} Hz; ends/middle $frequencies');
    }
  }

  public static function checkPrinter(_root:String):Void {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final definition = session.projectAssemblyDefinition;
    final physical = session.projectPhysical;
    if (definition == null || physical == null) throw "the printer has no assembly to build a robot from";
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
    check(model.actuators.length == 6, 'the printer has six steppers, got ${model.actuators.length}');
    final leaders = Map<String, Int>();
    for (coupling in model.couplings) {
      leaders.set(coupling.follower,
        (leaders.exists(coupling.follower) ? leaders.get(coupling.follower) : 0) + 1);
    }
    check(leaders.get("pulleyA-turn") == 2 && leaders.get("pulleyB-turn") == 2 && leaders.get("idlerAStart-turn") == 1,
      "each belt motor's pulley follows two axes, a gantry idler one");
    final homes = [for (contact in model.switches) if (contact.role == "home") contact.joint];
    std.Comparison.sort(homes);
    check(homes.join(",") == "x,y,z", 'the printer has home switches on x, y and z, got $homes');
    final compiled = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    check(compiled.couplings.length == model.couplings.length, "the runtime blueprint carries every coupling");
    // The controller's 40 kHz step tick, as the router's.
    final planning = DeviceBinding.planningModel(model, 40000);
    // The extruder's motor turns backwards as it pushes (one gear mesh): the board's cold-extrusion guard counts its
    // steps that way, so a cold push faults and a retraction does not.
    final deviceModel = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
    deviceModel.switches.truncate(0);
    final extruder = PrintDevice.extruderOnDevice(DeviceBinding.bind(deviceModel,
      DeviceLayout.forActuators(deviceModel), 40000),
      "e");
    check(extruder.feed == -1, 'the extruder motor steps down as it pushes filament: feed ${extruder.feed}');
    // The axes at the motors' full rate (AM5b item 7), as the print player plans them.
    final xLimits = planning.coupledLimits("x",
      null, true);
    final yLimits = planning.coupledLimits("y", null, true);
    final zLimits = planning.coupledLimits("z",
      null,
      true);
    check(xLimits.requireAcceleration() > yLimits.requireAcceleration() && yLimits.requireAcceleration() > 5,
      'the carriage accelerates harder than the gantry it rides: ${xLimits.requireAcceleration()} against ${yLimits.requireAcceleration()}');
    println('printer: axes x ${Math.fround(xLimits.requireVelocity() * 1e4) / 10} mm/s ${xLimits.requireAcceleration().roundTo(2)} m/s², '
      + 'y ${Math.fround(yLimits.requireVelocity() * 1e4) / 10} mm/s ${yLimits.requireAcceleration().roundTo(2)} m/s², '
      + 'z ${Math.fround(zLimits.requireVelocity() * 1e4) / 10} mm/s ${zLimits.requireAcceleration().roundTo(2)} m/s²');
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the printer builds in the shared simulation: " + simulation.error);
    simulation.step();

    // Homing on the deterministic simulation (MuJoCo joins in AM8): every axis finds its switch and is referenced, the bed first.
    final axes = [for (joint in planning.joints) if (joint.type == JointType.Prismatic) {
      final limits = planning.coupledLimits(joint.id, SteadyLoads());
      materia.motion.axis.MotionAxisBlueprint(joint.id,
        [joint.id],
        joint.limits.lower,
        joint.limits.upper,
        limits.requireVelocity(),
        limits.requireAcceleration(),
        {homePosition: joint.id == "z" ? joint.limits.upper : joint.limits.lower});
    }];
    final blueprint = materia.motion.robot.MotionSystemBlueprint.fromRobotModel(planning, axes);
    final harness = SimulationHarness(0.01, 1, SimulationSpace.DETERMINISTIC);
    {
      defer harness.dispose();
      final runtime = harness.simulation.addRobot(blueprint.runtime);
      final robot = materia.robot.simulation.SimulatedRobot("printer",
        runtime,
        planning.name,
        [for (link in planning.links) link.name],
        [for (joint in planning.joints) joint.name]);
      final motion = materia.motion.robot.MotionSystem(robot, blueprint);
      motion.configureRuntimeHoming(runtime, () -> {}, harness.simulation.homingSides(0));
      harness.step(Int64.ofInt(1));
      motion.home();
      var ticks = 0;
      var firstReferenced = "";
      while (motion.homingStatus() != "Complete" && ticks++ < 60000) {
        harness.step(Int64.ofInt(ticks + 1));
        motion.update(0.01);
        if (firstReferenced == "") {
          for (index in 0...planning.joints.length) {
            if (planning.joints[index].type
              == JointType.Prismatic && runtime.isReferenced(index)) {
              firstReferenced = planning.joints[index].id;
            }
          }
        }
      }
      check(motion.homingStatus() == "Complete", "The printer homes: " + motion.homingStatus());
      check(firstReferenced == "z", 'the bed is the first axis referenced, got "$firstReferenced"');
      final snapshot = runtime.snapshot();
      for (index in 0...planning.joints.length) {
        if (planning.joints[index].type == JointType.Prismatic) {
          check(runtime.isReferenced(index), 'printer axis ${planning.joints[index].id} is referenced');
          final home = planning.joints[index].id
            == "z" ? planning.joints[index].limits.upper : planning.joints[index].limits.lower;
          check(Math.abs(snapshot.q.get(index) - home) < 0.0002,
            'printer axis ${planning.joints[index].id} returns to its reference, '
            + 'at ${snapshot.q.get(index)} against ${home}');
        }
      }
      println('printer: homed in ${ticks * 0.01} s');
    }
    printSmallTab(session, simulation, world, model);
    simulation.dispose();
    session.dispose();
  }

  /**
   * The printer's physical prints against its ideal ones (RF3). Deposition follows the physical nozzle, the links in
   * MuJoCo, where the belts stretch and the carriage swings; the deterministic runs keep the ideal drives and are the
   * exact regression. SmallTab and the short cube are printed on MuJoCo and compared to them: volume, box, hole and the
   * most the drives stretched, within the belts' m a / K times `STRETCH_MARGIN`. `ideal` is the short cube's
   * deterministic run, printed by the caller.
   */
  public static function checkPrinterPhysical(root:String, ideal:CubeRun):Void {
    checkPrinterTab(root, ApplicationSimulation.MUJOCO, checkPrinterTab(root, ApplicationSimulation.DETERMINISTIC));
    checkPrinterCube(root, "cube-short", 4.0, true, ApplicationSimulation.MUJOCO, ideal);
  }

  /**
   * The frame is structure: every member of the printer's frame (the rings, the posts, the base plate) is where the frame's own
   * structure puts it (`printerFrameDeparture`) in the editor's scene as opened and in what the editor renders at load and after the
   * simulation has run, on both backends; it stays at its authored pose throughout; and it is grounded, so the editor's mates never
   * move it. The rendered pose of a part is its body's pose composed with the part's offset (`capturePresentationSnapshot`); the
   * authored one is the assembly state's world pose of the occurrence carrying the geometry's centre. Within a micrometre and a
   * microradian. Comparing with the authored pose alone proves nothing about a wrong authored pose (the posts once stood on a singular
   * rotation, tipped 53 degrees out of the frame, and matched it to 0 um), hence the structure.
   */
  public static function checkPrinterFrame(_root:String):Void {
    for (backend in [ApplicationSimulation.DETERMINISTIC, ApplicationSimulation.MUJOCO]) {
      final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final definition = session.projectAssemblyDefinition;
      final physical = session.projectPhysical;
      if (definition == null || physical == null) throw "the printer has no assembly";
      final placement = AssemblyState(definition, session.projectAssemblyState);
      final scale = physical.metresPerUnit;
      final world = RobotWorld();
      final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "the printer builds: " + simulation.error);
      final members =
        [for (item in definition.occurrences) if (item.id.startsWith("side") || (item.id.startsWith("cross")
        && item.id != "crossbar") || item.id.startsWith("post") || item.id == "basePlate") item];
      check(members.length == 13, 'the frame has its thirteen members: ${members.length}');
      // The assembly places each member at its authored initial pose (the pose solve and the saved scene keep it).
      var authored = 0.0;
      var authoredTurn = 0.0;
      for (item in members) {
        final wanted = item.initialPose;
        final got = placement.worldPose(item.id);
        authored = Math.max(authored,
          Math.max(Math.abs(got.x - wanted.x), Math.max(Math.abs(got.y - wanted.y), Math.abs(got.z - wanted.z))));
        authoredTurn = Math.max(authoredTurn,
          materia.spatial.Quat(got.qx, got.qy, got.qz, got.qw).angularDistance(materia.spatial.Quat(wanted.qx,
          wanted.qy,
          wanted.qz,
          wanted.qw)));
      }
      println('printer frame: the assembly places the members ${authored * scale * 1e6} um and ${authoredTurn * 1e6} urad from their authored initial poses');
      check(authored * scale < 1e-6 && authoredTurn < 1e-6,
        "the assembly keeps the frame where the printer authors it");
      final floating = [for (item in members) if (item.grounded != true) item.id];
      check(floating.length == 0,
        'every frame member is grounded, so mates never move it: ${floating.join(", ")} are not');
      final opened = Map<String, {position:Array<Float>, rotation:Array<Float>}>();
      for (record in session.scene.records()) {
        opened.set(record.id,
          {position: [record.x, record.y, record.z],
          rotation: record.rotation ?? [0.0, 0, 0, 1]});
      }
      final structure = printerFrameDeparture(opened);
      println('printer frame as opened: the worst member is ${Math.fround(structure.distance * 1e9) / 1e3} um (${structure.distanceMember}) and '
        + '${Math.round(structure.angle * 1e6)} urad (${structure.angleMember}) from where the structure of the frame puts it');
      check(structure.distance < 1e-6 && structure.angle < 1e-6,
        'the editor opens the frame square and closed: ${structure.distanceMember} '
        + '${structure.distance * 1e6} um, ${structure.angleMember} ${structure.angle * 1e6} urad');
      final label = backend == ApplicationSimulation.MUJOCO ? "MuJoCo" : "deterministic";
      for (seconds in (backend == ApplicationSimulation.MUJOCO ? [0.0, 0.5, 2.0, 20.0, 60.0, 105.0, 125.0, 160.0] : [
        0.0,
        0.5,
        2.0
      ])) {
        simulation.step();
        while (Present.of(simulation.activeSession()).simulationTime() < seconds) simulation.step();
        final shown = Map<String, SimulationPoseVisual>();
        final rendered = Map<String, {position:Array<Float>, rotation:Array<Float>}>();
        for (visual in simulation.capturePresentationSnapshot().environment) {
          shown.set(visual.id, visual);
          rendered.set(visual.id, {position: visual.position, rotation: visual.rotation});
        }
        var worst = 0.0;
        var worstTurn = 0.0;
        var worstId = "";
        for (item in members) {
          final visual = shown.get("project:" + item.id);
          if (visual == null) throw 'the frame member "${item.id}" is not rendered';
          final pose = placement.worldPose(item.id);
          final center = session.assemblyPreviewCenter(item.definition);
          if (center == null) throw 'no preview center for ${item.definition}';
          final turn = materia.spatial.Quat(pose.qx, pose.qy, pose.qz, pose.qw);
          final expected = turn.rotate(materia.spatial.Vec3(center[0], center[1], center[2]));
          final want = [(pose.x + expected.x) * scale, (pose.y + expected.y) * scale, (pose.z + expected.z) * scale];
          final distance = Math.sqrt(Math.pow(visual.position[0] - want[0],
            2) + Math.pow(visual.position[1] - want[1], 2) + Math.pow(visual.position[2] - want[2],
            2));
          final angle = materia.spatial.Quat(visual.rotation[0],
            visual.rotation[1],
            visual.rotation[2],
            visual.rotation[3]).angularDistance(turn);
          if (distance > worst) {
            worst = distance;
            worstId = item.id;
          }
          worstTurn = Math.max(worstTurn, angle);
        }
        println('printer frame on $label at $seconds s: the worst member ($worstId) is ${Math.fround(worst * 1e9) / 1e3} um and ${Math.round(worstTurn * 1e6)} urad from its authored pose');
        check(worst < 1e-6 && worstTurn < 1e-6,
          'the frame stays at its authored pose on $label at $seconds s: $worstId ${worst * 1e6} um, ${worstTurn * 1e6} urad');
        final drawn = printerFrameDeparture(rendered);
        check(drawn.distance < 1e-6 && drawn.angle < 1e-6,
          'the rendered frame is square and closed on $label at $seconds s: '
          + '${drawn.distanceMember} ${drawn.distance * 1e6} um, ${drawn.angleMember} ${drawn.angle * 1e6} urad');
      }
      simulation.dispose();
      session.dispose();
    }
  }

  /**
   * How far the printer's frame members are from where the frame's own structure puts them, read from `shown` (scene id to the
   * part's world centre in metres and its rotation as x, y, z, w), not from the poses the artifact carries. Every member is square to
   * the world; each ring is level, its sides run along y between its crosses and its crosses along x between its sides; the posts
   * stand vertical at the corners where a side and a cross meet, halfway between the rings; the base plate lies flat at the bottom
   * ring's centre. An extrusion's length is its local z (`AxisBuilder.orient`'s `along`), as is the plate's normal.
   */
  static function printerFrameDeparture(shown:Map<String, {position:Array<Float>, rotation:Array<Float>}>):{
    distance:Float,
    distanceMember:String,
    angle:Float,
    angleMember:String
  } {
    final result = {distance: 0.0, distanceMember: "", angle: 0.0, angleMember: ""};
    function part(id:String) {
      final item = shown.get("project:" + id);
      if (item == null) throw 'the frame member "$id" is not shown';
      return item;
    }
    function centre(id:String, axis:Int):Float return part(id).position[axis];
    function at(id:String, axis:Int, wanted:Float):Void {
      final distance = Math.abs(centre(id, axis) - wanted);
      if (distance > result.distance) {
        result.distance = distance;
        result.distanceMember = id;
      }
    }
    function turned(id:String, local:Int):materia.spatial.Vec3 {
      final r = part(id).rotation;
      return materia.spatial.Quat(r[0], r[1], r[2], r[3]).rotate(materia.spatial.Vec3(local == 0 ? 1 : 0,
        local == 1 ? 1 : 0,
        local == 2 ? 1 : 0));
    }
    function angled(id:String, angle:Float):Void if (angle > result.angle) {
      result.angle = angle;
      result.angleMember = id;
    }
    // Square to the world: each local axis lies along some world axis.
    function square(id:String):Void for (local in 0...3) {
      final v = turned(id, local);
      angled(id, Math.acos(Math.min(1.0, Math.max(Math.abs(v.x), Math.max(Math.abs(v.y), Math.abs(v.z))))));
    }
    function along(id:String, world:Int):Void {
      final v = turned(id, 2);
      angled(id, Math.acos(Math.min(1.0, Math.abs(if (world == 0) v.x else if (world == 1) v.y else v.z))));
    }
    for (level in ["Bottom", "Top"]) {
      final left = 'side${level}Left',
        right = 'side${level}Right',
        front = 'cross${level}Front',
        rear = 'cross${level}Rear';
      final z = centre(front, 2);
      for (id in [left, right]) {
        square(id);
        along(id, 1);
        at(id, 2, z);
        at(id, 1, (centre(front, 1) + centre(rear, 1)) / 2);
      }
      for (id in [front, rear]) {
        square(id);
        along(id, 0);
        at(id, 2, z);
        at(id, 0, (centre(left, 0) + centre(right, 0)) / 2);
      }
    }
    for (side in ["Left", "Right"]) {
      for (end in ["Front", "Rear"]) {
        final post = 'post$side$end';
        square(post);
        along(post, 2);
        at(post, 0, centre('sideBottom$side', 0));
        at(post, 0, centre('sideTop$side', 0));
        at(post, 1, centre('crossBottom$end', 1));
        at(post, 1, centre('crossTop$end', 1));
        at(post, 2, (centre('crossBottom$end', 2) + centre('crossTop$end', 2)) / 2);
      }
    }
    square("basePlate");
    along("basePlate", 2);
    at("basePlate", 0, (centre("sideBottomLeft", 0) + centre("sideBottomRight", 0)) / 2);
    at("basePlate", 1, (centre("crossBottomFront", 1) + centre("crossBottomRear", 1)) / 2);
    return result;
  }

  /**
   * The printer's bed under its own weight on MuJoCo, at two physics steps (RF13). The device powers on where the machine
   * stands and its three screw steppers hold the bed there; the z screws are rigid couplings (a trapezoidal thread has no
   * stiffness), so the bed hangs by its weight over the steppers' hold through the screws (`bedHold`, about a micrometre),
   * within a tenth of it, and does not creep between 1 s and 100 s.
   */
  public static function checkPrinterSag(_root:String):Void {
    for (dt in [0.01, 0.0025]) {
      final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final definition = session.projectAssemblyDefinition;
      final physical = session.projectPhysical;
      if (definition == null || physical == null) throw "the printer has no assembly";
      final model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
      final world = RobotWorld();
      final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      simulation.setTimestep(dt);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "the printer builds: " + simulation.error);
      final bed = model.links.indexOf([for (joint in model.joints) if (joint.id == "z") joint][0].child);
      // The bed's height as built (where the device powers on and its motors hold it), then at 0.1, 1, 3, 10, 30 and 100 s.
      final built = simulation.physicalLinkPosition(0, bed)[2];
      final heights:Array<Float> = [];
      final marks = [0.1, 1.0, 3.0, 10.0, 30.0, 100.0];
      var tick = 0;
      for (mark in marks) {
        while (tick * dt < mark - 1e-9) {
          simulation.step();
          tick++;
        }
        heights.push(simulation.physicalLinkPosition(0, bed)[2]);
      }
      final held = bedHold(model);
      final hang = built - heights[1];
      final creep = heights[1] - heights[5];
      println('printer sag: step ${dt * 1000} ms: the bed is, against its height as built, ' + [for (k in 0
        ...marks.length) '${marks[k]} s: ${Math.fround((heights[k] - built) * 1e8) / 100} um'].join(", ")
        + '; derived ${held.text}');
      check(Math.abs(hang - held.sag) <= 0.1 * held.sag,
        'the bed hangs by its weight over its motors\' hold at a ${dt * 1000} ms step: ${hang * 1e6} um, derived ${held.text}');
      check(Math.abs(creep) < 1e-7,
        'the bed does not creep between 1 s and 100 s at a ${dt * 1000} ms step: ${creep * 1e6} um');
      simulation.dispose();
      session.dispose();
    }
  }

  /**
   * SmallTab, the project's small print, on `backend`: printed to the end and measured (its volume and box in the tab's
   * own square, the nozzle's largest distance from the commanded one). Without a reference it is the ideal print the
   * regression checks hold exactly; with one (the deterministic print) the physical print is compared to it.
   */
  public static function checkPrinterTab(_root:String, backend:Int, ?reference:PartRun):PartRun {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final definition = session.projectAssemblyDefinition;
    final physical = session.projectPhysical;
    if (definition == null || physical == null) throw "the printer has no assembly";
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(backend);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the printer builds: " + simulation.error);
    final player = PrintSessionProvider.player(simulation);
    final job = PrintJobCapability.of(EditorMachineDocument.of(session));
    if (player == null || job == null) throw "the printer has no print player";
    checkPrinterFeedOverride(player);
    player.showPrint = false;
    player.stockSpacing = 0.00005;
    final dt = simulation.timestep;
    var ticks = 0;
    final limit = Math.round(1500.0 / dt);
    final wall = std.time.Clock.unixTime();
    while (player.passes == 0 && player.failure == null && ticks++ < limit) simulation.step();
    check(player.failure == null, "the printer prints the tab: " + player.failure);
    check(player.passes == 1, 'the tab is done in ${ticks * dt} s');
    final laid = player.stock;
    if (laid == null) throw "the tab print laid no material";
    final tab = measurePrinted(laid.stock, 0.105, 0.115, 0.105, 0.115, 0.0005, laid.center);
    final run:PartRun = {
      volume: tab.volume,
      low: tab.low,
      high: tab.high,
      deviation: player.nozzleDeviation,
      deviationAt: player.nozzleDeviationAt,
      printSeconds: ticks * dt,
      wallSeconds: std.time.Clock.unixTime() - wall,
      stretch: stretchModel(model).bound
    };
    final label = backend == ApplicationSimulation.MUJOCO ? "MuJoCo" : "deterministic";
    println('printer tab on $label: printed in ${run.printSeconds.roundTo(1)} s (${run.wallSeconds.roundTo(1)} s wall, ${(run.printSeconds / run.wallSeconds).roundTo(1)}x real time), '
      + '${Math.fround(run.volume * 1e10) / 10} mm^3, spans ${[for (a in 0...3) Math.round(run.low[a] * 1e6)]}..${[for (a in 0...3) Math.round(run.high[a] * 1e6)]} um, '
      + 'nozzle at most ${Math.round(run.deviation * 1e6)} um from where its pulleys put it (the drive stretch) at ${run.deviationAt.roundTo(1)} s');
    if (reference != null) {
      final bound = run.stretch;
      final raster = laid.stock.lattice.spacing;
      final wallArea = 40.0 * 1.2 * 1e-6;
      final mm = 1000.0;
      final dVolume = run.volume - reference.volume;
      println('printer tab physical against Test reference: volume ${Math.fround(dVolume * 1e10) / 10} mm^3 (${Math.fround(dVolume / reference.volume * 1e4) / 100} %), '
        + 'box low ${[for (a in 0...3) Math.round((run.low[a] - reference.low[a]) * 1e6)]} high ${[for (a in 0...3) Math.round((run.high[a] - reference.high[a]) * 1e6)]} um; '
        + 'nozzle ${Math.round(run.deviation * 1e6)} um at G-code line ${player.nozzleDeviationLine} (${player.nozzleDeviationDetail}) (derived bound ${Math.round(bound * 1e6)} um from ${stretchModel(model).text})');
      check(run.deviation <= bound,
        'the physical nozzle stays within the belt stretch of where its pulleys put it: ${run.deviation * mm} mm against ${bound * mm}');
      final held = bedHold(model);
      println('printer tab: the bed hangs at most ${held.text} below where its motors hold it');
      check(Math.abs(run.low[2] - reference.low[2]) <= held.sag + raster
        && Math.abs(run.high[2] - reference.high[2]) <= held.sag + raster,
        'the bed stands where its motors hold it, within their static error (${held.text}) and a ray spacing: ${(run.low[2] - reference.low[2]) * mm} and ${(run.high[2] - reference.high[2]) * mm} mm');
      check(Math.abs(dVolume) <= wallArea * bound,
        'the physical tab holds ${run.volume * 1e9} mm^3 against the Test reference ${reference.volume * 1e9}, within the wall area times the stretch');
      for (axis in 0...3) {
        check(Math.abs(run.low[axis] - reference.low[axis]) <= bound + raster
          && Math.abs(run.high[axis] - reference.high[axis]) <= bound + raster,
          'the physical tab spans ${run.low[axis] * mm}..${run.high[axis] * mm} mm on axis $axis, the Test reference ${reference.low[axis] * mm}..${reference.high[axis] * mm}');
      }
    }
    simulation.dispose();
    session.dispose();
    return run;
  }

  /**
   * How far the bed hangs below where its motors hold it, derived (RF13): its weight over the stiffness its screws' steppers
   * hold it with, each motor's torque-angle stiffness (`MotorHold`) through its screw, `K x ratio^2`, the three in parallel.
   * A stepper runs open loop, so nothing feeds the weight forward: this is the static error the hold leaves.
   */
  static function bedHold(model:RobotModel):{sag:Float, stiffness:Float, text:String} return axisHold(model, "z");

  /** How far an axis hangs below where its motors hold it under its weight (`bedHold`), for any axis on held screws. */
  static function axisHold(model:RobotModel, axis:String):{sag:Float, stiffness:Float, text:String} {
    var stiffness = 0.0;
    for (coupling in model.couplings) {
      if (coupling.leader == axis) {
        for (actuator in model.actuators) {
          switch actuator.transmission {
            case SimpleTransmission(shaft, _, _) if (shaft == coupling.follower):
              final hold = materia.robot.model.MotorHold.of(model, actuator);
              if (hold != null) stiffness += hold.stiffness * coupling.ratio * coupling.ratio;
            case _:
          }
        }
      }
    }
    final load = materia.robot.model.DriveLoads.forAxis(model, axis, SteadyLoads());
    if (load == null || !(stiffness > 0.0)) throw 'axis $axis has no held drive';
    final weight = Math.abs(load.gravityForce);
    return {
      sag: weight / stiffness,
      stiffness: stiffness,
      text: '${weight.roundTo(2)} N / ${Math.fround(stiffness / 1e4) / 100} MN/m = ${Math.round(weight / stiffness * 1e9)} nm'
    };
  }

  /**
   * Empirical allowance retained while the dynamic response bound is revisited
   * (printer PLAN, RF3). RF12 already uses the least stiffness over travel, so
   * position-independent stiffness no longer justifies this factor. The formula
   * below describes one acceleration step; it does not prove a bound for repeated
   * reversals, coupled modes or finite-step replay. Do not describe 1.1 as derived.
   */
  static inline final STRETCH_MARGIN = 1.1;

  /**
   * The largest stretch a belt pulley can show, derived. A pulley's belt carries both axes of a CoreXY (its rim position is
   * x +- y), so its stretch is the sum of the two axes' deflections, `m a / K` each at its planned acceleration (the motion
   * can ask both at once on a diagonal). A step of acceleration overshoots a damped spring to `1 + exp(-pi z / sqrt(1 - z^2))`
   * times its static deflection (1.73 at the belts' 0.1), the most a plan's acceleration changes can ask. The bound is that
   * times `STRETCH_MARGIN`. The pieces are in `text`.
   */
  static function stretchModel(model:RobotModel):{sum:Float, amplification:Float, bound:Float, text:String} {
    final planning = DeviceBinding.planningModel(model, 40000);
    var sum = 0.0, parts:Array<String> = [];
    for (load in materia.robot.model.DriveLoads.of(model)) {
      if (!(load.stiffness > 0.0)) continue;
      final limits = planning.coupledLimits(load.axis, SteadyLoads(), true);
      final deflection = load.mass * limits.requireAcceleration() / load.stiffness;
      sum += deflection;
      parts.push('${load.axis} ${load.mass.roundTo(2)} kg x ${limits.requireAcceleration().roundTo(2)} m/s^2 / ${Math.round(load.stiffness)} N/m = ${Math.round(deflection * 1e6)} um');
    }
    var damping = Math.POSITIVE_INFINITY;
    for (coupling in model.couplings) {
      if (coupling.stiffness > 0.0) damping = Math.min(damping, coupling.dampingRatio);
    }
    final amplification = 1.0 + (damping < 1.0
      ? Math.exp(-Math.PI * damping / Math.sqrt(1.0 - damping * damping)) : 0.0);
    return {
      sum: sum,
      amplification: amplification,
      bound: sum * amplification * STRETCH_MARGIN,
      text: parts.join(" + ")
        + ' = ${Math.round(sum * 1e6)} um, x ${amplification.roundTo(2)} for overshoot (damping ${damping}), x $STRETCH_MARGIN'
    };
  }

  /**
   * What a printed stock holds in the box `[x0, x1] x [y0, y1]` grown by `margin`: the volume, the extent of the material
   * from the exact ends of the X and Y rays and the Z rays' intervals, and the volume in the ring `margin` .. 3 mm
   * outside (where only the skirt may be). Metres, in the stock's frame shifted to its preview centre: the stock's
   * lattice and the box are both given in the frame of machine coordinates, so the shift is added back.
   */
  static function measurePrinted(stock:materia.stock.Stock,
      x0:Float,
      x1:Float,
      y0:Float,
      y1:Float,
      margin:Float,
      ?shift:Array<Float>):{
        volume:Float,
        low:Array<Float>,
        high:Array<Float>,
        outside:Float
      } {
    final lattice = stock.lattice;
    final offset = shift ?? [0.0, 0.0, 0.0];
    var volume = 0.0, outside = 0.0, area = lattice.spacing * lattice.spacing;
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    final rays = stock.rays(0, 0, lattice.countX, lattice.countY);
    for (j in 0...lattice.countY) {
      for (i in 0...lattice.countX) {
        final intervals = rays[j * lattice.countX + i];
        if (intervals.length == 0) continue;
        final x = lattice.x(i) + offset[0], y = lattice.y(j) + offset[1];
        final inside = x >= x0 - margin && x <= x1 + margin && y >= y0 - margin && y <= y1 + margin;
        var length = 0.0;
        for (interval in intervals) length += interval.hi - interval.lo;
        if (inside) {
          volume += length * area;
          low[2] = Math.min(low[2], intervals[0].lo + offset[2]);
          high[2] = Math.max(high[2], intervals[intervals.length - 1].hi + offset[2]);
        } else if (x >= x0 - 1.5e-3 && x <= x1 + 1.5e-3 && y >= y0 - 1.5e-3 && y <= y1 + 1.5e-3)
          outside += length * area;
      }
    }
    // The extent in x and y from the rays along them, whose interval ends are exact.
    final xRays = stock.rays(0, 0, lattice.countY, lattice.countZ, materia.stock.StockAxis.X);
    for (k in 0...lattice.countZ) {
      for (j in 0...lattice.countY) {
        final intervals = xRays[k * lattice.countY + j];
        final y = lattice.y(j) + offset[1];
        if (intervals.length == 0 || y < y0 - margin || y > y1 + margin) continue;
        for (interval in intervals) {
          final lo = interval.lo + offset[0], hi = interval.hi + offset[0];
          if (hi < x0 - margin || lo > x1 + margin) continue;
          low[0] = Math.min(low[0], lo);
          high[0] = Math.max(high[0], hi);
        }
      }
    }
    final yRays = stock.rays(0, 0, lattice.countX, lattice.countZ, materia.stock.StockAxis.Y);
    for (k in 0...lattice.countZ) {
      for (i in 0...lattice.countX) {
        final intervals = yRays[k * lattice.countX + i];
        final x = lattice.x(i) + offset[0];
        if (intervals.length == 0 || x < x0 - margin || x > x1 + margin) continue;
        for (interval in intervals) {
          final lo = interval.lo + offset[1], hi = interval.hi + offset[1];
          if (hi < y0 - margin || lo > y1 + margin) continue;
          low[1] = Math.min(low[1], lo);
          high[1] = Math.max(high[1], hi);
        }
      }
    }
    return {volume: volume, low: low, high: high, outside: outside};
  }

  /** The same geometric oracle for device execution and commanded deposition. */
  public static function checkPrintedCubeGeometry(laid:PrintingStock,
      job:SceneArtifactPrinting,
      height:Float,
      solid:Bool,
      absolute:Bool):{
        cube:{volume:Float, low:Array<Float>, high:Array<Float>, outside:Float},
        fed:Float,
        cad:Float,
        holeDiameter:Float,
        holeOffCentre:Float,
        holePoints:Int
      } {
    final cube = measurePrinted(laid.stock, 0.100, 0.120, 0.100, 0.120, 0.0005, laid.center);
    final tall = height * 1e-3;
    final fed = programFilament(job.source) * 1e-3 * Math.PI * job.filamentDiameter * job.filamentDiameter / 4.0;
    final cad = (20.0 * 20.0 * height - Math.PI * 3.0 * 3.0 * height) * 1e-9;
    check(Math.abs(laid.deposited - fed) <= 0.02 * fed,
      'the print laid ${laid.deposited * 1e9} mm^3 in ${laid.beads} beads for ${fed * 1e9} mm^3 of filament');
    check(cube.volume <= laid.deposited && cube.volume >= 0.9 * laid.deposited,
      'the cube holds ${cube.volume * 1e9} mm^3 of the ${laid.deposited * 1e9} laid');
    if (absolute) {
      if (solid) {
        check(Math.abs(cube.volume - cad) <= 0.03 * cad,
          'the solid cube holds ${cube.volume * 1e9} mm^3, its CAD volume is ${cad * 1e9}');
      }
      else {
        check(cube.volume < cad && cube.volume > 0.25 * cad,
          'the sparse cube holds ${cube.volume * 1e9} mm^3 of its solid CAD volume ${cad * 1e9}');
      }
      for (axis in 0...3) {
        final wanted = [[0.100, 0.120], [0.100, 0.120], [0.0, tall]][axis];
        check(Math.abs(cube.low[axis] - wanted[0]) <= 0.0002 && Math.abs(cube.high[axis] - wanted[1]) <= 0.0002,
          'the cube spans ${cube.low[axis] * 1000}..${cube.high[axis] * 1000} mm on axis $axis, CAD ${wanted[0] * 1000}..${wanted[1] * 1000}');
      }
      check(cube.outside <= 1e-12, 'nothing is laid next to the cube but the skirt: ${cube.outside * 1e9} mm^3');
    }
    // The hole: every wall point that the X and the Y rays crossing it meet, over the middle half of the part's height
    // (a ray's interval ends are exact, so each is a point of the printed wall), fitted with a circle by least squares.
    // Its centre is the part's centre (0.110, 0.110) plus the hole's offset (2, -1) mm.
    final holeX = 0.112, holeY = 0.109, holeRadius = 0.003;
    final lattice = laid.stock.lattice;
    final holeWall:Array<Array<Float>> = [];
    function wallOn(across:Array<materia.stock.StockInterval>, offset:Float, centre:Float, other:Float,
        alongX:Bool):Void {
      for (index in 0...across.length - 1) {
        final from = across[index].hi + offset;
        final to = across[index + 1].lo + offset;
        if (from < centre && to > centre) {
          holeWall.push(alongX ? [from, other] : [other, from]);
          holeWall.push(alongX ? [to, other] : [other, to]);
        }
      }
    }
    final kLow = Math.round((tall / 4.0 - laid.center[2] - lattice.originZ) / lattice.spacing);
    final kHigh = Math.round((3.0 * tall / 4.0 - laid.center[2] - lattice.originZ) / lattice.spacing);
    // Only rays that pass through the hole (a ray beyond it could find a gap of the sparse infill instead).
    final reach = Math.floor(holeRadius / lattice.spacing) - 1;
    final jCentre = Math.round((holeY - laid.center[1] - lattice.originY) / lattice.spacing);
    final iCentre = Math.round((holeX - laid.center[0] - lattice.originX) / lattice.spacing);
    for (k in kLow...kHigh + 1) {
      for (d in -reach...reach + 1) {
        final y = lattice.originY + (jCentre + d) * lattice.spacing + laid.center[1];
        final x = lattice.originX + (iCentre + d) * lattice.spacing + laid.center[0];
        wallOn(laid.stock.ray(jCentre + d, k, materia.stock.StockAxis.X), laid.center[0], holeX, y, true);
        wallOn(laid.stock.ray(iCentre + d, k, materia.stock.StockAxis.Y), laid.center[1], holeY, x, false);
      }
    }
    // x^2 + y^2 + D x + E y + F = 0 by least squares (Kasa), solved by its normal equations.
    final m = [for (_ in 0...3) [0.0, 0.0, 0.0, 0.0]];
    for (point in holeWall) {
      final u = point[0] - holeX, v = point[1] - holeY, rhs = -(u * u + v * v);
      final row = [u, v, 1.0];
      for (a in 0...3) {
        for (b in 0...3) m[a][b] += row[a] * row[b];
        m[a][3] += row[a] * rhs;
      }
    }
    for (pivot in 0...3) {
      for (r in 0...3) {
        if (r != pivot) {
          final f = m[r][pivot] / m[pivot][pivot];
          for (c in 0...4) m[r][c] -= f * m[pivot][c];
        }
      }
    }
    final dCoef = m[0][3] / m[0][0], eCoef = m[1][3] / m[1][1], fCoef = m[2][3] / m[2][2];
    final holeDiameter = 2.0 * Math.sqrt(dCoef * dCoef / 4.0 + eCoef * eCoef / 4.0 - fCoef);
    final holeOffCentre = Math.sqrt(dCoef * dCoef + eCoef * eCoef) / 2.0;
    check(holeWall.length > 100, 'the hole has a printed holeWall to measure: ${holeWall.length} points');
    if (absolute) {
      check(Math.abs(holeDiameter - 0.006) <= 0.0003, 'the hole measures ${holeDiameter * 1000} mm across, CAD 6');
      check(holeOffCentre <= 0.0002, 'the hole is ${holeOffCentre * 1e6} um from where CAD has it');
    }
    return {
      cube: cube,
      fed: fed,
      cad: cad,
      holeDiameter: holeDiameter,
      holeOffCentre: holeOffCentre,
      holePoints: holeWall.length
    };
  }

  public static function checkPrinterCube(_root:String,
      project:String,
      height:Float,
      solid:Bool,
      backend:Int = ApplicationSimulation.DETERMINISTIC,
      ?reference:CubeRun):CubeRun {
    final absolute = reference == null;
    final bytes = switch project {
      case "cube": CoreXyPrinterPreviewFixture.cube();
      case "cube-short": CoreXyPrinterPreviewFixture.cubeShort();
      case _: throw 'Unknown printer fixture project: $project';
    };
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(bytes);
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(backend);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the cube printer builds: " + simulation.error);
    final player = PrintSessionProvider.player(simulation);
    final job = PrintJobCapability.of(EditorMachineDocument.of(session));
    if (player == null || job == null) throw "the cube printer has no print player";
    player.showPrint = false;
    // Half a tenth of a millimetre between rays keeps a bead of 0.4 mm to eight and the hole's diameter to a tenth.
    player.stockSpacing = 0.00005;
    final dt = simulation.timestep;
    var ticks = 0;
    final limit = Math.round(3600.0 / dt);
    final wall = std.time.Clock.unixTime();
    // The physical carriage (the x joint's link), not the device's view of it: the simulation must move the machine.
    final definition = session.projectAssemblyDefinition;
    final physical = session.projectPhysical;
    if (definition == null || physical == null) throw "the cube printer has no assembly";
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
    final carriageLink = model.links.indexOf([for (joint in model.joints) if (joint.id == "x") joint][0].child);
    var carriageLow = Math.POSITIVE_INFINITY;
    var carriageHigh = Math.NEGATIVE_INFINITY;
    while (player.passes == 0 && player.failure == null && ticks++ < limit) {
      simulation.step();
      if (ticks % 50 == 0) {
        final at = simulation.physicalLinkPosition(0, carriageLink)[0];
        carriageLow = Math.min(carriageLow, at);
        carriageHigh = Math.max(carriageHigh, at);
      }
      if (ticks % 10000 == 0)
        println('printer $project: ${ticks * dt} s, layer ${player.layer} of ${player.layerCount}, ${(std.time.Clock.unixTime() - wall).roundTo(1)} s wall');
    }
    check(player.failure == null, "the printer prints the cube: " + player.failure);
    check(player.passes == 1, 'the cube is done in ${ticks * dt} s (limit ${limit * dt} s)');
    // A device drives the motor pulleys; on a backend whose couplings are ideal it drives the carriage too (with springs
    // the belts carry it), so the physical carriage crosses the cube, not only the device's reconstruction of it.
    check(carriageHigh - carriageLow > 0.015,
      'the physical carriage crosses the cube: ${(carriageHigh - carriageLow) * 1000} mm');
    final laid = player.stock;
    if (laid == null) throw "the cube print laid no material";
    final measured = checkPrintedCubeGeometry(laid, job, height, solid, absolute);
    final cube = measured.cube;
    final fed = measured.fed;
    final cad = measured.cad;
    final holeDiameter = measured.holeDiameter;
    final holeOffCentre = measured.holeOffCentre;
    final holePoints = measured.holePoints;
    println('printer $project${absolute ? "" : " on MuJoCo"}: printed in ${(ticks * dt).roundTo(1)} s (${(std.time.Clock.unixTime() - wall).roundTo(1)} s wall), '
      + '${Math.fround(cube.volume * 1e10) / 10} mm^3 in the cube of ${Math.fround(laid.deposited * 1e10) / 10} laid for ${Math.fround(fed * 1e10) / 10} fed (CAD ${Math.fround(cad * 1e10) / 10}, '
      + '${Math.fround((cube.volume / cad - 1.0) * 1000) / 10} %), spans '
      + '${Math.fround(cube.low[0] * 1e4) / 10}..${Math.fround(cube.high[0] * 1e4) / 10} x ${Math.fround(cube.low[1] * 1e4) / 10}..${Math.fround(cube.high[1] * 1e4) / 10} x '
      + '${Math.fround(cube.low[2] * 1e4) / 10}..${Math.fround(cube.high[2] * 1e4) / 10} mm (to the um: ${[for (a in 0...3) Math.round(cube.low[a] * 1e6)]}..${[for (a in 0...3) Math.round(cube.high[a] * 1e6)]}), '
      + 'hole ${Math.round(holeDiameter * 1e6)} um across, ${Math.round(holeOffCentre * 1e6)} um off its CAD centre (${holePoints} holeWall points), '
      + '${laid.beads} beads laid in ${player.depositSeconds.roundTo(1)} s');
    final run:CubeRun = {
      volume: cube.volume,
      low: cube.low,
      high: cube.high,
      holeDiameter: holeDiameter,
      holeOffCentre: holeOffCentre,
      deviation: player.nozzleDeviation,
      deviationAt: player.nozzleDeviationAt,
      printSeconds: ticks * dt,
      wallSeconds: std.time.Clock.unixTime() - wall,
      stretch: stretchModel(model).bound
    };
    if (reference != null) {
      // The physical part against the Test reference. Everything the belts do to the nozzle is within the stretch their springs
      // allow, m a / K at the print's accelerations, times STRETCH_MARGIN, and a measurement's raster spacing on top.
      final bound = run.stretch;
      final raster = laid.stock.lattice.spacing;
      final dVolume = run.volume - reference.volume;
      final wallArea = (80.0 + Math.PI * 6.0) * height * 1e-6;
      final mm = 1000.0;
      println('printer $project physical against Test reference: volume ${Math.fround(dVolume * 1e10) / 10} mm^3 (${Math.fround(dVolume / reference.volume * 1e4) / 100} %), '
        + 'box low ${[for (a in 0...3) Math.round((run.low[a] - reference.low[a]) * 1e6)]} high ${[for (a in 0...3) Math.round((run.high[a] - reference.high[a]) * 1e6)]} um, '
        + 'hole ${Math.round((run.holeDiameter - reference.holeDiameter) * 1e6)} um wider and ${Math.round((run.holeOffCentre - reference.holeOffCentre) * 1e6)} um further off centre, '
        + 'nozzle ${Math.round(run.deviation * 1e6)} um from where its pulleys put it at ${run.deviationAt.roundTo(1)} s, G-code line ${player.nozzleDeviationLine} (${player.nozzleDeviationDetail}) (derived bound ${Math.round(bound * 1e6)} um from ${stretchModel(model).text}); '
        + '${run.printSeconds.roundTo(1)} s printed in ${run.wallSeconds.roundTo(1)} s wall, ${(run.printSeconds / run.wallSeconds).roundTo(1)}x real time (Test reference: ${(reference.printSeconds / reference.wallSeconds).roundTo(1)}x)');
      check(run.deviation <= bound,
        'the physical nozzle stays within the belt stretch of where its pulleys put it: ${run.deviation * mm} mm against ${bound * mm}');
      final held = bedHold(model);
      check(Math.abs(run.low[2] - reference.low[2]) <= held.sag + raster
        && Math.abs(run.high[2] - reference.high[2]) <= held.sag + raster,
        'the bed stands where its motors hold it, within their static error (${held.text}) and a ray spacing: ${(run.low[2] - reference.low[2]) * mm} and ${(run.high[2] - reference.high[2]) * mm} mm');
      check(Math.abs(dVolume) <= wallArea * bound,
        'the physical cube holds ${run.volume * 1e9} mm^3 against the Test reference ${reference.volume * 1e9}, within the wall area times the stretch');
      for (axis in 0...3) {
        check(Math.abs(run.low[axis] - reference.low[axis]) <= bound + raster
          && Math.abs(run.high[axis] - reference.high[axis]) <= bound + raster,
          'the physical cube spans ${run.low[axis] * mm}..${run.high[axis] * mm} mm on axis $axis, the Test reference ${reference.low[axis] * mm}..${reference.high[axis] * mm}');
      }
      check(Math.abs(run.holeDiameter - reference.holeDiameter) <= bound
        && Math.abs(run.holeOffCentre - reference.holeOffCentre) <= bound,
        'the physical hole measures ${run.holeDiameter * mm} mm, ${run.holeOffCentre * mm} mm off centre; the Test reference ${reference.holeDiameter * mm}, ${reference.holeOffCentre * mm}');
    }
    simulation.dispose();
    session.dispose();
    return run;
  }

  /**
   * Input shaping on the printer in the shared simulation (MuJoCo, through the virtual device): a 50 mm move along x with the
   * job's shapers and without them. The shaped move is the same move delayed by the shapers' mean delay and ending their tail
   * later, and the carriage ends where it was sent, to within one microstep of the belt (12.5 um). The belts are springs of
   * damping ratio 0.1 in MuJoCo (they state it), so the carriage swings there after the plain move, at the belts' frequency
   * (about 53 Hz on x). The shaped move leaves it at least five times less shaking, at the shapers' design frequency and ten
   * percent either side of it, as the printing gate's analytic acceptance says (PLAN, AM12 and AM5b belt damping).
   */
  public static function checkPrinterShaping(root:String):Void {
    for (start in [0.03, 0.085, 0.14]) checkPrinterShapingAt(root, start);
  }

  static function checkPrinterShapingAt(_root:String, start:Float):Void {
    final ends:Array<Float> = [];
    final finishes:Array<Int> = [];
    final rings:Array<Float> = [];
    final swings:Array<Int> = [];
    var step = 0.0;
    // The move plain, shaped for the belts' frequency, and shaped for a frequency ten percent off either way.
    final variants = [
      {shaped: false, detune: 1.0},
      {shaped: true, detune: 1.0},
      {shaped: true, detune: 0.9},
      {shaped: true, detune: 1.1}
    ];
    for (variant in variants) {
      final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
      final job = MachineJobs.printJob(generated);
      if (job == null || job.shaping == null) throw "the printer example states no input shapers";
      if (!variant.shaped) job.shaping = null;
      else for (shaper in job.shaping) shaper.frequency *= variant.detune;
      // Only motion: a move to the start, a pause, then the 50 mm move that is measured; no heating, no extrusion.
      job.source = 'G21\nG90\nM83\nG0 X${start*1000} Y30 F9000\nG4 P1000\nG1 X${(start+0.05)*1000} Y30 F9000\n';
      final session = ProjectDocumentSession(false);
      session.openGeneratedProject(generated, null);
      final definition = session.projectAssemblyDefinition;
      final physical = session.projectPhysical;
      if (definition == null || physical == null) throw "the printer has no assembly";
      final model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
      final world = RobotWorld();
      final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      // A tick of a millisecond: the carriage rings at 53 Hz, which a tick of 10 ms cannot see.
      simulation.setTimestep(0.001);
      check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        "the printer builds: " + simulation.error);
      final player = PrintSessionProvider.player(simulation);
      if (player == null) throw "the printer has no print player";
      var x = -1;
      for (index in 0...model.joints.length) {
        if (model.joints[index].id == "x") x = index;
      }
      final dt = simulation.timestep;
      var ticks = 0;
      final limit = Math.round(30.0 / dt);
      var finished = -1;
      // The carriage, once the plan's setpoint has arrived at X ${(start+0.05)*1000} mm (the machine's x is the nozzle's distance from the
      // bed's middle in the assembly, 110 mm less than the machine's), and for 0.3 s after.
      final carriageLink = model.links.indexOf(model.joints[x].child);
      final carriage:Array<Float> = [];
      final pathPoints:Array<Array<Float>> = [];
      var arrived = false;
      var origin:Null<Array<Float>> = null;
      while (ticks++ < limit && player.failure == null && finished < 0) {
        simulation.step();
        final frame = world.snapshot().robots()[0];
        if (origin == null
          && Math.abs(frame.setpointPositions.get(x) + 0.110 - start) < 1e-9) {
          origin =
            simulation.physicalLinkPosition(0,
            carriageLink);
        }
        if (!arrived && Math.abs(frame.setpointPositions.get(x) + 0.110 - (start + 0.05)) < 1e-9) arrived = true;
        if (arrived) {
          carriage.push(frame.positions.get(x) + 0.110);
          pathPoints.push(simulation.physicalLinkPosition(0, carriageLink));
        }
        if (player.passes == 1) finished = ticks;
      }
      check(player.failure == null, "the move runs: " + player.failure);
      check(finished > 0, "the move completes");
      for (_ in 0...Math.round(0.3 / dt)) {
        simulation.step();
        carriage.push(world.snapshot().robots()[0].positions.get(x) + 0.110);
        pathPoints.push(simulation.physicalLinkPosition(0, carriageLink));
      }
      ends.push(carriage[carriage.length - 1]);
      finishes.push(finished);
      step = dt;
      // What is left shaking: how far the carriage strays from where it settles in the 150 ms after the setpoint arrives.
      // The carriage as physics has it, along the way it settles from where it was when the setpoint arrived.
      final last = pathPoints[pathPoints.length - 1];
      check(origin != null, 'the carriage is seen at X ${start*1000} mm');
      final direction = [for (axis in 0...3) last[axis] - Present.of(origin)[axis]];
      final length = Math.sqrt(direction[0] * direction[0] + direction[1] * direction[1] + direction[2] * direction[2]);
      final along = [for (point in pathPoints)(direction[0]
        * (point[0] - last[0]) + direction[1] * (point[1] - last[1]) + direction[2] * (point[2] - last[2]))
        / Math.max(length,
        1e-9)];
      final tail = Math.round(0.05 / dt);
      var settled = 0.0;
      var ringing = 0.0;
      for (index in along.length - tail...along.length) settled += along[index] / tail;
      for (index in 0...Math.round(0.15 / dt)) ringing = Math.max(ringing, Math.abs(along[index] - settled));
      // How often the carriage passes through where it settles: a spring that rings does, one that creeps does not.
      var crossings = 0;
      for (index in 1...Math.round(0.3 / dt)) {
        if ((along[index] - settled) * (along[index - 1] - settled)
          < 0.0) {
          crossings++;
        }
      }
      swings.push(crossings);
      rings.push(ringing);
      simulation.dispose();
      session.dispose();
    }
    for (end in ends) {
      check(Math.abs(end - (start + 0.05)) <= 20e-6,
        'every move ends at X ${(start+0.05)*1000} mm: ${[for (value in ends) value * 1000].join(", ")} mm');
    }
    // The belts' damping ratio rides into the simulation (the printer's states 0.1): the carriage, which the device leaves to
    // the belts, swings through its rest position instead of creeping to it, at the belts' frequency (the gate's analytic
    // check and the simulation agree on the plant). A shaper at that frequency, and one ten percent either side of it,
    // leave at least five times less of that swing.
    check(rings[0] > 100e-6 && swings[0] >= 2,
      'the plain move leaves the carriage swinging in MuJoCo: ${rings[0] * 1e6} um, ${swings[0]} crossings');
    for (index in 1...variants.length) {
      check(rings[index] * 5.0 <= rings[0],
        'shaped at ${Math.round(variants[index].detune * 100)} % of the belts\' frequency the carriage swings '
        + '${rings[index] * 1e6} um, the plain move ${rings[0] * 1e6} um: under 5x less');
    }
    final later = (finishes[1] - finishes[0]) * step;
    // Kernel timing is checked exactly by the trajectory tests. This completion time also includes
    // two controller admissions and settling; it is not just one impulse kernel's tail.
    check(later > 0.0,
      'the shaped move completes ${later * 1000} ms after the plain one (the shapers\' delay and tail)');
    println('printer shaping: the moves end within ${Math.fround(Math.max(Math.max(Math.abs(ends[0] - (start+0.05)), Math.abs(ends[1] - (start+0.05))), Math.max(Math.abs(ends[2] - (start+0.05)), Math.abs(ends[3] - (start+0.05)))) * 1e7) / 10} um of X ${(start+0.05)*1000} mm in MuJoCo; '
      + 'the shaped one completes ${Math.round(later * 1000)} ms later; the carriage swings ${Math.round(rings[0] * 1e6)} um plain and ${Math.round(rings[1] * 1e6)} um shaped '
      + '(${Math.round(rings[0] / Math.max(rings[1], 1e-9))}x less; ${Math.round(rings[2] * 1e6)} um at -10 %, ${Math.round(rings[3] * 1e6)} um at +10 %), ${swings[0]} crossings plain');
  }

  /** A machine past the model's travel holds the model at its limit, says so once, and stopping restores the design pose. */
  static function checkMirrorLimits(session:ProjectDocumentSession):Void {
    final job = PrintJobCapability.of(EditorMachineDocument.of(session));
    final definition = session.projectAssemblyDefinition;
    if (job == null || definition == null) throw "the printer project has no print to mirror";
    function at(id:String):Float {
      final state = session.projectAssemblyState;
      if (state != null) {
        for (joint in state.jointCoordinates) {
          if (joint.joint == id) return joint.value;
        }
      }
      throw 'no joint $id';
    }
    final driven = job.axes.concat([job.extruder]);
    final design = [for (id in driven) at(id)];
    var upper:Null<Float> = null;
    for (joint in definition.joints) {
      if (joint.id == job.axes[0]) upper = joint.limits.upper;
    }
    if (upper == null) throw "the printer's X axis has no upper limit";
    function status(x:Float):MoonrakerStatus {
      final cold = materia.process.moonraker.MoonrakerStatus.MoonrakerHeater(temperature: 20.0, target: 0.0);
      return MoonrakerStatus({
        state: "printing",
        filename: "part.gcode",
        progress: 0.5,
        position: [x, 20.0, 5.0, 3.0],
        velocity: 0.0,
        extruderVelocity: 0.0,
        queuedPosition: [x, 20.0, 5.0, 3.0],
        extruder: cold,
        bed: cold,
        message: ""
      });
    }
    final mirror = PrinterMirror(EditorMachineDocument.of(session));
    final first = mirror.follow(status(1.0e5));
    check(first != null && first.contains(job.axes[0]) && at(job.axes[0]) == upper,
      'an axis past its travel stays at the limit and is told: $first');
    check(mirror.follow(status(1.0e5)) == null, "the limit is told once");
    check(mirror.follow(status(30.0)) == null && at(job.axes[0]) < upper, "back in range the model follows again");
    mirror.restore();
    for (index in 0...driven.length) {
      check(at(driven[index]) == design[index],
        'the design pose of ${driven[index]} is back');
    }
  }

  /**
   * The editor's link to a printer: the print is sent to a Moonraker (a fake on a real socket) and started, and the
   * printer model follows the machine over the WebSocket subscription, each update putting the model's axes and
   * extruder where the nozzle is (`motion_report.live_position`, not the end of the queued moves), so the twin is
   * exactly the machine's state after the one update. Then a Klipper config is installed: uploaded, the firmware
   * restarted, read back.
   */
  public static function checkPrinterMirror(_root:String):Void {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final job = PrintJobCapability.of(EditorMachineDocument.of(session));
    final definition = session.projectAssemblyDefinition;
    if (job == null || definition == null) throw "the printer project has no print to send";
    check(PrinterMirror.blocked(EditorMachineDocument.of(session), false,
      false) == null && PrinterMirror.blocked(EditorMachineDocument.of(session), true, false) != null
      && PrinterMirror.blocked(EditorMachineDocument.of(session), false, true) != null,
      "the model mirrors the machine unless a simulation or a preview moves it");
    checkMirrorLimits(session);
    final mirror = PrinterMirror(EditorMachineDocument.of(session));
    final runtime = Runtime.start();
    final fake = FakeMoonrakerServer.start(runtime, 36292);
    final link = PrinterLink(runtime.events);
    final seen:Array<MoonrakerStatus> = [];
    link.onStatus = status -> {
      seen.push(status);
      _ = mirror.follow(status);
    };
    check(PrinterLink.parse("printer.local").port == 7125 && PrinterLink.parse("10.0.0.5:80").port == 80,
      "an address is host or host:port");
    check(PrinterLink.parse("[fe80::1]:80").host == "fe80::1"
      && PrinterLink.parse("[fe80::1]:80").port == 80 && PrinterLink.parse("[::1]").port == 7125
      && PrinterLink.parse("::1").host == "::1" && PrinterLink.parse("::1").port == 7125,
      "an IPv6 literal is bracketed with a port, or bare without one");
    check(materia.process.testing.HttpFrames.HttpRequest.authority("fe80::1",
      80) == "[fe80::1]:80" && materia.process.testing.HttpFrames.HttpRequest.authority("a.b",
      80) == "a.b:80",
      "the Host header brackets an IPv6 literal");
    var refused = false;
    try PrinterLink.parse("host:port") catch (_:Exception) refused = true;
    check(refused, "an address with a bad port is refused");
    fake.route = [[10.0, 10.0, 0.2, 0.0], [60.0, 10.0, 0.2, 5.0], [60.0, 60.0, 0.2, 10.0]];
    fake.speed = 30.0;
    link.connect("127.0.0.1:36292");
    function pump(until:() -> Bool, what:String):Void {
      final limit = std.time.Clock.unixTime() + 5.0;
      while (!until() && std.time.Clock.unixTime() < limit && link.error == null) {
        while (runtime.events.poll()) {}
        fake.poll();
        link.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      check(link.error == null, '$what: ${link.error}');
      check(until(), '$what timed out');
    }
    pump(() -> link.connected() && link.status != null, "subscribing");
    link.send("printer.gcode", job.source, true);
    pump(() -> fake.state == "printing", "sending the print");
    check(fake.files.get("printer.gcode") == job.source, "the machine received the program whole");
    pump(() -> seen[seen.length - 1].state == "printing", "the start of the print is pushed");
    // The twin follows: one update of the machine and the model stands exactly where the nozzle is, not where the queue ends.
    final unit = 0.001 / session.assemblyUnitMetres();
    function modelAt(id:String):Float {
      final record = session.projectAssemblyState;
      if (record == null) throw "no assembly state";
      return AssemblyState(Present.of(definition), record).joint(id);
    }
    var worstOff = 0.0;
    var worstExtruder = 0.0;
    var ahead = 0.0;
    for (step in 0...40) {
      final before = seen.length;
      fake.advance(0.05);
      pump(() -> seen.length > before, "update " + step);
      check(seen.length == before + 1, "one advance of the machine is one update");
      final status = seen[seen.length - 1];
      for (axis in 0...3) worstOff = Math.max(worstOff, Math.abs(modelAt(job.axes[axis]) - fake.position[axis] * unit));
      worstExtruder = Math.max(worstExtruder,
        Math.abs(modelAt(job.extruder) * job.gearRadius * 1000.0 - fake.position[3]));
      ahead = Math.max(ahead, Math.abs(modelAt(job.axes[0]) - status.queuedPosition[0] * unit));
    }
    check(worstOff < 1e-9, 'the model is where the nozzle is after each update (off by ${worstOff})');
    check(ahead > 1.0, 'and not where the queued moves end, which is ahead of it (${ahead} units)');
    check(worstExtruder < 1e-6, 'the extruder follows the filament position to ${worstExtruder} mm');
    check(fake.position[0] > 40.0 && fake.state == "printing" && modelAt(job.axes[0]) / unit > 10.0,
      "the toolhead went somewhere and the model with it");
    link.pause();
    pump(() -> fake.state == "paused", "pause");
    link.resume();
    pump(() -> fake.state == "printing", "resume");
    link.cancel();
    pump(() -> fake.state == "cancelled", "cancel");
    pump(() -> seen[seen.length - 1].state == "cancelled", "the cancel is mirrored");
    // A Klipper config goes to the machine and is read back.
    final text =
      "[stepper_x]\nrotation_distance: 40\nmicrosteps: 16\n\n[extruder]\nrotation_distance: 22.93\ngear_ratio: 54:18\n";
    link.installConfig("printer.cfg", text, KlipperConfig.parse(text));
    pump(() -> link.configMismatches != null, "installing the config");
    final first = link.configMismatches;
    if (first == null) throw "the install did not finish";
    check(first.length == 0 && fake.configFiles.get("printer.cfg") == text && fake.restarts == 1,
      'Klipper runs the config that was sent ($first)');
    fake.deviations.set("extruder/rotation_distance", "23.5");
    link.installConfig("printer.cfg", text, KlipperConfig.parse(text));
    pump(() -> link.configMismatches != null, "installing it again");
    final second = link.configMismatches;
    if (second == null) throw "the second install did not finish";
    check(second.length == 1 && second[0].contains("rotation_distance"),
      'a value Klipper changed is reported ($second)');
    final said = link.errorMessage();
    check(said != null && said.contains("differs"), "and the link says so");
    check(link.summary().contains("hotend"), "beside the state of the machine");
    link.disconnect();
    fake.stop();
    runtime.dispose();
    println('printer link: ${seen.length} updates mirrored, the model exactly at the nozzle, ${ahead.roundTo(1)} units behind the queue end; config install checked');
    session.dispose();
  }

  /**
   * The editor's link when things go wrong, against a fake Moonraker: a refused pause, a stuck upload, a failed print, a
   * config install while printing, a dropped connection, and an address where nothing answers.
   */
  public static function checkPrinterLink():Void {
    final runtime = Runtime.start();
    final fake = FakeMoonrakerServer.start(runtime, 36293);
    final link = PrinterLink(runtime.events);
    final events:Array<String> = [];
    link.onEvent = (text, failed) -> events.push((failed ? "! " : "") + text);
    function pump(until:() -> Bool, what:String, seconds:Float = 5.0):Void {
      final limit = std.time.Clock.unixTime() + seconds;
      while (!until() && std.time.Clock.unixTime() < limit) {
        while (runtime.events.poll()) {}
        fake.poll();
        link.poll(std.time.Clock.unixTime());
        runtime.events.wait(0.001);
      }
      check(until(), '$what timed out: ${link.summary()}');
    }
    function last():String return events.length == 0 ? "" : events[events.length - 1];
    check(link.phase() == PrinterPhase.Disconnected && link.pauseBlocked() != null, "no link, no orders");
    link.connect("127.0.0.1:36293");
    check(link.phase() == PrinterPhase.Connecting && link.connecting() && !link.connected()
      && link.cancelBlocked() == "The printer has not answered yet.",
      "a link is not connected before the printer answers");
    pump(() -> link.status != null, "connecting");
    pump(() -> link.connected(), "the printer's first answer");
    check(link.phase() == PrinterPhase.Ready && link.pauseBlocked() != null && link.resumeBlocked() != null
      && link.cancelBlocked() != null, "a printer in standby has nothing to pause, resume or cancel");

    // Nothing that waits for the user runs by itself, and it runs once.
    var ran = 0;
    link.ask("Print?", "Heats", "Print", () -> ran++);
    check(ran == 0 && link.confirmation != null, "an action waits for the user");
    link.confirm();
    link.confirm();
    check(ran == 1 && link.confirmation == null, "and runs once when the user agrees");
    link.ask("Print?", "Heats", "Print", () -> ran++);
    link.dismissConfirmation();
    link.confirm();
    check(ran == 1, "or not at all");

    // Uploading alone does not print.
    link.send("part.gcode", "G28\n", false);
    pump(() -> last() == "Sent part.gcode", "an upload");
    check(fake.state == "standby" && link.actionNote == "Sent part.gcode" && link.summary().contains("hotend"),
      "the file is there, nothing prints, and the state still shows");
    link.send("part.gcode", "G28\n", true);
    pump(() -> last() == "Printing part.gcode" && link.printing(), "an upload that prints");
    check(link.phase() == PrinterPhase.Printing && link.pauseBlocked() == null && link.resumeBlocked() != null
      && link.cancelBlocked() == null, "a running print can be paused and cancelled");

    // A refused pause is told with its reason; the link stays up and the next order works.
    fake.refusals.set("/printer/print/pause", "Macro PAUSE failed");
    link.pause();
    pump(() -> last().contains("Pause was refused"), "a refused pause");
    final error = link.errorMessage();
    check(error != null && error.contains("Macro PAUSE failed") && link.connected() && link.error == null,
      'the reason is shown and the link stays up: $error');
    check(link.dismissable(), "the failure can be dismissed");
    link.clearError();
    check(!link.isError() && !link.dismissable(), "and is gone");
    fake.refusals.clear();
    link.pause();
    pump(() -> last() == "Print paused", "a pause");

    // A paused print blocks an install at once.
    var refused = false;
    pump(() -> link.status?.state == "paused", "the paused state");
    check(link.phase() == PrinterPhase.Paused && link.pauseBlocked() != null && link.resumeBlocked() == null
      && link.cancelBlocked() == null, "a paused print can be resumed and cancelled");
    try link.installConfig("printer.cfg", "[mcu]\n", KlipperConfig.parse("[mcu]\n")) catch (_:Exception) refused = true;
    check(refused && fake.restarts == 0, "no config install while a print is paused");

    // A cancel passes an upload that hangs.
    fake.unanswered.set("/server/files/upload", true);
    link.send("next.gcode", "G28\n", false);
    link.cancel();
    pump(() -> last() == "Print cancelled" && fake.state == "cancelled", "a cancel beside a stuck upload");
    check(link.sendProgress() != null, "the upload goes on");
    fake.unanswered.clear();

    // The connection drops: the link says so, stays active, and comes back by itself, also for the live state.
    fake.drop();
    pump(() -> !link.connected(), "a dropped connection");
    check(link.active() && link.isError() && link.summary().contains("reconnecting"),
      'the link is lost, not ended: ${link.summary()}');
    check(link.phase() == PrinterPhase.Reconnecting && !link.connecting(), "and is being opened again");
    link.pause();
    pump(() -> last().contains("Reconnected") || events.contains("Reconnected to 127.0.0.1:36293"),
      "reconnecting");
    check(link.connected() && link.error == null, "it is up again");
    pump(() -> events.indexOf("Print paused") != events.lastIndexOf("Print paused"), "a pause sent while it was down");
    fake.bed = MoonrakerHeater(temperature: 44.0, target: 0.0);
    fake.advance(0.0);
    pump(() -> link.summary().contains("bed 44/0"), "the live state after reconnecting");
    link.disconnect();
    link.connect("127.0.0.1:36293");
    pump(() -> link.status != null, "connecting anew");

    // After an install the live state goes on, though the restart took the subscription with it.
    final text = "[stepper_x]\nrotation_distance: 40\n";
    link.installConfig("printer.cfg", text, KlipperConfig.parse(text));
    pump(() -> link.configMismatches != null, "an install");
    check(last().contains("Klipper runs the config") && !link.summary().contains("Klipper runs"),
      "the result is told, and the summary keeps to the machine");
    fake.bed = MoonrakerHeater(temperature: 51.0, target: 0.0);
    pump(() -> {
      fake.advance(0.0);
      return link.summary().contains("bed 51/0");
    }, "the temperature after an install");

    // A failed print says why, and so does a Klipper that has shut down.
    fake.state = "error";
    fake.message = "Move out of range";
    fake.advance(0.0);
    pump(() -> link.isError(), "a failed print");
    final failure = link.errorMessage();
    check(failure != null && failure.contains("Move out of range")
      && link.summary().contains("Move out of range"), 'the printer\'s own reason: $failure');
    fake.klippyState = "shutdown";
    fake.stateMessage = "MCU shutdown\nTimer too close";
    fake.advance(0.0);
    pump(() -> link.summary().contains("MCU shutdown Timer too close"), "a shutdown");
    check(!link.printing(), "a printer that has shut down is not printing");
    check(link.phase() == PrinterPhase.Failed && link.pauseBlocked() != null, "and takes no orders about a print");

    // Where nothing answers, the link ends with an error that can be dismissed, and can be tried again.
    link.disconnect();
    check(link.configMismatches == null && !link.isError() && !link.active(), "disconnecting clears what was said");
    link.connect("127.0.0.1:1");
    pump(() -> link.error != null, "an address where nothing answers", 8.0);
    check(!link.active() && link.isError() && link.dismissable(), "it ends with an error");
    link.clearError();
    check(!link.isError() && link.endpoint == "127.0.0.1:1", "which can be dismissed");
    link.reconnect();
    check(link.active(), "and the printer can be tried again");
    link.disconnect();

    check(materia.machine.printing.ui.PrinterCommands
      .heating("M104 S0\nM140 S60\nM109 S210 ; hot\nM190 S65.5\n; M104 S999\nM1040 S500\n")
      == "hotend up to 210 C, bed up to 65.5 C",
      materia.machine.printing.ui.PrinterCommands
      .heating("M104 S0\nM140 S60\nM109 S210 ; hot\nM190 S65.5\n; M104 S999\nM1040 S500\n"));
    fake.stop();
    runtime.dispose();
    println("printer link: refusals, stuck uploads, reconnecting, installs and failures checked");
  }

  /** The filament a printer program feeds, millimetres: the sum of its extrusion words (relative extrusion). */
  static function programFilament(source:String):Float {
    var total = 0.0;
    for (line in source.split("\n")) {
      final words = line.split(";")[0].split(" ");
      if (words.length == 0 || (switch words[0] {
        case "G0" | "G1" | "G2" | "G3": false;
        default: true;
      })) {
        continue;
      }
      for (word in words) {
        if (word.startsWith("E")
          && word != "E") {
          total += Float.parse(word.removePrefix("E").trim()).unwrapOr(Math.NaN);
        }
      }
    }
    return total;
  }

  static function median(values:Array<Float>):Float {
    final sorted = values.copy();
    std.Comparison.sort(sorted);
    return sorted.length == 0 ? Math.NaN : sorted[sorted.length >> 1];
  }

  static function checkPrinterFeedOverride(player:PrintProgramPlayer):Void {
    for (scale in [0.5, 2.0]) {
      var refusal = "";
      try player.setSpeedOverride(scale) catch (error:Exception) refusal = '$error';
      check(refusal.contains("needs J7 timing"), "TOPP-RA printer explains unavailable feed override");
      check(player.speedOverride == 1.0, "refused printer override preserves programmed feed");
    }
    player.setSpeedOverride(1.0);
    check(player.speedOverride == 1.0, "TOPP-RA printer accepts programmed feed");
    final reason = player.speedOverrideUnavailableReason();
    check(reason != null && reason.contains("needs J7 timing"),
      "printer exposes the unavailable override reason to its panel");
  }

  /**
   * The printer prints the small tab the project ships, on the shared MuJoCo simulation through the virtual device that
   * runs its heaters: the hotend and bed heat up and the program waits for them, the print finishes with no stall, fault
   * or failure, the extruder feeds the filament the program asks for, and unavailable feed changes are explicitly refused.
   */
  static function printSmallTab(session:ProjectDocumentSession,
      simulation:ApplicationSimulation,
      world:RobotWorld,
      model:RobotModel):Void {
    final player = PrintSessionProvider.player(simulation);
    final job = PrintJobCapability.of(EditorMachineDocument.of(session));
    if (player == null || job == null) throw "the printer has no print player";
    checkPrinterFeedOverride(player);
    function joint(id:String):Int {
      for (index in 0...model.joints.length) {
        if (model.joints[index].id == id) return index;
      }
      throw 'the printer has no joint $id';
    }
    final e = joint("e");
    // The material is measured by rays: half a tenth of a millimetre between them keeps a bead of 0.4 mm to eight.
    player.stockSpacing = 0.00005;
    final dt = simulation.timestep;
    final every = 5;
    function robot():materia.robot.core.RobotSnapshot return world.snapshot().robots()[0];
    final first = robot();
    final e0 = first.positions.get(e);
    var hotendAt = -1.0;
    var bedAt = -1.0;
    var ticks = 0;
    final limit = Math.round(1500.0 / dt);
    // The filament each whole layer takes: pressure advance runs the extruder ahead of the path while it speeds up and
    // behind while it slows down, so filament per path holds over a layer, not sample by sample (and a path measured
    // from samples cuts more of each corner the faster it is run). Layers 2 and 4 are solid with the same infill
    // angle and programmed feed: the same path, so the same filament.
    final fedByLayer:Array<Float> = [for (_ in 0...8) 0.0];
    var lastE = e0;
    var overrideRejected = false;
    var detail = "";
    var holdRequested = false;
    var resumed = false;
    var holdRequestedAt = -1;
    final wall = std.time.Clock.unixTime();
    var slowestStep = 0.0;
    var slowestAt = 0.0;
    while (player.passes == 0 && player.failure == null && ticks++ < limit) {
      final stepBegan = std.time.Clock.unixTime();
      simulation.step();
      final stepTook = std.time.Clock.unixTime() - stepBegan;
      if (stepTook > slowestStep) {
        slowestStep = stepTook;
        slowestAt = ticks * dt;
      }
      if (ticks % every != 0) continue;
      final seen = robot();
      final now = ticks * dt;
      final hotend = player.heaterReading("hotend");
      final bed = player.heaterReading("bed");
      if (hotendAt < 0 && hotend != null && hotend.atTarget) hotendAt = now;
      if (bedAt < 0 && bed != null && bed.atTarget) bedAt = now;
      // An unavailable override during printing must leave the programmed feed and filament intact.
      if (detail == "" && player.layer == 2) detail = player.statusDetail();
      if (!overrideRejected && player.layer >= 3) {
        checkPrinterFeedOverride(player);
        overrideRejected = true;
      }
      if (!holdRequested && player.layer == 1) {
        player.hold();
        holdRequested = true;
        holdRequestedAt = ticks;
      }
      if (holdRequested && !resumed && ticks > holdRequestedAt + 25 && player.held()) {
        player.resume();
        resumed = true;
      }
      final fed = (seen.positions.get(e) - lastE) * job.gearRadius;
      if (player.layer >= 0 && player.layer < 8) fedByLayer[player.layer] += fed;
      lastE = seen.positions.get(e);
    }
    final wallSeconds = std.time.Clock.unixTime() - wall;
    check(player.failure == null, "the printer prints its tab: " + player.failure);
    check(player.passes == 1, 'the print finishes in ${ticks * dt} s (limit ${limit * dt} s)');
    check(hotendAt > 0 && bedAt > 0, "both heaters reached their targets before the print");
    final end = robot();
    final fedMillimetres = (end.positions.get(e) - e0) * job.gearRadius * 1000.0;
    final asked = programFilament(job.source);
    check(Math.abs(fedMillimetres - asked) <= 0.01 * asked,
      'the extruder feeds ${fedMillimetres} mm of filament, the program asks for ${asked} mm');
    check(overrideRejected, "printer refused feed override during an actual print");
    check(holdRequested && resumed, "TOPP-RA printer completes ordinary executor hold/resume during printing");
    final slow = fedByLayer[4];
    final fast = fedByLayer[2];
    check(fast > 0.001, 'layer 2 takes filament: ${fast * 1000.0} mm');
    check(Math.abs(slow - fast) <= 0.02 * fast,
      'layer 4 takes ${slow * 1000.0} mm of filament, matching layer 2 at programmed feed ${fast * 1000.0} mm');
    // The panel shows the print: its layer and temperatures in the status, and the controls a CNC program has.
    check(detail.contains('layer 2/${player.layerCount}')
      && detail.contains("hotend 2") && detail.contains("bed 6"),
      'the print status names the layer and the temperatures: $detail');
    final fonts = FontCollection.create();
    fonts.add(tests.TestPaths.font());
    final theme = Theme.dark();
    final ui = UiContext(null, fonts, theme);
    final printPanel = materia.machine.ui.CncPanel();
    printPanel.update(simulation);
    final shown = ui.submit(printPanel.build(simulation, theme.tokens), LayoutFrame(480.0, 720.0));
    final speedControl = UiQuery.find(shown, "Speed override", AccessibilityRole.Slider);
    check(UiQuery.find(shown, "Hold", AccessibilityRole.Button) != null && speedControl != null
      && speedControl.semantics != null
      && speedControl.semantics.states.contains(haxeon.ui.semantics.Semantics.AccessibilityState.Disabled),
      "printer panel retains hold and disables the unavailable feed slider");
    final speedReason = UiQuery.first(shown,
      node -> node.semantics != null && node.semantics.label != null
      && node.semantics.label.contains("needs J7 timing"));
    check(speedReason != null,
      "printer panel explains why feed override is unavailable");
    // What the nozzle laid, measured on the printed material: the tab's volume, its box, and nothing beyond its footprint
    // and a bead (the skirt and the purge line are away from it).
    final laid = player.stock;
    if (laid == null) throw "the print laid no material";
    final tab = measurePrinted(laid.stock, 0.105, 0.115, 0.105, 0.115, 0.0005, laid.center);
    final cad = 10.0 * 10.0 * 1.2 * 1e-9;
    check(Math.abs(tab.volume - cad) <= 0.03 * cad,
      'the tab holds ${tab.volume * 1e9} mm^3 of material, its CAD volume is ${cad * 1e9}');
    for (axis in 0...3) {
      final wanted = [[0.105, 0.115], [0.105, 0.115], [0.0, 0.0012]][axis];
      check(Math.abs(tab.low[axis] - wanted[0]) <= 0.0002 && Math.abs(tab.high[axis] - wanted[1]) <= 0.0002,
        'the tab spans ${tab.low[axis] * 1000}..${tab.high[axis] * 1000} mm on axis $axis, CAD ${wanted[0] * 1000}..${wanted[1] * 1000}');
    }
    check(tab.outside <= 1e-12, 'nothing is laid next to the tab but the skirt: ${tab.outside * 1e9} mm^3');
    final skirt = laid.deposited - tab.volume;
    check(skirt > 0 && laid.beads > 100,
      'the skirt and the purge line were laid too ($skirt m^3 in ${laid.beads} beads)');
    final checks = player.planChecks();
    check(checks.count(PlanDiagnosticKind.StepperStall) == 0,
      'no plan of the print stalls a stepper (${checks.count(PlanDiagnosticKind.StepperStall)} findings)');
    check(end.safety == 0 && end.faultCode == 0, "the print ends with the runtime ready and no fault");
    println('printer: SmallTab printed in ${(ticks * dt).roundTo(1)} s (heat-up: hotend ${hotendAt.roundTo(1)} s, bed ${bedAt.roundTo(1)} s), '
      + '${player.layerCount} layers, filament ${fedMillimetres.roundTo(2)} of ${asked.roundTo(2)} mm, '
      + 'a layer takes ${Math.fround(fast * 1e5) / 100} mm of filament at programmed feed and ${Math.fround(slow * 1e5) / 100} mm after ordinary hold/resume; '
      + 'plan checks: ${checks.plans} plans, ${checks.flagged} flagged, worst torque ${Math.round(checks.worstTorqueRatio * 100)} % (${checks.worstMotor}), '
      + 'worst deviation ${Math.round(checks.worstDeviation * 1e6)} um (${checks.worstAxis}); '
      + 'motion cost ${player.motionSeconds.roundTo(1)} s of ${wallSeconds.roundTo(1)} s wall, slowest tick ${Math.round(player.slowestUpdate * 1000)} ms, '
      + 'the program started in ${Math.round(player.runSeconds * 1000)} ms; the slowest simulated tick took ${Math.round(slowestStep * 1000)} ms, at ${slowestAt.roundTo(1)} s');
    println('printer: the print laid ${Math.fround(laid.deposited * 1e10) / 10} mm^3 in ${laid.beads} beads for ${(asked * 2.405).roundTo(1)} mm^3 of filament; the tab holds '
      + '${Math.fround(tab.volume * 1e10) / 10} mm^3 of its CAD ${Math.fround(cad * 1e10) / 10} (${Math.fround((tab.volume / cad - 1.0) * 1000) / 10} %), spans '
      + '${Math.fround(tab.low[0] * 1e4) / 10}..${Math.fround(tab.high[0] * 1e4) / 10} x ${Math.fround(tab.low[1] * 1e4) / 10}..${Math.fround(tab.high[1] * 1e4) / 10} x '
      + '${Math.fround(tab.low[2] * 1e4) / 10}..${Math.fround(tab.high[2] * 1e4) / 10} mm, ${Math.fround(tab.outside * 1e12) / 1000} mm^3 beside it; '
      + 'laying ${player.depositSeconds.roundTo(1)} s, meshing ${player.meshingSeconds.roundTo(1)} s');
  }

  public static function checkCoreXyPlotter(root:String):Void {
    _ = root;
    final generated =
      MachineArtifacts.artifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(materia.machine.testing.CoreXyPlotterFixture.plotter());
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(generated, null);
    final definition = session.projectAssemblyDefinition;
    final physical = session.projectPhysical;
    if (definition == null || physical == null) throw "the plotter has no assembly to build a robot from";
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, session.projectAssemblyState).model;
    check(model.couplings.length == 16 && model.actuators.length == 2,
      'the plotter has 16 belt couplings and two motors, got ${model.couplings.length} and ${model.actuators.length}');
    final leaders = Map<String, Int>();
    for (coupling in model.couplings) {
      leaders.set(coupling.follower,
        (leaders.exists(coupling.follower) ? leaders.get(coupling.follower) : 0) + 1);
    }
    check(leaders.get("pulleyA-turn") == 2 && leaders.get("pulleyB-turn") == 2 && leaders.get("idlerAStart-turn") == 1,
      "each motor's pulley follows two axes, a gantry idler one");
    final compiled = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    check(compiled.couplings.length == 16, "the runtime blueprint carries a coupling for each term");
    final xLimits = model.coupledLimits("x");
    final yLimits = model.coupledLimits("y");
    check(Math.abs(xLimits.requireVelocity() - 0.6496) < 1e-3
      && Math.abs(xLimits.requireVelocity() - yLimits.requireVelocity()) < 1e-12,
      'both axes get 650 mm/s from the two motors, got ${xLimits.requireVelocity()} and ${yLimits.requireVelocity()}');
    check(xLimits.requireAcceleration() > yLimits.requireAcceleration() && yLimits.requireAcceleration() > 20,
      'the carriage accelerates harder than the gantry it rides: ${xLimits.requireAcceleration()} against ${yLimits.requireAcceleration()}');
    println('corexy plotter: axes to ${Math.fround(xLimits.requireVelocity() * 1e4) / 10} mm/s and ${xLimits.requireAcceleration().roundTo(3)} m/s²');
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      "the plotter builds in the shared simulation: " + simulation.error);
    final player = materia.machine.process.program.MachineProgramSessionProvider.player(simulation);
    if (player == null) throw "the generated plotter has no app program player";
    check(generated.machineMotion != null
      && generated.machineMotion.virtualDevice == true && generated.machineMotion.belts.length == 2,
      "the plotter artifact carries its two physical belt routes");
    simulation.capturePresentationSnapshot();
    final initialDisplays = simulation.beltDisplayUpdates();
    var moving = false;
    var tick = 0;
    while (player.passes == 0 && player.failure == null && tick++ < 1000) {
      simulation.step();
      final seen = world.snapshot().robots()[0];
      for (joint in 0...model.joints.length) {
        if (model.joints[joint].id == "x"
          && Math.abs(seen.positions.get(joint)) > 0.01) {
          moving = true;
        }
      }
      if (tick % 40 == 0) simulation.capturePresentationSnapshot();
    }
    check(player.failure == null && player.passes > 0 && moving,
      'the plotter plays its square and diagonals in the app (${player.failure}, $tick ticks)');
    check(simulation.beltDisplayUpdates() > initialDisplays, "belt geometry follows the presented moving pose");
    check(simulation.reset(), "the plotter simulation resets");
    check(player.passes == 0, "reset clears the program's pass count");
    final observed = world.snapshot().robots();
    check(observed.length == 1, "the plotter is the one robot in the world");
    var worst = 0.0;
    for (joint in 0...model.joints.length) worst = Math.max(worst, Math.abs(observed[0].positions.get(joint)));
    check(worst < 1e-3, 'reset restores the plotter to home, its joints at most $worst from home');
    for (_ in 0...25) simulation.step();
    check(player.motion.running && player.failure == null, "the plotter's program restarts after reset");
    simulation.dispose();
    session.dispose();
  }
}
