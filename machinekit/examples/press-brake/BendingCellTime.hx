import haxe.Int64;
import machinekit.pressbrake.planning.BendProgramStep;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.PlanningLimits;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.HandlingPlanRunner;
import motionkit.program.MotionProgram;
import motionkit.program.MotionOp;
import motionkit.program.Blend;
import motionkit.path.OrientationPolicy;
import motionkit.kinematics.Pose3;
import robotkit.manipulation.Manipulator;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;

/** Nominal cell seconds from timed robot motion, authored hydraulic rates and commanded registration travel. */
class BendingCellTime {
	final compiler:ProgramCompiler;
	final jointTiming:motionkit.robot.JointPathTiming;
	var position:Array<Float>;
	public var seconds(default, null):Float = 0;
	public function new(arm:Manipulator, ready:Array<Float>) {
		var limits = PlanningLimits.ofGroup(arm, null, BendingCellMotion.ARM_ACCELERATION);
		compiler = new ProgramCompiler(
			new ManipulatorKinematics(arm),
			limits.validation(),
			HandlingPlanRunner.FRAME,
			limits.velocity,
			limits.acceleration,
			limits.jerk,
			limits.startTolerances(0.005),
			null,
			HandlingPlanRunner.CARTESIAN_RESOLUTION,
			HandlingPlanRunner.MAX_JOINT_JUMP,
			0.002,
			0.02,
			HandlingPlanRunner.gripperTolerance()
		);
		jointTiming = new motionkit.robot.JointPathTiming([for (i in 0...limits.velocity.length) {
			velocity:limits.velocity[i], acceleration:limits.acceleration[i], jerk:limits.jerk[i]
		}
		]);
		position = ready.copy();
	}
	/** Predicted mechanical coordinates after the last complete handling or bend motion. */
	public function configuration():Array<Float> return position.copy();

	public function via(points:Array<Array < Float>>):Void {
		var path = [position.copy()];
		for (point in points) {
			var moved = false;
			for (i in 0...point.length) if (Math.abs(point[i] - path[path.length - 1][i]) > 1e-10) moved = true;
			if (moved) path.push(point.copy());
		}
		if (path.length < 2) return;
		var trajectory = jointTiming.trajectory(path);
		seconds += trajectory.durationSeconds();
		trajectory.dispose();
		position = path[path.length - 1].copy();
	}
	public function handling(target:Transform3, hold:Bool, ? axis:Vec3, ? pickupLift:Vec3,
			?checkMotion:motionkit.trajectory.ExecutionPlan->Void):Void {
		if (axis == null) axis = new Vec3(0, 0, 1);
		var above = new Transform3(target.translation.add(axis.scale(BendingMission.APPROACH_METRES)), target.rotation);
		var retreat = hold && pickupLift != null ? new Transform3(
			target.translation.add(pickupLift.scale(BendingMission.APPROACH_METRES)),
			target.rotation
		) : above;
		var contact = new Transform3(
			target.translation.sub(axis.scale(hold
			? robotkit.runtime.SimulatedSuctionTool.CLEARANCE + BendingVacuumTool.PICKUP_CONTACT_ALLOWANCE_METRES : 0)),
			target.rotation
		);
		compile([
			MotionOp.MoveL(
				pose(above),
				HandlingPlanRunner.FRAME,
				HandlingPlanRunner.DEFAULT_TRAVEL_SPEED,
				Blend.ExactStop,
				OrientationPolicy.Interpolated
			),
			MotionOp.MoveL(
				pose(contact),
				HandlingPlanRunner.FRAME,
				HandlingPlanRunner.DEFAULT_CONTACT_SPEED,
				Blend.ExactStop,
				OrientationPolicy.Fixed
			),
			MotionOp.Dwell(HandlingPlanRunner.DEFAULT_DWELL),
			MotionOp.MoveL(
				pose(retreat),
				HandlingPlanRunner.FRAME,
				HandlingPlanRunner.DEFAULT_CONTACT_SPEED,
				Blend.ExactStop,
				OrientationPolicy.Fixed
			)
		], checkMotion);
	}
	/** Clamp handoff uses the same contact dwell, retraction, pickup compression and relief as execution. */
	public function clampRegrip(
		held:Transform3,
		next:Transform3,
		contactQ:Array<Float>,
		axis:Vec3,
		? approachQ:Array<Float>,
		? nextAxis:Vec3
	):Void {
		if (nextAxis == null) nextAxis = axis;
		position = contactQ.copy();
		var distance = HandlingPlanRunner.DEFAULT_APPROACH_HEIGHT;
		var aboveHeld = new Transform3(held.translation.add(axis.scale(distance)), held.rotation);
		var aboveNext = new Transform3(next.translation.add(nextAxis.scale(distance)), next.rotation);
		var pressed = new Transform3(
			next.translation.sub(nextAxis.scale(robotkit.runtime.SimulatedSuctionTool.CLEARANCE
			+ BendingVacuumTool.PICKUP_CONTACT_ALLOWANCE_METRES)),
			next.rotation
		);
		compile([
			MotionOp.Dwell(HandlingPlanRunner.DEFAULT_DWELL),
			MotionOp.MoveL(
				pose(aboveHeld),
				HandlingPlanRunner.FRAME,
				HandlingPlanRunner.DEFAULT_CONTACT_SPEED,
				Blend.ExactStop,
				OrientationPolicy.Fixed
			)
		]);
		if (approachQ != null) via([approachQ]);
		compile([
			MotionOp.MoveL(
				pose(aboveNext),
				HandlingPlanRunner.FRAME,
				HandlingPlanRunner.DEFAULT_TRAVEL_SPEED,
				Blend.ExactStop,
				OrientationPolicy.Interpolated
			),
			MotionOp.MoveL(
				pose(pressed),
				HandlingPlanRunner.FRAME,
				HandlingPlanRunner.DEFAULT_CONTACT_SPEED,
				Blend.ExactStop,
				OrientationPolicy.Fixed
			),
			MotionOp.Dwell(HandlingPlanRunner.DEFAULT_DWELL),
			MotionOp.MoveL(
				pose(next),
				HandlingPlanRunner.FRAME,
				HandlingPlanRunner.DEFAULT_CONTACT_SPEED,
				Blend.ExactStop,
				OrientationPolicy.Fixed
			)
		]);
	}
	/** The stop stays at final depth; streamed lowering and registration use the commanded creep rate. */
	public function bend(step:BendProgramStep, withdrawn:Array<Float>):Void {
		var control = BendingMission.controlSettings();
		seconds += step.time.bend + step.time.backgauge;
		seconds +=(BendingMission.REGISTRATION_HEIGHT_METRES
			+ BendingMission.REGISTRATION_GAP_METRES) / control.creepSpeedMetresPerSecond;
		var withdrawal = Math.sqrt(BendingMission.RETRACT_FORWARD_METRES * BendingMission.RETRACT_FORWARD_METRES
			+ BendingMission.RETRACT_LIFT_METRES * BendingMission.RETRACT_LIFT_METRES);
		seconds += withdrawal / control.maximumLinearSpeed;
		// First-order following settles from its speed/gain lag to the same registration position tolerance.
		seconds += 2
			* Math.log((control.maximumLinearSpeed / control.gain) / control.registrationDistanceMetres) / control.gain;
		position = withdrawn.copy();
	}
	function compile(ops:Array<MotionOp>, ?checkMotion:motionkit.trajectory.ExecutionPlan->Void):Void {
		var program = compiler.compile(new MotionProgram(ops), position, Int64.ofInt(1));
		try {
			for (block in program.blocks) for (plan in block.plans) {
				if (checkMotion != null) checkMotion(plan);
				seconds += plan.durationSeconds;
				position = plan.evaluate(plan.durationSeconds).positions;
			}
		} catch (failure:Dynamic) {
			program.dispose();
			throw failure;
		}
		program.dispose();
	}
	static function pose(value:Transform3):Pose3 return new Pose3(
		value.translation.x,
		value.translation.y,
		value.translation.z,
		value.rotation.x,
		value.rotation.y,
		value.rotation.z,
		value.rotation.w
	);
}
