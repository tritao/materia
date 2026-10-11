import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.BackgaugeStroke;
import machinekit.pressbrake.planning.SheetGrip;

/** Rebuilt joint samples retain the accepted IK branch; continuous travel still needs certification. */
class BendingReachStroke {
	public final setup:BendSetupResult;
	public final grip:SheetGrip;
	public final gauge:BackgaugeStroke;
	public final jointMargin:Float;
	public final wristSine:Float;
	final joints:Array<Array<Float>>;
	public function new(setup:BendSetupResult, grip:SheetGrip, gauge:BackgaugeStroke, joints:Array<Array<Float>>,
			jointMargin:Float, wristSine:Float) {
		if (joints.length != setup.stroke().length || joints.length == 0)
			throw "Bending reach samples must cover the complete sampled stroke";
		this.setup = setup; this.grip = grip; this.gauge = gauge;
		this.jointMargin = jointMargin; this.wristSine = wristSine;
		this.joints = [for (q in joints) q.copy()];
	}
	public function samples():Array<Array<Float>> return [for (q in joints) q.copy()];
}
