import haxe.Int64;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.SimulatedSuctionPayload;
import robotkit.runtime.SimulatedSuctionTool;
import robotkit.runtime.SimulationHarness;
import robotkit.tool.ToolGeometry;

/** A changing contact set exercises compound stock without adding CAD to RobotKit. */
private class TestSuctionPayload implements SimulatedSuctionPayload {
	final root:SimObject;
	var contacts:Array<SimObject>;
	public function new(root:SimObject, contacts:Array<SimObject>) {
		this.root = root; this.contacts = contacts.copy();
	}
	public function rootObject():SimObject return root;
	public function contactObjects():Array<SimObject> return contacts.copy();
	public function replaceContacts(contacts:Array<SimObject>):Void this.contacts = contacts.copy();
}

/** Native contact seals on a child, transports the root, and respects a press-owned lease. */
class SuctionPayloadChecks {
	static var checks:Int = 0;
	static function check(value:Bool, message:String):Void { checks++; if (!value) throw message; }
	static function near(a:Float, b:Float, message:String):Void
		check(Math.isFinite(a) && Math.abs(a - b) < 0.00005, message + ': $a != $b');
	public static function main():Void trace('Suction payload checks passed (${run()} assertions)');
	public static function run():Int {
		checks = 0;
		var harness = new SimulationHarness(0.001, 5, 1), simulation = harness.simulation;
		try {
			var vertices = [for (i in 0...8) for (axis in 0...3)
				axis == 2 ? ((i & 4) == 0 ? 0.0 : 0.02) : ((i & (1 << axis)) == 0 ? -0.01 : 0.01)];
			var runtime = simulation.addRobotAtPose(new RobotRuntimeBlueprint(1, 0, 1),
				[0, 0, 1], [0, 0, 0, 1], null, null, null, ToolGeometry.convex([vertices], 0.004), 0);
			var root = harness.spawnBox([0.1, 0, 1.022], [0.01, 0.01, 0.001], true, 0.01);
			var child = harness.spawnBox([0, 0, 1.022], [0.01, 0.01, 0.001], true, 0.01);
			var joint = harness.space.session.createFixedJoint(root, child);
			var payload = new TestSuctionPayload(root, []);
			var payloads:Array<SimulatedSuctionPayload> = [payload];
			var tool = new SimulatedSuctionTool(simulation, runtime, 0, 0, null, payloads, 80);
			simulation.addStepObserver(tool); tool.actuate(true);
			harness.step(Int64.ofInt(1000000));
			check(tool.held == null, "A payload with no current contact bodies cannot seal");
			payload.replaceContacts([child]);
			for (tick in 2...4) harness.step(Int64.ofInt(tick * 1000000));
			check(tool.held == root, "A seal on the child must retain the complete payload root");
			check(simulation.objectCarrier(root).rawValue() == simulation.linkBody(0, 0).rawValue(),
				"Only the group root acquires the tool carrier");
			var before = simulation.objectPose(root), beforeChild = simulation.objectPose(child);
			harness.teleportRobot(0, [0, 0.05, 1]);
			harness.step(Int64.ofInt(4000000));
			near(simulation.objectPose(root).y - before.y, 0.05, "Transport moves the group root");
			near(simulation.objectPose(child).y - beforeChild.y, 0.05, "The contacted child follows its carried root");
			var press = harness.spawnBox([2, 2, 1], [0.01, 0.01, 0.01]);
			var measured = simulation.objectPose(root), pressPose = simulation.objectPose(press);
			var offset = new SimPose(measured.x - pressPose.x, measured.y - pressPose.y, measured.z - pressPose.z,
				measured.qx, measured.qy, measured.qz, measured.qw);
			harness.space.session.holdObjectFromObject(root, press, offset);
			var pressCarrier = simulation.objectCarrier(root);
			check(tool.carriedObject() == null, "The tool no longer owns motion after the press takes stock");
			tool.afterSimulationStep(Int64.ofInt(5000000));
			check(tool.held == root && simulation.objectCarrier(root).rawValue() == pressCarrier.rawValue(),
				"A retained seal must not steal the press-owned root");
			harness.space.session.releaseObject(root);
			tool.afterSimulationStep(Int64.ofInt(6000000));
			check(tool.held == root && tool.carriedObject() == root,
				"Suction resumes carrying its sealed root once the press releases it");
			near(simulation.objectPose(root).y, measured.y, "Return handoff retains measured stock placement");
			harness.space.session.holdObjectFromObject(root, press, offset);
			tool.actuate(false); tool.afterSimulationStep(Int64.ofInt(7000000));
			check(tool.held == null && simulation.objectCarrier(root).rawValue() == pressCarrier.rawValue(),
				"Valve-off must forget the seal without releasing the press-owned root");
			joint.dispose();
		} catch (failure:Dynamic) { harness.dispose(); throw failure; }
		harness.dispose(); return checks;
	}
}
