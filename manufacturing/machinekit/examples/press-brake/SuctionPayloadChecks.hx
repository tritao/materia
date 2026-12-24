import nativekit.sim.SimObject;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.simulation.SimulatedSuctionPayload;
import robotkit.simulation.SimulatedSuctionTool;
import robotkit.simulation.SimulationHarness;
import robotkit.tool.ToolGeometry;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import std.collections.ReadonlyArray;

/** A changing contact set exercises compound stock without adding CAD to RobotKit. */
private class TestSuctionPayload implements SimulatedSuctionPayload {
  final root:SimObject;
  var contacts:Array<SimObject>;

  public function new(root:SimObject, contacts:Array<SimObject>) {
    this.root = root;
    this.contacts = contacts.copy();
  }

  public function rootObject():SimObject return root;
  public function contactObjects():ReadonlyArray<SimObject> return contacts;
  public function replaceContacts(contacts:Array<SimObject>):Void this.contacts = contacts.copy();
}

/** Native contact seals on a child, transports the root, and respects a press-owned lease. */
class SuctionPayloadChecks {
  static var checks:Int = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function near(a:Float, b:Float, message:String):Void
    check(Math.isFinite(a) && Math.abs(a - b) < 0.00005, message + ': $a != $b');

  public static function main():Void trace('Suction payload checks passed (${run()} assertions)');

  static function checkContactFaces():Void {
    for (side in [false, true]) {
      var harness = new SimulationHarness(0.001, 5, 1), simulation = harness.simulation;
      defer harness.dispose();
      var vertices = [for (i in 0...8) for (axis in 0...3)
        axis == 2 ? ((i & 4) == 0 ? 0.0 : 0.02) : ((i & (1 << axis)) == 0 ? -0.01 : 0.01)];
      var runtime = simulation.addRobotAtPose(new RobotRuntimeBlueprint(1, 0, 1), [0, 0, 1], [0, 0, 0, 1], null,
        null, null, ToolGeometry.convex([vertices], 0.004), 0);
      var object = side ? harness.spawnBox([0.0136, 0, 1.005], [0.001, 0.004, 0.002], true, 0.01)
        : harness.spawnBox([0, 0, 1.022], [0.01, 0.01, 0.001], true, 0.01);
      var face = Transform3.from(new Vec3(0, 0, 0.02), Quat.fromAxisAngle(new Vec3(1, 0, 0), Math.PI / 2));
      var tool = new SimulatedSuctionTool(simulation, runtime, 0, 0, null, [new TestSuctionPayload(object, [object])],
        80, null, [{linkIndex: 0, linkFromContact: face}]);
      simulation.addStepObserver(tool);
      tool.actuate(true);
      harness.step(Int64.ofInt(1000000));
      check(side ? tool.held == null : tool.held == object,
        side ? "A nearby side contact cannot seal the declared cup face"
        : "A contact at the declared cup face must seal");
    }
  }

  /** Sealing leaves the part where it is, unless the tool declares the gap its plans hold it at. */
  static function checkHoldGap():Void {
    for (gap in ([null, 0.001]:Array<Null<Float>>)) {
      var harness = new SimulationHarness(0.001, 5, 1), simulation = harness.simulation;
      defer harness.dispose();
      var vertices = [for (i in 0...8) for (axis in 0...3)
        axis == 2 ? ((i & 4) == 0 ? 0.0 : 0.06) : ((i & (1 << axis)) == 0 ? -0.01 : 0.01)];
      var runtime = simulation.addRobotAtPose(new RobotRuntimeBlueprint(1, 0, 1), [0, 0, 1], [0, 0, 0, 1], null,
        null, null, ToolGeometry.convex([vertices], 0.004), 0);
      // The cup reaches past the link's own body; its face is at 1.06 m, 0.1 mm inside the part.
      var object = harness.spawnBox([0, 0, 1.0609], [0.01, 0.01, 0.001], true, 0.01);
      var tool = new SimulatedSuctionTool(simulation, runtime, 0, 0, null, [new TestSuctionPayload(object, [object])],
        80, null, null, gap);
      harness.step(Int64.ofInt(1000000));
      var before = simulation.objectPose(object).z;
      tool.actuate(true);
      tool.afterSimulationStep(Int64.ofInt(1000000));
      check(tool.held == object, "A part the cup overlaps seals");
      harness.step(Int64.ofInt(2000000));
      var expected = gap == null ? before : 1.062;
      near(simulation.objectPose(object).z, expected,
        gap == null ? "Sealing leaves the part in place" : "Sealing eases the part to the declared gap");
    }
  }

  public static function run():Int {
    checks = 0;
    checkContactFaces();
    checkHoldGap();
    var harness = new SimulationHarness(0.001, 5, 1), simulation = harness.simulation;
    {
      defer harness.dispose();
      var vertices = [for (i in 0...8) for (axis in 0...3)
        axis == 2 ? ((i & 4) == 0 ? 0.0 : 0.02) : ((i & (1 << axis)) == 0 ? -0.01 : 0.01)];
      var runtime = simulation.addRobotAtPose(new RobotRuntimeBlueprint(1, 0, 1), [0, 0, 1], [0, 0, 0, 1], null, null,
        null, ToolGeometry.convex([vertices], 0.004), 0);
      var root = harness.spawnBox([0.1, 0, 1.022], [0.01, 0.01, 0.001], true, 0.01);
      var child = harness.spawnBox([0, 0, 1.022], [0.01, 0.01, 0.001], true, 0.01);
      var joint = harness.space.session.createFixedJoint(root, child);
      var payload = new TestSuctionPayload(root, []);
      var payloads:Array<SimulatedSuctionPayload> = [payload];
      var tool = new SimulatedSuctionTool(simulation, runtime, 0, 0, null, payloads, 80);
      simulation.addStepObserver(tool);
      tool.actuate(true);
      harness.step(Int64.ofInt(1000000));
      check(tool.held == null, "A payload with no current contact bodies cannot seal");
      payload.replaceContacts([child]);
      for (tick in 2...4) harness.step(Int64.ofInt(tick * 1000000));
      check(tool.held == root, "A seal on the child must retain the complete payload root");
      check(simulation.objectCarrier(root).rawValue == simulation.linkBody(0, 0).rawValue,
        "Only the group root acquires the tool carrier");
      var before = simulation.objectPose(root), beforeChild = simulation.objectPose(child);
      harness.teleportRobot(0, [0, 0.05, 1]);
      harness.step(Int64.ofInt(4000000));
      near(simulation.objectPose(root).y - before.y, 0.05, "Transport moves the group root");
      near(simulation.objectPose(child).y - beforeChild.y, 0.05, "The contacted child follows its carried root");
      var press = harness.spawnBox([2, 2, 1], [0.01, 0.01, 0.01]);
      var measured = simulation.objectPose(root), pressPose = simulation.objectPose(press);
      var offset = new Transform3(measured.x - pressPose.x, measured.y - pressPose.y, measured.z - pressPose.z,
        measured.qx, measured.qy, measured.qz, measured.qw);
      harness.space.session.holdObjectFromObject(root, press, offset);
      var pressCarrier = simulation.objectCarrier(root);
      check(tool.carriedObject() == null, "The tool no longer owns motion after the press takes stock");
      tool.afterSimulationStep(Int64.ofInt(5000000));
      check(tool.held == root && simulation.objectCarrier(root).rawValue == pressCarrier.rawValue,
        "A retained seal must not steal the press-owned root");
      tool.actuate(false);
      harness.step(Int64.ofInt(5000000));
      check(tool.held == null && simulation.objectCarrier(root).rawValue == pressCarrier.rawValue,
        "Releasing a seal must retain another carrier's ownership");
      // Establish a fresh physical contact on the press-owned root, rather than
      // expecting valve-on alone to bridge the old holding-clearance gap.
      payload.replaceContacts([root]);
      var newContact = simulation.objectPose(root);
      harness.teleportRobot(0, [newContact.x, newContact.y, newContact.z - 0.001 - 0.02 + 0.0001]);
      tool.actuate(true);
      harness.step(Int64.ofInt(6000000));
      if (tool.held != root || simulation.objectCarrier(root).rawValue != pressCarrier.rawValue) {
        println('NEW_SEAL held=${tool.held == root} carrier=${simulation.objectCarrier(root).rawValue} expected=${pressCarrier.rawValue} contacts=${simulation.robotContacts(runtime).length}');
        for (contact in simulation.robotContacts(runtime))
          println('NEW_SEAL contact other=${contact.otherObject} carried=${contact.carriedObject} distance=${contact.distance}');
      }
      check(tool.held == root && simulation.objectCarrier(root).rawValue == pressCarrier.rawValue,
        "A new seal on clamped stock must not steal press ownership");
      harness.space.session.releaseObject(root);
      tool.afterSimulationStep(Int64.ofInt(6000000));
      check(tool.held == root && tool.carriedObject() == root,
        "Suction resumes carrying its sealed root once the press releases it");
      near(simulation.objectPose(root).y, measured.y, "Return handoff retains measured stock placement");
      harness.space.session.holdObjectFromObject(root, press, offset);
      tool.actuate(false);
      tool.afterSimulationStep(Int64.ofInt(7000000));
      check(tool.held == null && simulation.objectCarrier(root).rawValue == pressCarrier.rawValue,
        "Valve-off must forget the seal without releasing the press-owned root");
      harness.stop();
      joint.dispose();
    }
    return checks;
  }
}
