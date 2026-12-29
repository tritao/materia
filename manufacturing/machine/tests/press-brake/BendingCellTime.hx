import materia.machine.pressbrake.planning.BendProgramStep;
import materia.motion.path.OrientationPolicy;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.HandlingPlanRunner;
import materia.motion.robot.JointMotionPolicy.JointMotionRates;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ProgramCompiler;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import std.collections.ReadonlyArray;

/** Nominal cell seconds from timed robot motion, authored hydraulic rates and commanded registration travel. */
class BendingCellTime {
  final compiler:ProgramCompiler;
  final jointTiming:materia.motion.robot.JointPathTiming;
  var position:Array<Float>;
  public private(set) var seconds:Float = 0;

  public function new(arm:Manipulator, ready:Array<Float>) {
    final limits = PlanningLimits.ofGroup(arm, null, BendingCellMotion.ARM_ACCELERATION);
    compiler = ProgramCompiler(ManipulatorKinematics(arm),
      limits.validation(),
      HandlingPlanRunner.FRAME,
      {
        maxVelocity: limits.velocity,
        maxAcceleration: limits.acceleration,
        maxJerk: limits.jerk,
        jerkProvenance: limits.jerkProvenance,
        startTolerances: limits.startTolerances(0.005)
      },
      {
        cartesianResolution: HandlingPlanRunner.CARTESIAN_RESOLUTION,
        maxJointJump: HandlingPlanRunner.MAX_JOINT_JUMP,
        positionTolerance: 0.002,
        orientationTolerance: 0.02,
        ikTolerance: HandlingPlanRunner.gripperTolerance()
      });
    jointTiming = materia.motion.robot.JointPathTiming([for (i in 0...limits.velocity.length)
      JointMotionRates(velocity: limits.velocity[i],
      acceleration: limits.acceleration[i],
      jerk: limits.jerk[i])]);
    position = ready.copy();
  }

  /** Predicted mechanical coordinates after the last complete handling or bend motion. */
  public function configuration():ReadonlyArray<Float> return position;

  public function via(points:Array<Array<Float>>):Void {
    final path = [position.copy()];
    for (point in points) {
      var moved = false;
      for (i in 0...point.length) {
        if (Math.abs(point[i] - path[path.length - 1][i]) > 1e-10) moved = true;
      }
      if (moved) path.push(point.copy());
    }
    if (path.length < 2) return;
    final trajectory = jointTiming.trajectory(path);
    seconds += trajectory.durationSeconds();
    trajectory.dispose();
    position = path[path.length - 1].copy();
  }

  public function handling(target:Transform3, hold:Bool, ?axis:Vec3, ?pickupLift:Vec3,
      ?checkMotion:(materia.motion.trajectory.ExecutionPlan) -> Void):Void {
    if (axis == null) axis = Vec3(0, 0, 1);
    final t = target.translation();
    final r = target.rotation();
    final above = Transform3.from(t.add(axis.scale(BendingMission.APPROACH_METRES)), r);
    final retreat = hold && pickupLift != null
      ? Transform3.from(t.add(pickupLift.scale(BendingMission.APPROACH_METRES)),
      r) : above;
    final contact = Transform3.from(t.sub(axis.scale(hold
      ? BendingVacuumTool.HOLD_GAP_METRES + BendingVacuumTool.PICKUP_CONTACT_ALLOWANCE_METRES : 0)), r);
    compile([
      MotionOp.MoveL(pose(above), HandlingPlanRunner.FRAME, HandlingPlanRunner.DEFAULT_TRAVEL_SPEED, Blend.ExactStop,
        OrientationPolicy.Interpolated),
      MotionOp.MoveL(pose(contact), HandlingPlanRunner.FRAME, HandlingPlanRunner.DEFAULT_CONTACT_SPEED, Blend.ExactStop,
        OrientationPolicy.Fixed),
      MotionOp.Dwell(HandlingPlanRunner.DEFAULT_DWELL),
      MotionOp.MoveL(pose(retreat), HandlingPlanRunner.FRAME, HandlingPlanRunner.DEFAULT_CONTACT_SPEED, Blend.ExactStop,
        OrientationPolicy.Fixed)
    ], checkMotion);
  }

  /** Clamp handoff uses the same contact dwell, retraction, pickup compression and relief as execution. */
  public function clampRegrip(held:Transform3, next:Transform3, contactQ:ReadonlyArray<Float>, axis:Vec3,
      ?approachQ:Array<Float>, ?nextAxis:Vec3):Void {
    if (nextAxis == null) nextAxis = axis;
    position = contactQ.copy();
    final distance = HandlingPlanRunner.DEFAULT_APPROACH_HEIGHT;
    final aboveHeld = Transform3.from(held.translation().add(axis.scale(distance)), held.rotation());
    final aboveNext = Transform3.from(next.translation().add(nextAxis.scale(distance)), next.rotation());
    final pressed = Transform3.from(next.translation()
      .sub(nextAxis.scale(BendingVacuumTool.HOLD_GAP_METRES + BendingVacuumTool.PICKUP_CONTACT_ALLOWANCE_METRES)),
      next.rotation());
    compile([
      MotionOp.Dwell(HandlingPlanRunner.DEFAULT_DWELL),
      MotionOp.MoveL(pose(aboveHeld), HandlingPlanRunner.FRAME, HandlingPlanRunner.DEFAULT_CONTACT_SPEED,
        Blend.ExactStop, OrientationPolicy.Fixed)
    ]);
    if (approachQ != null) via([approachQ]);
    compile([
      MotionOp.MoveL(pose(aboveNext), HandlingPlanRunner.FRAME, HandlingPlanRunner.DEFAULT_TRAVEL_SPEED,
        Blend.ExactStop, OrientationPolicy.Interpolated),
      MotionOp.MoveL(pose(pressed), HandlingPlanRunner.FRAME, HandlingPlanRunner.DEFAULT_CONTACT_SPEED, Blend.ExactStop,
        OrientationPolicy.Fixed),
      MotionOp.Dwell(HandlingPlanRunner.DEFAULT_DWELL),
      MotionOp.MoveL(pose(next), HandlingPlanRunner.FRAME, HandlingPlanRunner.DEFAULT_CONTACT_SPEED, Blend.ExactStop,
        OrientationPolicy.Fixed)
    ]);
  }

  /** The stop stays at final depth; streamed lowering and registration use the commanded creep rate. */
  public function bend(step:BendProgramStep, withdrawn:Array<Float>):Void {
    final control = BendingMission.controlSettings();
    seconds += step.time.bend + step.time.backgauge;
    seconds += (BendingMission.REGISTRATION_HEIGHT_METRES + BendingMission.REGISTRATION_GAP_METRES)
      / control.creepSpeedMetresPerSecond;
    final withdrawal = Math.sqrt(BendingMission.RETRACT_FORWARD_METRES * BendingMission.RETRACT_FORWARD_METRES
      + BendingMission.RETRACT_LIFT_METRES * BendingMission.RETRACT_LIFT_METRES);
    seconds += withdrawal / control.maximumLinearSpeed;
    // First-order following settles from its speed/gain lag to the same registration position tolerance.
    seconds += 2 * Math.log((control.maximumLinearSpeed / control.gain) / control.registrationDistanceMetres)
      / control.gain;
    position = withdrawn.copy();
  }

  function compile(ops:Array<MotionOp>, ?checkMotion:(materia.motion.trajectory.ExecutionPlan) -> Void):Void {
    final program = compiler.compile(MotionProgram(ops), position, Int64.ofInt(1));
    defer program.dispose();
    for (block in program.blocks) {
      for (plan in block.plans) {
        if (checkMotion != null) checkMotion(plan);
        seconds += plan.durationSeconds;
        position = plan.evaluate(plan.durationSeconds).positions;
      }
    }
  }

  static function pose(value:Transform3):Transform3 return value;
}
