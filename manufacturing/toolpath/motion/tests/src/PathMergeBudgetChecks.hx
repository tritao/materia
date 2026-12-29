import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.path.GeometricPath;
import materia.motion.path.LineSegment;
import materia.motion.path.PathPoint;
import materia.motion.path.PoseGeometry;
import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingLimits;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.robot.CouplingProjection;
import materia.motion.robot.PathMergeBudget;
import materia.motion.robot.ProgramCompiler.PendingMotion;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathMotionBinding;

class PathMergeBudgetChecks {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  public static function fixture():ToolpathMotionBinding {
    final blueprint =
      MachineKitRobotCompiler.compileGantry(materia.machine.gantry.Gantry(materia.machine.gantry.GantrySpec(200, 200,
      200)),
      0.1,
      0.4);
    return ToolpathMotionBinding(MachineBinding("work", "x", "y", "z", 0.08, ToolpathChannels("")),
      ToolpathTestSupport.statedDrives(blueprint));
  }
  public static function run(binding:ToolpathMotionBinding):Void {
    final solver = cast(binding.solver, materia.motion.robot.AxisKinematics);
    final map = solver.affineMap();
    final length = 0.01;
    if (map == null) throw "Axis solver did not supply its affine map";
    final q0 = map.offsets.copy();
    final q1 = [for (j in 0...q0.length) q0[j] + length * map.columns[0][j]];
    final zero = [for (_ in q0) 0.0];
    final curve = JointPathSamples([0, length], [q0, q1], [map.columns[0], map.columns[0]], [zero, zero]);
    final line = LineSegment(PathPoint(0, 0, 0), PathPoint(length, 0, 0));
    final path = PosePath("work", [PoseGeometry(line, 0.01, 1e-4, 0.02)]);
    final timing = ToppraPathTiming();
    final timed = timing.time(curve,
      PathTimingLimits(binding.compiler.maxVelocity, binding.compiler.maxAcceleration, [0.01]));
    try {
      final pending = PendingMotion(0, q0, q1, timed.trajectory, [], path, {distances: curve.s});
      pending.geometryCurve = curve;
      final ids = [for (joint in solver.blueprint.model.joints) joint.id];
      final projection = CouplingProjection.of([for (c in solver.blueprint.model.couplings) {
        leader: ids.indexOf(c.leader), follower: ids.indexOf(c.follower), ratio: c.ratio, offset: c.offset
      }], q0.length);
      final full = PathMergeBudget.derive(solver, timing, pending, 0.01, projection);
      if (full == null) throw "Straight path lost its proven merge budget";
      var sum = 0.0;
      for (axis in [solver.x, solver.y, solver.z]) {
        final value = full.position[axis.jointIndices[0]] / Math.abs(axis.jointScale(0));
        sum += value * value;
      }
      check(sum > 0 && Math.sqrt(sum) <= 1e-4 - Math.sqrt(3.0) * timing.loweringTolerance,
        "Lowering error was not reserved");
      final slower = PathMergeBudget.derive(solver, timing, pending, 0.02, projection);
      if (slower == null) throw "Longer window lost its proven merge budget";
      check(slower.seconds == 0.02, "Merge window was not retained");
      for (j in 0...q0.length) {
        check(slower.position[j] == full.position[j], "Window changed geometric allowance");
      }
      path.withAuthoredGeometry(GeometricPath([line]), 1e-4, 8e-5);
      final rounded = PathMergeBudget.derive(solver, timing, pending, 0.01, projection);
      if (rounded == null) throw "Rounded path lost its remaining budget";
      check(rounded.position[solver.x.jointIndices[0]] < full.position[solver.x.jointIndices[0]] / 4,
        "Rounded geometry did not spend its allowance");
      check(path.sub(0, 1).geometryDeviationBound == 8e-5, "Path slice lost the geometric bound");
      path.withAuthoredGeometry(GeometricPath([line]), 1e-4);
      check(PathMergeBudget.derive(solver, timing, pending, 0.01, projection) == null,
        "Unknown geometric error invented a budget");
      path.withAuthoredGeometry(GeometricPath([line]), 1e-4, 1e-4);
      check(PathMergeBudget.derive(solver, timing, pending, 0.01, projection) == null,
        "Exhausted tolerance invented a budget");
      println("Path merge-budget integration checks passed");
      timed.releaseDistanceMap();
      timed.trajectory.dispose();
    } catch (error:Exception) {
      timed.releaseDistanceMap();
      timed.trajectory.dispose();
      throw error;
    }
  }
}
