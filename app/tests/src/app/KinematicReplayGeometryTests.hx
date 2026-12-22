package app;

import collisionkit.CollisionGeometry;
import collisionkit.native.NativeCollisionWorld;
import materia.assembly.AssemblyFrames;
import materia.project.CanonicalJson;
import motionkit.MotionOptions;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import motionkit.robot.AxisKinematics;
import motionkit.robot.KinematicProgramReplay;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ProgramPlanner;
import motionkit.robot.StartTolerances;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import robotkit.model.CollisionShape;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.profile.RobotProfile;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.KinematicGeometry;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import toolpathkit.motion.KinematicDeposition;
import toolpathkit.motion.MachiningStock;
import toolpathkit.motion.PrintingStock;
import toolpathkit.path.MoveKind;
import toolpathkit.path.Provenance;
import toolpathkit.tool.Tool;

/** Commanded-plan geometry exercises real stock and collision consumers without
 * creating a Simulation, device, heater or native physics world. */
@:access(toolpathkit.motion.PrintingStock)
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
    var model = new RobotModel("kinematic-stock-fixture");
    var root = model.addLink(new Link("base")), parent = root;
    for (axis in 0...3) {
      var id = ["x", "y", "z"][axis], child = model.addLink(new Link(id));
      var joint = new Joint(id, JointType.Prismatic, parent, child);
      joint.axis = [for (index in 0...3) index == axis ? 1.0 : 0.0];
      joint.limits = new JointLimits(-0.1, 0.1, 0.1, 100, 1.0);
      model.addJoint(joint);
      parent = child;
    }
    parent.collisionShapes.push(new CollisionShape(CollisionGeometry.Sphere(0.0005)));
    var extruder = model.addLink(new Link("filament"));
    var e = new Joint("e", JointType.Continuous, root, extruder);
    e.limits = new JointLimits(0, 0, 100, 100, 100);
    model.addJoint(e);
    // Compile data only: no native RuntimeSession or virtual device is opened.
    var runtime = RobotRuntimeCompiler.compile(model, new RobotProfile());
    var axes = [for (id in ["x", "y", "z"]) new MotionAxisBlueprint(id, [id], -0.1, 0.1, 0.1, 1.0, 0.0)];
    var blueprint = new MotionSystemBlueprint(model, runtime, axes);
    var solver = new AxisKinematics(blueprint);
    var limits = new ValidationLimits(4, Int64.ofInt(1), Int64.ofInt(0));
    for (axis in 0...4) {
      if (axis < 3) limits.position(axis, -0.1, 0.1);
      limits.velocity(axis, axis < 3 ? 0.1 : 100);
      limits.acceleration(axis, axis < 3 ? 1.0 : 100);
      limits.jerk(axis, axis < 3 ? 10.0 : 1000);
    }
    var compiler = new ProgramCompiler(solver,
      limits,
      "stock",
      [0.1, 0.1, 0.1, 100],
      [1, 1, 1, 100],
      [10, 10, 10, 1000],
      ["test", "test", "test", "test"],
      StartTolerances.uniform(4, 1e-9, 1e-8, 1e-7));
    return {model: model, solver: solver, compiler: compiler, blueprint: blueprint};
  }

  public static function main():Int {
    var scale = std.process.Environment.variable("KINEMATIC_REPLAY_SCALE");
    if (scale != null) {
      var parsedScale = switch Int.parse(scale) {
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
    var f = fixture(), initial = [0.0, 0.0, 0.001, 0.0];
    var channels = new toolpathkit.motion.ToolpathChannels("");
    var machine = new toolpathkit.motion.MachineBinding("stock", "x", "y", "z", 0.1, channels, 1e-4);
    machine.setPrinter(new toolpathkit.motion.PrinterBinding("e", 0.00175, 0.004, 1e-8));
    var binding = new toolpathkit.motion.ToolpathMotionBinding(machine, f.blueprint);
    binding.compiler.maximumPathPlanSeconds = 0.25;
    var source:Array<String> = ["G21\nG90\nM82\nG92 E0\n"];
    var e = 0.0;
    for (_ in 0...scale) for (point in [[20, 0], [20, 20], [0, 20], [0, 0]]) {
      e += 0.02 * 0.0004 * 0.0002 / (Math.PI * 0.00175 * 0.00175 / 4) * 1000;
      source.push('G1 X${point[0]} Y${point[1]} E$e F3000\n');
    }
    var parsed = cnckit.CncCompiler.compileDetailed(source.join(""),
      new cnckit.CncController(Printer, null, new cnckit.PrinterSettings(0.00175)),
      new Vec3(0, 0, 0.001),
      machine.travel);
    for (diagnostic in parsed.diagnostics) if (diagnostic.severity == cnckit.CncDiagnostic.CncSeverity.Error)
      throw diagnostic.toString();
    var lowered = toolpathkit.motion.ToolpathMotion.lower(parsed.program, machine);
    var program = lowered.program;
    if (program == null) throw "Scaled print did not lower";
    var clock = Int64.ofInt(0), plans = 0, continuous = 0, peakPlans = 0, first = -1.0, ready = -1.0;
    var began = std.time.Clock.unixTime();
    if (reference) {
      var compiled = binding.compiler.compile(program, initial, Int64.ofInt(1));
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
      var planner = new ProgramPlanner(binding.compiler, program, initial, Int64.ofInt(1), 0, 0.25);
      var replay = new KinematicProgramReplay(planner, initial), lastId = Int64.ofInt(0);
      try {
        while (!replay.completed) {
          planner.poll();
          if (ready < 0 && planner.blocks.hasWork()) {
            ready = std.time.Clock.unixTime() - began;
            if (std.process.Environment.variable("PROCESS_PATH_PROFILE") == "1")
              println("KINEMATIC_FIRST_PLAN_READY " + CanonicalJson.write({seconds: ready}));
          }
          var sample = replay.next(Trajectory.nanoseconds(0.004));
          if (replay.barrier != null) throw "Scaled replay unexpectedly needs process input";
          if (sample == null) {
            std.time.Clock.sleep(0.001);
            continue;
          }
          if (first < 0) first = std.time.Clock.unixTime() - began;
          var id = sample.planId;
          if (id != null && Int64.compare(id, lastId) != 0) {
            plans++;
            lastId = id;
          }
          var retained = 0;
          for (block in planner.blocks.blocks) for (plan in block.plans) {
            retained++;
            if (Int64.compare(plan.planId, lastId) == 0 && !plan.endsAtRest) continuous++;
          }
          if (retained > peakPlans) peakPlans = retained;
          clock = sample.timeNs;
        }
      } catch (error:Exception) {
        replay.dispose();
        throw error;
      }
      replay.dispose();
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
    var mappings = std.fs.Files.readText("/proc/self/maps").unwrap();
    for (library in ["libnativekit_sim_core", "libnativekit_sim_mujoco", "librobotkit_runtime", "libmujoco"])
      check(mappings.indexOf(library) < 0, 'Kinematic process must not load $library');
    println("KINEMATIC_NO_DYNAMICS loaded-library audit passed");
  }

  static function machining():Void {
    var f = fixture(), initial = [-0.003, 0.0, 0.015, 0.0];
    var query = new NativeCollisionWorld();
    query.add(-1, new Transform3(0.01, 0, 0.015), CollisionGeometry.Sphere(0.001));
    var geometry = new KinematicGeometry(f.model, initial, query);
    var fixed = new KinematicStockPose(geometry, "base", AssemblyFrames.identity());
    var spindle = new KinematicStockPose(geometry, "z", AssemblyFrames.identity());
    var stock = new MachiningStock([-0.001, -0.002, 0], [0.025, 0.002, 0.01], [0, 0, 0], 0.0001, fixed, spindle);
    stock.load(new Tool(1, 0.01, 0.001));
    var program = new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.02, 0, 0.015, 0]), new MotionOptions(), Blend.ExactStop)
    ]);
    var replay = new KinematicProgramReplay(new ProgramPlanner(f.compiler, program, initial, Int64.ofInt(1), 0, 0.25),
      initial);
    var before = stock.stock.volume(), collisionSamples = 0, iterations = 0;
    try {
      while (!replay.completed) {
        var sample = replay.next(Trajectory.nanoseconds(0.002));
        if (sample == null) {
          std.time.Clock.sleep(0.001);
          continue;
        }
        geometry.update(sample.state.positions);
        var pose = spindle.pose();
        check(pose.position[0] == sample.state.positions[0] && pose.position[2] == sample.state.positions[2],
          "stock tool pose is exactly the commanded Cartesian FK");
        if (geometry.colliding().length > 0) collisionSamples++;
        stock.follow(MoveKind.Cut, sample.opIndex, new Provenance(1, 1, 1));
        check(++iterations < 10000, "kinematic machining progresses");
      }
      check(collisionSamples > 0, "discrete collision query sees the obstacle without generating contact forces");
      check(stock.removed > 0 && stock.stock.volume() < before, "commanded tool trajectory removes actual stock");
      check(stock.rapidContacts == 0 && stock.collisions == 0, "feed cutter has no rapid or holder contact");
      // A 1 mm cutter travelling 21 mm inside the box to 5 mm depth.
      // The largest extra end area is a full cutter disk; grid boundary error
      // is bounded by one ray spacing on each side and at the cut depth.
      var spacing = stock.stock.lattice.spacing;
      var low = (0.021 - 2 * spacing) * (0.001 - 2 * spacing) * (0.005 - spacing);
      var high = (0.021 + 2 * spacing) * (0.001 + 2 * spacing) * (0.005 + spacing) + Math.PI * 0.0005 * 0.0005 * 0.005;
      check(stock.removed >= low && stock.removed <= high,
        "removed volume fits analytic swept slot and lattice boundary bounds");
    } catch (error:Exception) {
      replay.dispose();
      stock.dispose();
      geometry.dispose();
      throw error;
    }
    replay.dispose();
    stock.dispose();
    geometry.dispose();
  }

  static function printing():Void {
    var f = fixture(), initial = [0.0, 0.0, 0.001, 0.0], filament = 0.00175, radius = 0.004;
    var volume = 0.02 * 0.001 * 0.001;
    var feed = volume / (Math.PI * filament * filament / 4);
    var stock = new PrintingStock([-0.001, -0.002, 0], [0.025, 0.002, 0.003], [0, 0, 0], 0.0001, filament, 0,
      _ -> null);
    var deposition = new KinematicDeposition(stock, f.solver, 3, radius);
    var program = new MotionProgram([
      MotionOp.MoveJ(MoveTarget.JointTarget([0.02, 0, 0.001, feed / radius]), new MotionOptions(), Blend.ExactStop)
    ]);
    var replay = new KinematicProgramReplay(new ProgramPlanner(f.compiler, program, initial, Int64.ofInt(1), 0, 0.25),
      initial);
    try {
      while (!replay.completed) {
        var sample = replay.next(Trajectory.nanoseconds(0.002));
        if (sample == null) {
          std.time.Clock.sleep(0.001);
          continue;
        }
        deposition.follow(sample, 0.001, new Provenance(1, 1, 1));
      }
      check(stock.beads > 0 && stock.stock.volume() > 0, "exact planned nozzle and filament lay real bead stock");
      check(stock.deposited > volume - PrintingStock.LIMIT && stock.deposited <= volume + PrintingStock.LIMIT,
        "deposition conserves planned filament within the model's declared shortfall storage");
    } catch (error:Exception) {
      replay.dispose();
      stock.dispose();
      throw error;
    }
    replay.dispose();
    stock.dispose();
  }
}
