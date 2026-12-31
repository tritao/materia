package app;

import materia.collision.CollisionGeometry;
import materia.collision.native.NativeCollisionWorld;
import materia.assembly.AssemblyFrames;
import materia.motion.MotionOptions;
import materia.motion.axis.MotionAxisBlueprint;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.AxisKinematics;
import materia.motion.robot.KinematicProgramReplay;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.ProgramPlanner;
import materia.motion.robot.StartTolerances;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.process.session.KinematicStockPose;
import materia.project.CanonicalJson;
import materia.robot.model.CollisionShape;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.KinematicGeometry;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import materia.machine.process.printing.KinematicDeposition;
import materia.toolpath.motion.MachiningStock;
import materia.machine.process.printing.PrintingStock;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;

/** Commanded-plan geometry exercises real stock and collision consumers without
 * creating a Simulation, device, heater or native physics world. */
@:access(materia.machine.process.printing.PrintingStock)
class KinematicReplayGeometryTests {
  static var assertions = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function fixture():{
    model:RobotModel,
    solver:AxisKinematics,
    compiler:ProgramCompiler,
    blueprint:MotionSystemBlueprint
  } {
    final model = RobotModel("kinematic-stock-fixture");
    var root = model.addLink(Link("base")), parent = root;
    for (axis in 0...3) {
      final id = ["x", "y", "z"][axis], child = model.addLink(Link(id));
      final joint = Joint(id, JointType.Prismatic, parent, child) {
        axis = [for (index in 0...3) index == axis ? 1.0 : 0.0],
        limits = JointLimits(-0.1, 0.1, 0.1, 100, 1.0)
      };
      model.addJoint(joint);
      parent = child;
    }
    parent.collisionShapes.push(CollisionShape(CollisionGeometry.Sphere(0.0005)));
    final extruder = model.addLink(Link("filament"));
    final e = Joint("e", JointType.Continuous, root, extruder);
    e.limits = JointLimits(0, 0, 100, 100, 100);
    model.addJoint(e);
    // Compile data only: no native RuntimeSession or virtual device is opened.
    final runtime = RobotRuntimeCompiler.compile(model, RobotProfile());
    final axes = [for (id in ["x", "y", "z"]) MotionAxisBlueprint(id, [id], -0.1, 0.1, 0.1, 1.0, {homePosition: 0.0})];
    final blueprint = MotionSystemBlueprint(model, runtime, axes);
    final solver = AxisKinematics(blueprint);
    final limits = ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0));
    for (axis in 0...4) {
      if (axis < 3) limits.position(axis, -0.1, 0.1);
      limits.velocity(axis, axis < 3 ? 0.1 : 100);
      limits.acceleration(axis, axis < 3 ? 1.0 : 100);
      limits.jerk(axis, axis < 3 ? 10.0 : 1000);
    }
    final compiler = ProgramCompiler(solver,
      limits,
      "stock",
      {
        maxVelocity: [0.1, 0.1, 0.1, 100],
        maxAcceleration: [1, 1, 1, 100],
        maxJerk: [10, 10, 10, 1000],
        jerkProvenance: ["test", "test", "test", "test"],
        startTolerances: StartTolerances.uniform(4, 1e-9, 1e-8, 1e-7)
      });
    return {model: model, solver: solver, compiler: compiler, blueprint: blueprint};
  }

  public static function main():Int {
    app.desktop.BuiltinWorkbenches.install();
    final scale = std.process.Environment.variable("KINEMATIC_REPLAY_SCALE");
    if (scale != null) {
      final parsedScale = switch Int.parse(scale) {
        case Ok(v): v;
        case Err(_): 0;
      };
      scaled(parsedScale, std.process.Environment.variable("KINEMATIC_REPLAY_REFERENCE") == "1");
      return 0;
    }
    run();
    noDynamics();
    println('Kinematic stock/collision tests passed ($assertions assertions)');
    return 0;
  }

  public static function run():Void {
    machining();
    printing();
    check(ProgramPlanner.shutdown() == 0, "replay workers stopped before teardown");
  }

  /** Real printer G-code lowering and TR3 windows; no alternate compiler or timing. */
  static function scaled(scale:Int, reference:Bool):Void {
    if (scale != 1 && scale != 4 && scale != 8) throw "Replay scale must be 1, 4 or 8";
    final f = fixture();
    final initial = [0.0, 0.0, 0.001, 0.0];
    final channels = materia.toolpath.motion.ToolpathChannels("");
    final machine = materia.toolpath.motion.MachineBinding("stock", "x", "y", "z", 0.1, channels,
      {positionTolerance: 1e-4});
    machine.setPrinter(materia.toolpath.motion.PrinterBinding("e", 0.00175, 0.004, 1e-8));
    final binding = materia.toolpath.motion.ToolpathMotionBinding(machine, f.blueprint);
    binding.compiler.maximumPathPlanSeconds = 0.25;
    final source:Array<String> = ["G21\nG90\nM82\nG92 E0\n"];
    var e = 0.0;
    for (_ in 0...scale) {
      for (point in [[20, 0], [20, 20], [0, 20], [0, 0]]) {
        e += 0.02 * 0.0004 * 0.0002 / (Math.PI * 0.00175 * 0.00175 / 4) * 1000;
        source.push('G1 X${point[0]} Y${point[1]} E$e F3000\n');
      }
    }
    final parsed = materia.cnc.CncCompiler.compileDetailed(source.join(""),
      materia.cnc.CncController(Printer, null, materia.cnc.PrinterSettings(0.00175)),
      Vec3(0, 0, 0.001),
      machine.travel);
    for (diagnostic in parsed.diagnostics) {
      if (diagnostic.severity == materia.cnc.CncDiagnostic.CncSeverity.Error)
        throw diagnostic.toString();
    }
    final lowered = materia.toolpath.motion.ToolpathMotion.lower(parsed.program, machine);
    final program = lowered.program;
    if (program == null) throw "Scaled print did not lower";
    var clock = Int64.ofInt(0);
    var plans = 0;
    var continuous = 0;
    var peakPlans = 0;
    var first = -1.0;
    var ready = -1.0;
    final began = std.time.Clock.unixTime();
    if (reference) {
      final compiled = binding.compiler.compile(program, initial, Int64.ofInt(1));
      for (block in compiled.blocks) {
        if (block.barrier != null) throw "Scaled print unexpectedly needs process input";
        for (plan in block.plans) {
          clock = Int64.add(clock, plan.durationNs);
          plans++;
          if (!plan.endsAtRest) continuous++;
        }
      }
      compiled.dispose();
    } else {
      final planner = ProgramPlanner(binding.compiler, program, initial, Int64.ofInt(1), 0, 0.25);
      final replay = KinematicProgramReplay(planner, initial);
      var lastId = Int64.ofInt(0);
      defer replay.dispose();
      while (!replay.completed) {
        planner.poll();
        if (ready < 0 && planner.blocks.hasWork()) {
          ready = std.time.Clock.unixTime() - began;
          if (std.process.Environment.variable("PROCESS_PATH_PROFILE") == "1")
            println("KINEMATIC_FIRST_PLAN_READY " + CanonicalJson.write({seconds: ready}));
        }
        final sample = replay.next(Trajectory.nanoseconds(0.004));
        if (replay.barrier != null) throw "Scaled replay unexpectedly needs process input";
        if (sample == null) {
          std.time.Clock.sleep(0.001);
          continue;
        }
        if (first < 0) first = std.time.Clock.unixTime() - began;
        final id = sample.planId;
        if (id != null && Int64.compare(id, lastId) != 0) {
          plans++;
          lastId = id;
        }
        var retained = 0;
        for (block in planner.blocks.blocks) {
          for (plan in block.plans) {
            retained++;
            if (Int64.compare(plan.planId, lastId) == 0 && !plan.endsAtRest) continuous++;
          }
        }
        if (retained > peakPlans) peakPlans = retained;
        clock = sample.timeNs;
      }
    }
    check(plans > scale * 4, "TR3 publishes more than one timed window per path section");
    check(continuous > 0, "continuous windows retain nonzero motion across publication cuts");
    check(ProgramPlanner.shutdown() == 0, "scaled replay workers stop");
    noDynamics();
    println("KINEMATIC_ACCEPTANCE " + CanonicalJson.write({
      scale: scale,
      reference: reference,
      clockNs: Int64.toStr(clock),
      plans: plans,
      peakPlans: peakPlans,
      firstSampleSeconds: first,
      planReadySeconds: ready,
      replayStartSeconds: first - ready,
      wallSeconds: std.time.Clock.unixTime() - began
    }));
  }

  static function noDynamics():Void {
    if (std.process.Environment.variable("KINEMATIC_CHECK_NO_DYNAMICS") != "1") return;
    if (!std.fs.Files.metadata("/proc/self/maps").isOk()) throw "No-dynamics library audit requires Linux procfs";
    final mappings = std.fs.Files.readText("/proc/self/maps").unwrap();
    for (library in ["libnativekit_sim_core", "libnativekit_sim_mujoco", "librobotkit_runtime", "libmujoco"])
      check(!mappings.contains(library), 'Kinematic process must not load $library');
    println("KINEMATIC_NO_DYNAMICS loaded-library audit passed");
  }

  static function machining():Void {
    final f = fixture();
    final initial = [-0.003, 0.0, 0.015, 0.0];
    final query = NativeCollisionWorld();
    query.add(-1, Transform3(0.01, 0, 0.015), CollisionGeometry.Sphere(0.001));
    final geometry = KinematicGeometry(f.model, initial, query);
    final fixed = KinematicStockPose(geometry, "base", AssemblyFrames.identity());
    final spindle = KinematicStockPose(geometry, "z", AssemblyFrames.identity());
    final stock = MachiningStock([-0.001, -0.002, 0], [0.025, 0.002, 0.01], [0, 0, 0], 0.0001, fixed, spindle);
    stock.load(Tool(1, 0.01, 0.001));
    final program = MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.02, 0, 0.015, 0]), MotionOptions(), Blend.ExactStop)
    ]);
    final replay = KinematicProgramReplay(ProgramPlanner(f.compiler, program, initial, Int64.ofInt(1), 0, 0.25),
      initial);
    final before = stock.stock.volume();
    var collisionSamples = 0;
    var iterations = 0;
    defer {
      replay.dispose();
      stock.dispose();
      geometry.dispose();
    }
    while (!replay.completed) {
      final sample = replay.next(Trajectory.nanoseconds(0.002));
      if (sample == null) {
        std.time.Clock.sleep(0.001);
        continue;
      }
      geometry.update(sample.state.positions);
      final pose = spindle.pose();
      check(pose.position[0] == sample.state.positions[0] && pose.position[2] == sample.state.positions[2],
        "stock tool pose is exactly the commanded Cartesian FK");
      if (geometry.colliding().length > 0) collisionSamples++;
      stock.follow(MoveKind.Cut, sample.opIndex, Provenance(1, 1, 1));
      check(++iterations < 10000, "kinematic machining progresses");
    }
    check(collisionSamples > 0, "discrete collision query sees the obstacle without generating contact forces");
    check(stock.removed > 0 && stock.stock.volume() < before, "commanded tool trajectory removes actual stock");
    check(stock.rapidContacts == 0 && stock.collisions == 0, "feed cutter has no rapid or holder contact");
    // A 1 mm cutter travelling 21 mm inside the box to 5 mm depth.
    // The largest extra end area is a full cutter disk; grid boundary error
    // is bounded by one ray spacing on each side and at the cut depth.
    final spacing = stock.stock.lattice.spacing;
    final low = (0.021 - 2 * spacing) * (0.001 - 2 * spacing) * (0.005 - spacing);
    final high = (0.021 + 2 * spacing) * (0.001 + 2 * spacing) * (0.005 + spacing) + Math.PI * 0.0005 * 0.0005 * 0.005;
    check(stock.removed >= low && stock.removed <= high,
      "removed volume fits analytic swept slot and lattice boundary bounds");
  }

  static function printing():Void {
    final f = fixture();
    final initial = [0.0, 0.0, 0.001, 0.0];
    final filament = 0.00175;
    final radius = 0.004;
    final volume = 0.02 * 0.001 * 0.001;
    final feed = volume / (Math.PI * filament * filament / 4);
    final stock = PrintingStock([-0.001, -0.002, 0], [0.025, 0.002, 0.003], [0, 0, 0], 0.0001, filament, 0,
      _ -> null);
    final deposition = KinematicDeposition(stock, f.solver, 3, radius);
    final program = MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.02, 0, 0.001, feed / radius]), MotionOptions(), Blend.ExactStop)
    ]);
    final replay = KinematicProgramReplay(ProgramPlanner(f.compiler, program, initial, Int64.ofInt(1), 0, 0.25),
      initial);
    defer {
      replay.dispose();
      stock.dispose();
    }
    while (!replay.completed) {
      final sample = replay.next(Trajectory.nanoseconds(0.002));
      if (sample == null) {
        std.time.Clock.sleep(0.001);
        continue;
      }
      deposition.follow(sample, 0.001, Provenance(1, 1, 1));
    }
    check(stock.beads > 0 && stock.stock.volume() > 0, "exact planned nozzle and filament lay real bead stock");
    check(stock.deposited > volume - PrintingStock.LIMIT && stock.deposited <= volume + PrintingStock.LIMIT,
      "deposition conserves planned filament within the model's declared shortfall storage");
  }
}
