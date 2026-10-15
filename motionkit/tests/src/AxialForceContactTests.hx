import haxe.Int64;
import robotkit.model.RobotModel;
import robotkit.model.Link;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Frame;
import robotkit.model.CollisionShape;
import robotkit.model.CollisionShape.ContactSurface;
import robotkit.manipulation.Manipulator;
import robotkit.manipulation.AxialAdmittance;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.spatial.Vec3;
import motionkit.robot.ServoSession;
import motionkit.robot.AxialForceRunner;

/** Real MuJoCo pad/wall contacts; this test never substitutes a calculated force. */
class AxialForceContactTests {
  public static function main():Void {
    sys.FileSystem.createDirectory("build");
    var report = "build/contact-force.json";
    if (sys.FileSystem.exists(report)) sys.FileSystem.deleteFile(report);
    contactWindowChecks();
    var results:Array<Dynamic> = [];
    for (mode in ["velocity-refusal","position","disturbed","missing","overload","unsettled"]) results.push(exercise(mode));
    sys.io.File.saveContent(report,haxe.Json.stringify({backend:"MuJoCo",lengthUnit:"m",forceUnit:"N",trials:results},null,"\t"));
    Sys.println("MuJoCo force regulation: six physical contact acceptance/refusal cases passed.");
  }
  static function contactWindowChecks():Void {
    var badOptions:Array<{backend:Int,options:nativekit.sim.SimWorldOptions}> = [
      {backend:1,options:{noSlipIterations:-1}},
      {backend:1,options:{noSlipTolerance:1e-12}},
      {backend:1,options:{noSlipIterations:3,noSlipTolerance:Math.NaN}},
      {backend:0,options:{noSlipIterations:3}},
      {backend:1,options:{solverMemoryBytes:Int64.ofInt(0)}},
      {backend:1,options:{solverMemoryBytes:Int64.ofInt(-1)}},
      {backend:0,options:{solverMemoryBytes:Int64.ofInt(64*1024*1024)}}
    ];
    for (bad in badOptions) {
      var rejected = false, invalid:Null<SimulationHarness> = null;
      try invalid = new SimulationHarness(0.01,1,bad.backend,bad.options) catch (_:Dynamic) rejected = true;
      if (invalid != null) invalid.dispose();
      if (!rejected) throw "Invalid or unsupported typed NoSlip options must fail rather than being ignored";
    }
    var harness = new SimulationHarness(0.01,40,1,{contactWindows:true,noSlipIterations:30,noSlipTolerance:1e-12,
      solverMemoryBytes:Int64.ofInt(64*1024*1024)});
    var ground = harness.spawnBox([0,0,-0.01],[0.1,0.1,0.01]);
    var part = harness.spawnBox([0.02,0,0.1],[0.01,0.01,0.01],true,1);
    var partBody = part.nativeBody(), groundBody = ground.nativeBody();
    var frame = harness.space.session.capture();
    if (frame.contactWindowOn(partBody,groundBody) != null) throw "Before stepping, a contact interval must be unavailable";
    frame.dispose();
    try {
      harness.step(); frame = harness.space.session.capture();
      var empty = frame.contactWindowOn(partBody,groundBody);
      if (empty == null || empty.substepCount != 40 || empty.impulseZNs != 0 || empty.peakPairLoadN != 0)
        throw "Free flight must have an available measured zero impulse";
      frame.dispose();
      for (_ in 0...100) harness.step();
      frame = harness.space.session.capture();
      var held = frame.contactWindowOn(partBody,groundBody);
      if (held == null || Math.abs(held.durationSeconds-0.01) > 1e-12 || held.endTimeSeconds != frame.simulationTime())
        throw "The applied contact window must share its captured frame's clock";
      var pose = frame.objectPose(part), load = held.meanWrenchOn(partBody,[pose.x,pose.y,pose.z]);
      var reaction = held.meanWrenchOn(groundBody,[pose.x,pose.y,pose.z]);
      if (Math.abs(load.forceZ-9.81) > 0.02 || Math.abs(load.torqueY) > 1e-5 ||
          reaction.forceZ != -load.forceZ || held.peakPairLoadN < load.forceZ-1e-8)
        throw "Measured mean load must balance weight with correct action/reaction and moment translation";
      part.setMass(2);
      var massChanged = harness.space.session.capture();
      var pending = massChanged.contactWindowOn(partBody,groundBody);
      if (pending == null || pending.impulseZNs != held.impulseZNs)
        throw "A queued mass change must preserve the last completed tick's capture";
      massChanged.dispose(); harness.step();
      for (_ in 0...100) harness.step();
      var heavier = harness.space.session.capture();
      var heavierLoad = heavier.contactWindowOn(partBody,groundBody);
      if (heavierLoad == null || Math.abs(heavierLoad.meanWrenchOn(partBody).forceZ-19.62) > 0.02)
        throw "Completed ticks must measure the updated body's physical weight";
      heavier.dispose();
      harness.teleportObject(part,[0.02,0,0.2]);
      var changed = harness.space.session.capture();
      if (changed.contactWindowOn(partBody,groundBody) != null)
        throw "Editing a body must invalidate the old interval in new captures";
      changed.dispose();
      var retained = frame.contactWindowOn(partBody,groundBody);
      if (retained == null || retained.impulseZNs != held.impulseZNs || empty.impulseZNs != 0)
        throw "Retained contact windows must not change after later steps or edits";
      harness.dispose();
      retained = frame.contactWindowOn(partBody,groundBody);
      if (retained == null || retained.impulseZNs != held.impulseZNs)
        throw "Captured interval data must survive its source world's disposal";
      frame.dispose();
      Sys.println("Contact windows: typed mean wrench, zero/unavailable, clock, reference point and immutable capture checks passed.");
    } catch (failure:Dynamic) {frame.dispose(); harness.dispose(); throw failure;}
  }
  static function exercise(mode:String):Dynamic {
    var model = new RobotModel("force-contact-axis");
    model.collisionApproximation = robotkit.model.CollisionApproximation.None;
    var base = model.addLink(new Link("base")), pad = model.addLink(new Link("pad"));
    pad.mass = 1; pad.inertiaTensor = [0.00004,0,0,0,0.00004,0,0,0,0.00004];
    var shape = new CollisionShape(collisionkit.CollisionGeometry.Sphere(0.01));
    shape.surface = new ContactSurface([0,0,0],3,0.005,1);
    pad.collisionShapes = [shape];
    var joint = model.addJoint(new Joint("press",JointType.Prismatic,base,pad));
    joint.axis = [1,0,0]; joint.limits.lower = -0.01; joint.limits.upper = 0.01;
    joint.limits.velocity = 0.05; joint.limits.maxAcceleration = 1; joint.limits.effort = 20;
    var tcp = model.addFrame(new Frame("tcp",pad)), arm = new Manipulator(model,base.id,tcp.id);
    var harness = new SimulationHarness(0.01,4,1);
    var runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(model,new robotkit.profile.RobotProfile()));
    var robot = new SimulatedRobot("force-axis",runtime,model.name,["base","pad"],["press"]);
    var wall = mode == "missing" ? null : harness.spawnBox([0.0303,0,0],[0.02,0.04,0.04]);
    var ticks = 0;
    for (_ in 0...20) harness.step(Int64.fromFloat(++ticks*10000000.0));
    var servo = mode == "velocity-refusal" ? new ServoSession(robot,arm) : ServoSession.positionTracking(robot,arm);
    var peak = 0.0;
    var changed = false;
    var limit = mode == "overload" ? 3.0 : 20.0;
    var samples:Array<Dynamic> = [];
    try {
      var body = harness.simulation.linkBody(0,1);
      var force = new AxialForceRunner(servo,() -> {
        var frame = harness.space.session.capture();
        var load = frame.contactWrenchOn(body);
        // The runtime stamps this same physics time by truncating to nanoseconds.
        var stamp = Int64.fromFloat(frame.simulationTime()*1e9);
        frame.dispose();
        if (stamp != robot.snapshot().sourceTimestampNs) throw 'Contact feedback: physical frame ${Int64.toStr(stamp)} and robot ${Int64.toStr(robot.snapshot().sourceTimestampNs)} source clocks differ at tick $ticks';
        var value = load == null ? 0.0 : -load.forceX;
        peak = Math.max(peak,Math.abs(value));
        if (peak > limit) throw 'Contact limit: pad/wall load exceeded $limit N';
        return {available:load != null,sourceClockId:robot.snapshot().sourceClockId,timeNs:stamp,forceN:value};
      },new Vec3(1,0,0),new AxialAdmittance(0.5,100,2,0.005,0.1,-0.001,0.003,0.010001),
        0.03,3.5,mode == "unsettled" ? 1e-12 : 0.1,0.25,0.00001,0.0001,0.00005);
      while (!force.stopped && ticks < 600) {
        if (!changed && (mode == "disturbed" || mode == "overload") && force.stableSeconds >= 0.05) {
          harness.teleportObject(wall,[0.0303+(mode == "disturbed" ? 0.00015 : -0.0002),0,0]);
          changed = true;
        }
        force.update();
        if (ticks%10 == 0) samples.push({timeSeconds:Int64.toFloat(robot.snapshot().sourceTimestampNs)*1e-9,
          x:robot.snapshot().positions.get(0),v:robot.snapshot().velocities.get(0),forceN:force.lastForceN});
        harness.step(Int64.fromFloat(++ticks*10000000.0));
      }
      // The host stops updating after the observed stop; the inner position
      // drive must maintain accepted preload without a creeping reference.
      for (_ in 0...50) harness.step(Int64.fromFloat(++ticks*10000000.0));
      var finalFrame = harness.space.session.capture();
      var heldLoad = finalFrame.contactWrenchOn(body); finalFrame.dispose();
      if (heldLoad == null) throw "Post-stop force evidence is unavailable";
      var heldForce = -heldLoad.forceX;
      var result:Dynamic = {mode:mode,backend:"MuJoCo",peakForceN:peak,heldForceN:heldForce,fixtureMoved:changed,
        accepted:force.completed(),failure:force.failure,stableSeconds:force.stableSeconds,samples:samples};
      sys.io.File.saveContent('build/contact-force-$mode.json',haxe.Json.stringify(result,null,"\t"));
      Sys.println('Physical axial force $mode: completed=${force.completed()} held=$heldForce peak=$peak stable=${force.stableSeconds} failure=${force.failure}');
      if (!force.stopped || Math.abs(robot.snapshot().velocities.get(0)) > 1e-5) throw '$mode failed to reach measured rest';
      if (mode == "position" || mode == "disturbed") {
        if (!force.completed() || Math.abs(heldForce-2) > 0.1 || force.stableSeconds < 0.25)
          throw '$mode contact regulation failed: ${force.failure}';
        if (mode == "disturbed" && !changed) throw "Fixture disturbance was not executed";
      } else {
        if (force.completed() || force.failure == null) throw '$mode must refuse acceptance';
        if (mode == "overload") {
          if (!changed || peak <= limit || heldForce > limit || force.failure.indexOf("Contact limit:") < 0)
            throw "A measured overload must stop, remove stored position error and refuse acceptance";
        } else if (mode == "unsettled") {
          if (force.failure.indexOf("acquisition deadline") < 0 || force.lastForceN == null ||
              cast(force.lastForceN,Float) < 1.5 || Math.abs(heldForce-cast(force.lastForceN,Float)) > 0.1)
            throw "An unmet load-band deadline must refuse acceptance and brake without discarding a loaded reference";
        } else if (force.failure.indexOf("acquisition deadline") < 0)
          throw '$mode must exhaust its bounded search without fabricated preload: ${force.failure}';
      }
      servo.dispose(); harness.dispose(); return result;
    } catch (error:Dynamic) {servo.dispose();harness.dispose();throw error;}
  }
}
