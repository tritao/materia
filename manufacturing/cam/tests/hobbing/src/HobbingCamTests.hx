import materia.cam.HobbingJob;
import materia.cam.HobbingLimits;
import materia.cam.HobbingSettings;
import materia.gear.ConjugateRack;
import materia.gear.GearSpec;
import materia.gear.HobDesign;
import materia.gear.Involute;
import materia.motion.program.MotionOp;
import materia.motion.trajectory.Trajectory;
import materia.spatial.Vec3;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathLowering;
import materia.toolpath.path.Provenance;

class HobbingCamTests {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float,
      b:Float, tol:Float, label:String):Void check(Math.abs(a - b) <= tol, '$label: $a vs $b');
  static function rejects(f:() -> Void, text:String):Void {
    var error = "";
    try {
      f();
    } catch (e:Exception) {
      error = '$e';
    }
    check(error.contains(text), 'expected $text, got $error');
  }
  static function make(spec:GearSpec):HobDesign return HobDesign(ConjugateRack.of(spec.profile()),
    1,
    32,
    12);
  public static function main():Void {
    final spec = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180));
    final hob = make(spec);
    final job = HobbingJob(spec, hob, 40);
    near(job.rpm, 300000 / (Math.PI * 32), 1e-9, "cutting speed sets B rpm");
    near(job.tableRpm, job.rpm / 200, 1e-12, "starts/teeth sets work rpm");
    near(job.axialFeed, 0.5 * job.tableRpm / 60, 1e-12, "axial feed per work turn");
    check(job.passes.length == 1, "default full-depth cut");
    final pass = job.passes[0];
    final radius = spec.tipRadius();
    final R = hob.outsideDiameter / 2;
    final D = pass.centreDistance;
    final a = -hob.leadAngle;
    near(D,
      spec.pitchRadius() + hob.pitchDiameter / 2 + spec.profileShift * spec.module,
      1e-12,
      "finished centre distance");
    var observedZ = 0.0;
    var observedS = 0.0;
    // Independent continuous-cylinder boundary samples: recover actual Y, axial S and global Z.
    for (i in 0...10001) {
      final w = Math.max(-R, D - radius) + (Math.min(R, D + radius) - Math.max(-R, D - radius)) * i / 10000;
      final boundY = Math.sqrt(Math.max(0, radius * radius - (D - w) * (D - w)));
      final boundV = Math.sqrt(Math.max(0,
        R * R - w * w));
      for (y in [-boundY, boundY]) {
        for (v in [-boundV, boundV]) {
          final S = (-y - v * Math.sin(a)) / Math.cos(a);
          final z = S * Math.sin(a) - v * Math.cos(a);
          check(Math.abs(z) <= pass.engagement.overrun + 1e-8, "entry/exit cover cylinder engagement");
          check(Math.abs(S) <= pass.engagement.axialHalfSpan + 1e-8, "finite hob covers active axial span");
          observedZ = Math.max(observedZ, Math.abs(z));
          observedS = Math.max(observedS, Math.abs(S));
        }
      }
    }
    near(observedZ, pass.engagement.overrun, 0.001, "overrun bound is tight, not an arbitrary allowance");
    near(observedS, pass.engagement.axialHalfSpan, 0.001, "active hob length bound is tight");
    check(pass.zStart + pass.engagement.overrun < 0 && pass.zEnd - pass.engagement.overrun > spec.faceWidth,
      "clear at both ends");
    near(pass.seconds, pass.revolutions / job.tableRpm * 60, 1e-10, "nominal cycle from work revolutions");
    var plannedSeconds = 0.0;
    final planned = Trajectory.generateStateToState({position: [pass.zStart / 1000], velocity: [0], acceleration: [0]},
      [pass.zEnd / 1000],
      {velocity: [job.axialFeed / 1000], acceleration: [0.2], jerk: [5]});
    {
      defer planned.dispose();
      plannedSeconds = planned.durationSeconds();
      check(Math.abs(plannedSeconds / pass.seconds - 1) < 0.01,
        "MotionKit planned cutting cycle agrees within one percent");
    }
    final s = HobbingSettings();
    s.climb = false;
    final reverse = HobbingJob(spec, hob, 40, s);
    near(reverse.passes[0].zStart, pass.zEnd, 1e-12, "conventional feed reverses Z");
    near(reverse.cuttingSeconds, job.cuttingSeconds, 1e-12, "cut direction preserves work revolutions");
    final multi = HobbingSettings {depths = [job.fullDepth / 2, job.fullDepth], shifts = [-5, 5], crown = 0.02};
    final crowned = HobbingJob(spec, hob, 40, multi);
    check(crowned.passes.length == 2, "rough and finish passes");
    check(crowned.passes[0].centreDistance > crowned.passes[1].centreDistance, "infeed increases to finish");
    near(crowned.passes[1].tablePhase - crowned.passes[0].tablePhase,
      -10 * Math.cos(hob.leadAngle) / spec.pitchRadius(),
      1e-12,
      "shift retains tooth phase");
    near(crowned.crownAt(4), 0.02, 1e-12, "crown middle is thicker");
    near(crowned.crownAt(0), 0, 1e-12, "crown vanishes at ends");
    multi.crown = 0.03;
    near(crowned.crownAt(4), 0.02, 1e-12, "job snapshots mutable settings");
    final faster = HobbingJob(GearSpec(0.3, 100, 8, Involute(20 * Math.PI / 180)), hob, 40);
    near(faster.tableRpm, 2 * job.tableRpm, 1e-12, "tooth count changes program gearing without rebuilding a machine");
    final doubleHob = HobDesign(ConjugateRack.of(spec.profile()), 2, 32, 12);
    final doubleStart = HobbingJob(spec, doubleHob, 40);
    near(doubleStart.tableRpm, 2 * job.tableRpm, 1e-12, "multi-start hob sets work speed");
    final shiftedSpec = GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180), false, 0.2);
    near(HobbingJob(shiftedSpec, hob, 40).passes[0].centreDistance,
      D + 0.06,
      1e-12,
      "profile shift changes finished radial setting");
    rejects(() -> {
      HobbingJob(GearSpec(0.3, 200, 8, Involute(20 * Math.PI / 180), true), hob, 40);
    }, "external spur");
    rejects(() -> {
      HobbingJob(GearSpec(0.5, 200, 8, Involute(20 * Math.PI / 180)), hob, 40);
    }, "matching normal");
    multi.shifts = [0, 20];
    rejects(() -> {
      HobbingJob(spec, hob, 40, multi);
    }, "Hob too short");
    rejects(() -> {
      HobbingJob(spec, hob, 10);
    }, "Hob too short");
    final bad = HobbingSettings();
    bad.depths = [job.fullDepth / 2];
    rejects(() -> {
      HobbingJob(spec, hob, 40, bad);
    }, "full tooth depth");
    final limits = HobbingLimits(Vec3(30, -10, -10),
      Vec3(100, 10, 60),
      -Math.PI / 12,
      Math.PI / 12,
      8000,
      120);
    limits.check(job);
    check(true, "reference job fits HB6 travel and spindle limits");
    rejects(() -> {
      HobbingLimits(Vec3(30, -10, 0), Vec3(100, 10, 60), -1, 1, 8000, 120).check(job);
    }, "Z position");
    rejects(() -> {
      HobbingLimits(Vec3(0, -20, -20), Vec3(100, 20, 60), -1, 1, 2000, 120).check(job);
    }, "Hob spindle overspeed");
    final binding = MachineBinding("hobber-axes", "X", "Y", "Z", 0.02, ToolpathChannels("", "hob")) {
      spindleJointId = "spindle/B",
      gearJointIds = ["X", "Y", "Z", "swivel/A", "spindle/B", "table/C"],
      gearFollowers = ["table/C"]
    };
    for (id in ["spindle/B", "table/C"]) {
      binding.gearEncoders.set(id,
        {latencyNs: 1000000, quantum: 2 * Math.PI / 8388608, loopHz: 4000});
    }
    final lowered = ToolpathLowering(binding).lower(job.program.ops);
    final program = lowered.program;
    if (program == null) throw "missing lowered hobbing program";
    var feedFound = false;
    var infeedFound = false;
    var tiltFound = false;
    var gearFound = false;
    var stopFound = false;
    for (op in program.ops) {
      switch op {
        case FollowPath(path, _, feed, _):
          if (Math.abs(feed - 0.0005) < 1e-12) infeedFound = true;
          if (Math.abs(feed - job.axialFeed / 1000) < 1e-10) {
            feedFound = true;
            near(path.length(), (pass.zEnd - pass.zStart) / 1000, 1e-10, "feed path covers derived overrun");
          }
        case MoveJ(JointPosition(3, position), _, _):
          tiltFound = true;
          near(position, -hob.leadAngle, 1e-12, "swivel lead tilt in radians");
        case SetOutput("motion.gear/5", Process("gear.engage", _)):
          gearFound = true;
        case WaitInput("hob.stopped", _, _):
          stopFound = true;
        case _:
      }
    }
    check(feedFound && infeedFound && tiltFound && gearFound && stopFound,
      "CAM lowers to motion, gearbox and measured spindle barriers");
    // Compile the actual lowered program, including absolute A/C positions from nonzero starts.
    final m = materia.robot.model.RobotModel("hobbing logical axes");
    final base = m.addLink(materia.robot.model.Link("base"));
    for (id in binding.gearJointIds) {
      final link = m.addLink(materia.robot.model.Link(id + " link"));
      final joint = m.addJoint(materia.robot.model.Joint(id,
        id == "X" || id == "Y" || id == "Z"
        ? materia.robot.model.JointType.Prismatic : materia.robot.model.JointType.Continuous,
        base,
        link));
      joint.limits = materia.robot.model.JointLimits(-1, 1, 1, 10, 2);
    }
    final axes = [for (id in ["X", "Y", "Z"]) materia.motion.axis.MotionAxisBlueprint(id, [id], -1, 1, 1, 2,
      {homePosition: 0})];
    final blueprint = materia.motion.robot.MotionSystemBlueprint(m,
      materia.robot.runtime.RobotRuntimeBlueprint(1, 6, 7),
      axes);
    final solver = materia.motion.robot.AxisKinematics(blueprint, "X", "Y", "Z");
    final validation = materia.motion.trajectory.ValidationLimits(6, std.Int64.ofInt(1), std.Int64.ofInt(0));
    for (j in 0...6) {
      validation.position(j, -1, 1);
      validation.velocity(j, 1);
      validation.acceleration(j, 2);
      validation.jerk(j, 10);
    }
    final compiler = materia.motion.robot.ProgramCompiler(solver,
      validation,
      "hobber-axes",
      {
        maxVelocity: [for (_ in 0...6) 1.0],
        maxAcceleration: [for (_ in 0...6) 2.0],
        maxJerk: [for (_ in 0...6) 10.0],
        jerkProvenance: [for (_ in 0...6) "HobbingCamTests explicit scenario jerk input"],
        startTolerances: materia.motion.robot.StartTolerances.uniform(6, 0.00001, 0.01, 0.01)
      });
    final compiled = compiler.compile(program, [0.06, 0.0, 0.0, 0.2, 0.0, 0.7], std.Int64.ofInt(1));
    var cuttingOpIndex = -1;
    var cuttingChunks = 0;
    var cuttingSeconds = 0.0;
    var cuttingFinalEndsAtRest = false;
    {
      defer compiled.dispose();
      for (block in compiled.blocks) {
        for (i in 0...block.plans.length) {
          final plan = block.plans[i];
          final opIndex = block.opIndices[i];
          switch program.ops[opIndex] {
            case FollowPath(_, _, feed, _) if (Math.abs(feed - job.axialFeed / 1000) < 1e-10):
              if (cuttingOpIndex < 0) cuttingOpIndex = opIndex;
              else check(opIndex == cuttingOpIndex, "all cutting chunks belong to one lowered cutting stroke");
              if (cuttingChunks > 0)
                check(!cuttingFinalEndsAtRest, "intermediate cutting chunks publish as continuing");
              cuttingChunks++;
              cuttingSeconds += plan.durationSeconds;
              cuttingFinalEndsAtRest = plan.endsAtRest;
              final q = plan.evaluate(plan.durationSeconds).positions;
              near(q[3], -hob.leadAngle, 1e-9, "planned cut retains absolute tilt");
              near(q[5], pass.tablePhase, 1e-9, "planned cut retains additive table phase");
            case _:
          }
        }
      }
      check(cuttingChunks >= 1, "at least one compiled cutting chunk");
      check(cuttingFinalEndsAtRest, "final cutting chunk ends at rest");
      check(Math.abs(cuttingSeconds / pass.seconds - 1) < 0.01,
        "complete lowered cut plans to nominal work-revolution time");
    }
    var crownError = 0.0;
    for (op in crowned.program.ops) {
      switch op {
        case Move(Cut, Line(start, end), _, _, _) if (Math.abs(start.z - end.z) > 1e-15):
          final z = (start.z + end.z) * 500;
          final baseX = start.x * 1000 - crowned.crownAt(start.z * 1000);
          crownError = Math.max(crownError, Math.abs((start.x + end.x) * 500 - baseX - crowned.crownAt(z)));
        case _:
      }
    }
    check(crownError <= multi.crownChordTolerance / 2 + 1e-9, "crown chords leave half tolerance for blending");
    final wrong = MachineBinding("work", "X", "Y", "Z", 0.02, ToolpathChannels(""));
    rejects(() -> {
      ToolpathLowering(wrong).lower([
        FeedPerRevolution("C", "Z", 0.001, Provenance.cam(0)),
        Move(Cut, Line(Vec3(0, 0, 0), Vec3(0, 0, 0.01)), 0.001, 0, Provenance.cam(0))
      ]);
    }, "active spindle");
    println('Hobbing CAM: $assertions assertions passed; overrun ${pass.engagement.overrun} mm per end, ${pass.revolutions} work turns, ${pass.seconds} s nominal, $plannedSeconds s S-curve');
  }
}
