package processkit.skill;

import haxe.Int64;
import motionkit.kinematics.Twist6;
import motionkit.robot.ServoPlan.ServoPlanOptions;
import motionkit.robot.ServoSession;
import processkit.tool.BendFollowTarget;
import robotkit.core.Robot;
import robotkit.manipulation.Manipulator;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;

/** A measured-ram tool follow, streamed as execution plans with bounded Cartesian feedback. */
class BendFollow {
	public final session:ServoSession;
	public var deviationMetres(default, null):Float = 0;
	public var angularDeviationRadians(default, null):Float = 0;
	final target:BendFollowTarget;
	final period:Float;
	final gain:Float;
	final maximumLinearSpeed:Float;
	final maximumAngularSpeed:Float;
	var previous:Null<Transform3> = null;
	var previousTime:Null<Int64> = null;
	var sequence:Int = 0;

	/** Targets and measured TCP poses share the manipulator base frame; speeds are m/s and rad/s. */
	public function new(robot:Robot, arm:Manipulator, target:BendFollowTarget, plans:ServoPlanOptions,
			period:Float, gain:Float, maximumLinearSpeed:Float, maximumAngularSpeed:Float) {
		if (target == null || plans == null) throw "Bend follow requires a target and execution-plan streaming options";
		for (value in [period, gain, maximumLinearSpeed, maximumAngularSpeed])
			if (!Math.isFinite(value) || value <= 0) throw "Bend follow control settings must be finite and positive";
		this.target = target; this.period = period; this.gain = gain;
		this.maximumLinearSpeed = maximumLinearSpeed; this.maximumAngularSpeed = maximumAngularSpeed;
		session = new ServoSession(robot, arm, period, 1e-3, 1e-4, plans);
	}

	/** The robot clock only differentiates measured targets; elapsed time never selects a bend pose. */
	public function update(ramPositionMm:Float):Void {
		var snapshot = session.robot.snapshot(), now = snapshot.sourceTimestampNs;
		if (previousTime != null && now <= previousTime) return;
		var desired = target.atRamPosition(ramPositionMm);
		var q = [for (index in session.manipulator.jointIndices()) snapshot.positions.get(index)];
		var measured = session.manipulator.tcpPose(q);
		var error = desired.translation.sub(measured.translation);
		var rotationError = angularDifference(desired, measured);
		deviationMetres = error.norm(); angularDeviationRadians = rotationError.norm();
		var linear = error.scale(gain), angular = rotationError.scale(gain);
		var last = previous, lastTime = previousTime;
		if (last != null && lastTime != null) {
			var dt = Int64.toFloat(now - lastTime) * 1e-9;
			linear = linear.add(desired.translation.sub(last.translation).scale(1 / dt));
			angular = angular.add(angularDifference(desired, last).scale(1 / dt));
		}
		linear = bounded(linear, maximumLinearSpeed);
		angular = bounded(angular, maximumAngularSpeed);
		var rejected = session.command(new Twist6(linear.x, linear.y, linear.z,
			angular.x, angular.y, angular.z), ++sequence,
			now + Int64.fromFloat(2 * period * 1e9));
		if (rejected != null) throw 'Bend follow command rejected: $rejected';
		previous = desired; previousTime = now;
		var tick = session.update();
	}

	/** Keep ticking the stopped session until its execution stream has braked to rest. */
	public function stop():Void { session.stop(); previous = null; previousTime = null; }
	public function brake():Bool { var tick = session.update(); return tick.atRest; }
	/** Release the servo solver after braking has completed. */
	public function dispose():Void session.dispose();

	static function bounded(value:Vec3, maximum:Float):Vec3 {
		var length = value.norm();
		return length > maximum ? value.scale(maximum / length) : value;
	}
	/** Shortest rotation vector in the shared base frame, including the 180 degree limit. */
	static function angularDifference(target:Transform3, source:Transform3):Vec3 {
		var delta = target.rotation.multiply(source.rotation.conjugate());
		var sign = delta.w < 0 ? -1.0 : 1.0;
		var vector = new Vec3(sign * delta.x, sign * delta.y, sign * delta.z), sine = vector.norm();
		return sine <= 1e-12 ? vector.scale(2) : vector.scale(2 * Math.atan2(sine, sign * delta.w) / sine);
	}
}
