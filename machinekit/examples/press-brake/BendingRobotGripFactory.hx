import machinekit.pressbrake.planning.GeometricGripCheck;
import machinekit.pressbrake.planning.GripCheck;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.BendProgramStep;
import machinekit.pressbrake.planning.BendSequenceFailure;
import machinekit.robotics.EndEffector;
import robotkit.manipulation.Manipulator;
import robotkit.spatial.Transform3;

/** Bind the actual mounted tool and robot placement to each authored press setup. */
class BendingRobotGripFactory implements BendingGripCheckFactory {
	final mounted:EndEffector;
	final arm:Manipulator;
	final ready:Array<Float>;
	final baseFromPress:Transform3;
	final gripFromTcp:Transform3;
	final fixtures:Null<collisionkit.CollisionDescription>;
	final checks:Array<BendingRobotGripCheck> = [];
	public function new(mounted:EndEffector, arm:Manipulator, ready:Array<Float>,
			baseFromPress:Transform3, gripFromTcp:Transform3, ?fixtures:collisionkit.CollisionDescription) {
		this.mounted = mounted; this.arm = arm; this.ready = ready.copy();
		this.baseFromPress = baseFromPress; this.gripFromTcp = gripFromTcp;
		this.fixtures = fixtures;
	}
	public function create(press:PressGeometry, patch:GeometricGripCheck):GripCheck {
		var check = new BendingRobotGripCheck(new BendingToolGripCheck(press, patch, mounted),
			press, arm, ready, baseFromPress, gripFromTcp, fixtures);
		checks.push(check);
		return check;
	}
	public function reachFailures():Array<BendSequenceFailure> {
		var result:Array<BendSequenceFailure> = [];
		for (check in checks) for (failure in check.reachFailures()) result.push(failure);
		return result;
	}
	/** A selected program must retain its actual sampled branch, not a later fresh IK result. */
	public function strokeFor(step:BendProgramStep):BendingReachStroke {
		for (check in checks) {
			var stroke = check.strokeFor(step.setup, step.grip, step.gauge);
			if (stroke != null) return stroke;
		}
		throw "The selected bending program lost its checked robot stroke";
	}
}
