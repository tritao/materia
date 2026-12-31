package tests;

import app.EditorApp;
import app.Present;
import materia.human.sim.HumanWorkerSignals;
import materia.human.sim.WorkerObjectData.WorkerObjectDataCodec;
import materia.human.sim.WorkforceSessionProvider;
import materia.human.ui.HumanWorkerKind;
import materia.machine.sim.ui.SensorConfiguration;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** Runs the saved worker document in the application's shared SimKit session. */
class WorkerDemoTests {
  public static function main():Int {
    try {
      run();
      println("Worker document tests passed");
      return 0;
    } catch (error:Exception) {
      println('Worker document tests failed: $error');
      return 1;
    }
  }

  static function run():Void {
    if (std.process.Environment.variable("APP_BODYCLEAR") != null) {
      bodyClearance();
      return;
    }
    bodyClearance();
    linkBounds();
    motionCodec();
    final editor = EditorApp();
    editor.enableWorkerDemo();
    if (SensorConfiguration.of(editor.session).model.links[1].collisionShapes.length
      != 1) {
      throw "Saved arm collision shape did not survive document loading";
    }
    final worker = WorkforceSessionProvider.worker(materia.machine.sim.ui.ApplicationSimulation.of(editor),
      "worker-demo");
    if (worker == null) throw "Saved document did not create a worker";
    if (editor.session.path != null) throw "Demo should open as an untitled copy";
    final saved =
      std.fs.Files.readText(materia.project.scene.RepositoryFiles.resolve("app/examples/worker-rack-to-table.materia"))
      .unwrap();
    if (!saved.contains('"human-worker"')
      || saved.contains('"humans"')) {
      throw "Example does not use document workers exclusively";
    }
    final example = std.json.Json.parse(saved).unwrap().asObject();
    final motion = example?.array("robotMotions");
    if (motion == null || motion.length != 1) throw "Example has no document-owned robot motion";
    final authored = [for (record in editor.scene.records()) if (record.id == "worker-demo") record][0];
    final authoredWorker = WorkerObjectDataCodec.read(authored);
    if (authoredWorker == null || !authoredWorker.job.contains('"offset":[0.1,-0.05]'))
      throw "Acceptance example does not exercise a placement offset";
    var sawRack = false;
    var sawTable = false;
    var leftRack = false;
    var separationCount = 0;
    var inRackAtEnd = false;
    var checkedJump = false;
    var minSeparation = Math.POSITIVE_INFINITY;
    var maxSeparation = 0.0;
    var firstLink:Null<Array<Float>> = null;
    var linkTravel = 0.0;
    var previousPart:Null<Array<Float>> = null;
    var sawHeld = false;
    var sawRelease = false;
    var releaseDistance = Math.POSITIVE_INFINITY;
    final partObject = materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentObject("worker-demo-part");
    if (partObject == null) throw "Part has no simulation body";
    if (partObject.motion != materia.sim.MotionType.Dynamic) throw "Placed part is not dynamic";
    final noCarrier =
      Present.of(materia.machine.sim.ui.ApplicationSimulation.of(editor).activeSession()).objectCarrier(partObject);
    worker.onTick = (_, signals:HumanWorkerSignals) -> {
      if (signals.zones.contains("worker-demo-rack")) sawRack = true;
      if (sawRack && !signals.zones.contains("worker-demo-rack")) leftRack = true;
      inRackAtEnd = signals.zones.contains("worker-demo-rack");
      if (signals.zones.contains("worker-demo-table")) sawTable = true;
      final distance = signals.separation.get(SensorConfiguration.of(editor.session).robotId);
      if (distance == null || !Math.isFinite(distance)) throw "Robot separation is unavailable";
      separationCount++;
      minSeparation = Math.min(minSeparation, distance);
      maxSeparation = Math.max(maxSeparation, distance);
    };
    for (tick in 0...1800) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      final carrier =
        Present.of(materia.machine.sim.ui.ApplicationSimulation.of(editor).activeSession()).objectCarrier(partObject);
      if (carrier != noCarrier) sawHeld = true;
      if (sawHeld && carrier == noCarrier && !sawRelease) {
        sawRelease = true;
        final root = worker.body.rootTransform();
        final partAtRelease =
          [for (item in materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentVisualState()) if (item.id
          == "worker-demo-part") item.position][0];
        releaseDistance = Math.sqrt(Math.pow(root[12] - partAtRelease[0],
          2) + Math.pow(root[13] - partAtRelease[1], 2));
      }
      final link = materia.machine.sim.ui.ApplicationSimulation.of(editor).visualState()[0].links[1].rotation;
      if (firstLink == null) firstLink = link.copy();
      linkTravel = Math.max(linkTravel,
        Math.sqrt(Math.pow(link[0] - firstLink[0], 2) + Math.pow(link[1] - firstLink[1],
        2) + Math.pow(link[2] - firstLink[2],
        2) + Math.pow(link[3] - firstLink[3],
        2)));
      final part =
        [for (item in materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentVisualState()) if (item.id
        == "worker-demo-part") item.position];
      if (part.length != 1) throw "Part is missing during simulation";
      final current = part[0];
      if (previousPart != null && current[1] > 1.2) {
        checkedJump = true;
        final jump = distance(current, previousPart);
        if (jump > 0.15) throw 'Part jumped $jump metres near the table at tick $tick';
      }
      previousPart = current;
      if (worker.currentJobDone() && tick > 900) break;
    }
    var restingSpeed = Math.POSITIVE_INFINITY;
    var settled:Null<Array<Float>> = null;
    for (tick in 0...450) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      final now =
        [for (item in materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentVisualState()) if (item.id
        == "worker-demo-part") item.position][0];
      if (settled != null)
        restingSpeed = distance(now, settled) / materia.machine.sim.ui.ApplicationSimulation.of(editor).timestep;
      settled = now;
      if (tick >= 90 && restingSpeed < 0.001) break;
    }
    final pose = [for (item in materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentVisualState())
      if (item.id == "worker-demo-part") item][0];
    final table = [for (item in editor.scene.records()) if (item.id == "worker-demo-table") item][0];
    final part = [for (item in editor.scene.records()) if (item.id == "worker-demo-part") item][0];
    final horizontal = Math.sqrt(Math.pow(pose.position[0] - (table.x + 0.1),
      2) + Math.pow(pose.position[1] - (table.y - 0.05),
      2));
    final vertical = Math.abs(pose.position[2] - (table.z + table.depth / 2 + part.depth / 2));
    final tilt = Math.sqrt(pose.rotation[0] * pose.rotation[0] + pose.rotation[1] * pose.rotation[1]);
    if (!sawRelease || releaseDistance >= 1.0 || !worker.currentJobDone()
      || worker.currentJobFailure() != null || horizontal > 0.02 || vertical > 0.01 || restingSpeed > 0.001 || tilt
      > 0.02) {
      throw 'Worker missed target: failure=${worker.currentJobFailure()} pose=${pose.position} rotation=${pose.rotation} horizontal=$horizontal vertical=$vertical speed=$restingSpeed tilt=$tilt';
    }
    if (!sawRack || !leftRack || inRackAtEnd || !sawTable || !checkedJump
      || separationCount < 100 || !Math.isFinite(minSeparation) || linkTravel < 0.1 || maxSeparation - minSeparation
      < 0.1) {
      throw 'Worker safety stream is incomplete: rack=$sawRack left=$leftRack table=$sawTable count=$separationCount linkTravel=$linkTravel range=${maxSeparation-minSeparation}';
    }
    println('worker document placement: horizontal=$horizontal vertical=$vertical speed=$restingSpeed');
    resetMidJob();
    stalledRealtime();
    final roundTrip = "build/worker-demo-motion-roundtrip.materia";
    editor.session.save(roundTrip);
    final savedRoot = std.json.Json.parse(std.fs.Files.readText(roundTrip).unwrap()).unwrap().asObject();
    final savedMotion = savedRoot?.array("robotMotions");
    if (savedMotion == null || savedMotion.length != 1) throw "Saving the document lost its robot motion";
    final scene = editor.scene.nativeScene();
    var snapshot = scene.snapshot();
    final nodeCount = snapshot.nodeCount();
    snapshot.dispose();
    final bad = [for (item in editor.scene.records()) if (item.id == "worker-demo") item][0];
    final original = WorkerObjectDataCodec.read(bad);
    if (original == null) throw "Worker data missing";
    HumanWorkerKind.setWorkerData(editor.scene, "worker-demo", {
      asset: original.asset,
      job: "{broken",
      zones: original.zones
    });
    for (_ in 0...2) {
      if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
        editor.scene, Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw "Malformed job prevented a recoverable simulation rebuild";
      }
      if (Present.of(WorkforceSessionProvider.worker(materia.machine.sim.ui.ApplicationSimulation.of(editor),
        "worker-demo")).currentJobFailure()
        == null) {
        throw "Malformed job has no failure signal";
      }
      snapshot = scene.snapshot();
      final after = snapshot.nodeCount();
      snapshot.dispose();
      if (after != nodeCount) throw 'Rebuild leaked character nodes: $nodeCount -> $after';
    }
    HumanWorkerKind.setWorkerData(editor.scene, "worker-demo", {
      asset: original.asset,
      job: original.job,
      zones: ["missing-zone"]
    });
    for (_ in 0...2) {
      if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
        editor.scene, Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw "Unknown worker zone prevented simulation rebuild";
      }
      if (WorkforceSessionProvider.worker(materia.machine.sim.ui.ApplicationSimulation.of(editor),
        "worker-demo") == null) {
        throw "Worker was lost with its missing zone";
      }
      if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).collisionWarnings.join(" ").contains("missing-zone"))
        throw "Missing zone has no warning";
      if (!WorkforceSessionProvider.warnings(materia.machine.sim.ui.ApplicationSimulation.of(editor),
        "worker-demo").join(" ").contains("missing-zone")) {
        throw "Missing zone warning is not attached to its worker";
      }
      snapshot = scene.snapshot();
      final after = snapshot.nodeCount();
      snapshot.dispose();
      if (after != nodeCount) throw 'Rebuild leaked character nodes: $nodeCount -> $after';
    }
    editor.scene.select("worker-demo");
    var missingZoneField:Null<haxeon.ui.properties.PropertyDescriptor> = null;
    for (field in editor.scene.properties()) {
      if (field.label == "Missing zone: missing-zone") missingZoneField = field;
    }
    if (missingZoneField == null) throw "Inspector cannot remove a dangling zone";
    switch haxeon.ui.properties.PropertyBinding(missingZoneField,
      editor.scene.context()).apply(haxeon.ui.properties.PropertyValue.Bool(false)) {
      case Rejected(message):
        throw 'Removing dangling zone failed: $message';
      case Pending(_):
        throw 'An editor property edit stayed pending; scene edits commit at once';
      case Applied, Unchanged:
    }
    final cleaned = editor.scene.object("worker-demo");
    final cleanedWorker = cleaned == null ? null : WorkerObjectDataCodec.fromExtensions(cleaned.extensions);
    if (cleanedWorker == null
      || cleanedWorker.zones.contains("missing-zone")) {
      throw "Dangling zone remained selected";
    }
    try HumanWorkerKind.setWorkerData(editor.scene, "worker-demo",
      {asset: "sim/anim/assets/props/wrench.glb", job: original.job, zones: original.zones}) catch (error:Exception)
      throw 'Bad asset edit failed: $error';
    final failedPreview = scene.snapshot();
    final failedPreviewNodes = failedPreview.nodeCount();
    failedPreview.dispose();
    for (_ in 0...3) {
      try editor.scene.syncRenderContributors() catch (error:Exception)
        throw 'Bad asset preview refresh failed: $error';
      if (materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
        editor.scene, Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw "Non-humanoid character unexpectedly rebuilt";
      }
      snapshot = scene.snapshot();
      final after = snapshot.nodeCount();
      snapshot.dispose();
      if (after != failedPreviewNodes) throw 'Bad asset leaked scene nodes: $failedPreviewNodes -> $after';
    }
    editor.dispose();
  }

  /** Diagnostic (APP_BODYCLEAR=1): the example's job with every body capsule measured against its rack and table slabs. */
  static function bodyClearance():Void {
    var walkDepth = 0.0;
    var walkName = "";
    final editor = EditorApp();
    editor.enableWorkerDemo();
    final found = WorkforceSessionProvider.worker(materia.machine.sim.ui.ApplicationSimulation.of(editor),
      "worker-demo");
    if (found == null) throw "No worker";
    final worker:materia.human.sim.HumanWorker = found;
    final body = worker.body;
    final proxy = materia.human.HumanBodyProxy.standard(body.character.pose, body.description);
    // x, y, z centre and half extents of the example's rack and table.
    final boxes = [[0.9, -0.2, 1.01, 0.4, 0.4, 0.05], [2.4, 1.8, 1.01, 0.4, 0.4, 0.05]];
    final worst:Map<String, String> = Map();
    final depths:Map<String, Float> = Map();
    for (tick in 0...1800) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      final placed = proxy.place(body.character.pose, body.rootTransform());
      for (index in 0...proxy.capsules.length) {
        final capsule = proxy.capsules[index];
        final at = placed[index];
        final q = at.rotation;
        final x = q[0];
        final y = q[1];
        final z = q[2];
        final w = q[3];
        final axis = [2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y)];
        for (b in 0...boxes.length) {
          for (step in 0...9) {
            final k = -capsule.length * 0.5 + capsule.length * step / 8.0;
            final box = boxes[b];
            final d = [
              at.center[0] + axis[0] * k - box[0],
              at.center[1] + axis[1] * k - box[1],
              at.center[2] + axis[2] * k - box[2]
            ];
            final qx = Math.abs(d[0]) - box[3];
            final qy = Math.abs(d[1]) - box[4];
            final qz = Math.abs(d[2]) - box[5];
            final outside = Math.sqrt(Math.pow(Math.max(qx, 0.0),
              2) + Math.pow(Math.max(qy, 0.0), 2) + Math.pow(Math.max(qz, 0.0), 2));
            final depth = capsule.radius - (outside > 0.0 ? outside : Math.max(qx, Math.max(qy, qz)));
            // On the walk step (1) from the rack to the table, the torso, legs and head stay out of the slabs (arms and hands are reaching then).
            final arm = capsule.name.contains("arm") || capsule.name.contains("hand");
            if (!arm && worker.currentStep() == 1 && body.walker.isWalking() && depth > walkDepth) {
              walkDepth = depth;
              walkName = capsule.name + " at tick " + tick + (b == 0 ? " in the rack" : " in the table");
            }
            if (depth > 0.0 && (!depths.exists(capsule.name) || depth > depths.get(capsule.name))) {
              depths.set(capsule.name, depth);
              worst.set(capsule.name, (b == 0 ? "rack" : "table") + " at tick " + tick + " ("
                + worker.currentActionLabel() + (body.walker.isWalking() ? "+walking" : "") + ")");
            }
          }
        }
      }
      if (worker.currentJobDone() && tick > 300) break;
    }
    editor.dispose();
    final lines:Array<String> = [
      for (name => depth in depths) name + " " + Math.round(depth * 1000) + " mm in the " + worst.get(name)
    ];
    lines.sort((a, b) -> std.Comparison.compare(a, b));
    if (walkDepth > 0.02) {
      throw "Walking from the rack to the table, the worker's " + walkName + " went " + Math.round(walkDepth * 1000)
        + " mm into a platform";
    }
    println("CLEAR example: " + (lines.length == 0 ? "no capsule inside a slab" : lines.join("; ")));
  }

  /**
   * Resetting in the middle of a job puts the worker, its drawn character and the
   * part back at the start, and the job then runs to the same end as a fresh one.
   */
  static function resetMidJob():Void {
    final editor = EditorApp();
    editor.enableWorkerDemo();
    final worker = WorkforceSessionProvider.worker(materia.machine.sim.ui.ApplicationSimulation.of(editor),
      "worker-demo");
    final part = materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentObject("worker-demo-part");
    final session = materia.machine.sim.ui.ApplicationSimulation.of(editor).activeSession();
    if (worker == null || part == null || session == null) throw "Reset demo is missing its worker or part";
    final free = session.objectCarrier(part);
    final partPose =
      () -> [for (item in materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentVisualState()) if (item.id
      == "worker-demo-part") item.position][0];
    final start = partPose();
    var heldFor = 0;
    var ticks = 0;
    while (heldFor < 30 && ticks < 1800) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      ticks++;
      if (session.objectCarrier(part) != free) heldFor++;
    }
    if (heldFor < 30) throw "The worker never picked the part up before the reset";
    final away = worker.body.rootTransform();
    if (Math.abs(away[12]) + Math.abs(away[13]) < 0.1) throw "The worker had not moved before the reset";

    if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).reset()) throw "Reset failed";
    final root = worker.body.rootTransform();
    if (Math.abs(root[12]) > 1e-9
      || Math.abs(root[13]) > 1e-9) {
      throw 'Reset left the worker at ${root[12]}, ${root[13]}';
    }
    if (worker.currentJobDone() || worker.currentStep() != 0) throw "Reset did not restart the worker's job";
    if (distance(partPose(), start) > 1e-6) throw "Reset did not return the part to the rack";
    // The character drawn in the scene follows the worker, not the state it had before the reset.
    final snapshot = editor.scene.nativeScene().snapshot();
    final drawn = snapshot.findNode(worker.body.character.root);
    if (drawn == null) throw "The drawn worker is missing after a reset";
    final drawnX = drawn.worldTransform().element(12);
    final drawnY = drawn.worldTransform().element(13);
    snapshot.dispose();
    if (Math.abs(drawnX - root[12]) > 1e-6
      || Math.abs(drawnY - root[13]) > 1e-6) {
      throw 'The drawn worker stayed at $drawnX, $drawnY after a reset';
    }

    for (tick in 0...1800) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      if (worker.currentJobDone() && tick > 900) break;
    }
    var settled:Null<Array<Float>> = null;
    var speed = Math.POSITIVE_INFINITY;
    for (tick in 0...450) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      final now = partPose();
      if (settled != null)
        speed = distance(now, settled) / materia.machine.sim.ui.ApplicationSimulation.of(editor).timestep;
      settled = now;
      if (tick >= 90 && speed < 0.001) break;
    }
    final table = [for (item in editor.scene.records()) if (item.id == "worker-demo-table") item][0];
    final record = [for (item in editor.scene.records()) if (item.id == "worker-demo-part") item][0];
    final horizontal = Math.sqrt(Math.pow(Present.of(settled)[0] - (table.x + 0.1),
      2) + Math.pow(Present.of(settled)[1] - (table.y - 0.05), 2));
    final vertical = Math.abs(Present.of(settled)[2] - (table.z + table.depth / 2 + record.depth / 2));
    if (!worker.currentJobDone() || worker.currentJobFailure() != null || horizontal > 0.02 || vertical
      > 0.01) {
      throw 'The job after a reset missed the table: failure=${worker.currentJobFailure()} horizontal=$horizontal vertical=$vertical';
    }
    println('reset mid-job: worker, drawn character and part returned; rerun placed the part horizontal=$horizontal vertical=$vertical');
    editor.dispose();
  }

  /**
   * The realtime session is pumped from the editor's loop, so frames that stall
   * for many ticks must still deliver the part: the worker is fed per tick on
   * the simulation clock, not per frame.
   */
  static function stalledRealtime():Void {
    final editor = EditorApp();
    editor.enableWorkerDemo(0, true);
    final worker = WorkforceSessionProvider.worker(materia.machine.sim.ui.ApplicationSimulation.of(editor),
      "worker-demo");
    if (worker == null) throw "Realtime demo created no worker";
    final deadline = std.time.Clock.unixTime() + 90.0;
    var frame = 0;
    while (!worker.currentJobDone() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      // Three quick frames, then one that stalls for about four ticks.
      std.time.Clock.sleep(frame++ % 4 == 3 ? 0.045 : 0.004);
    }
    if (!worker.currentJobDone() || worker.currentJobFailure()
      != null) {
      throw 'Stalled realtime job did not finish: failure=${worker.currentJobFailure()}';
    }
    final settleUntil = std.time.Clock.unixTime() + 4.0;
    while (std.time.Clock.unixTime() < settleUntil) {
      editor.tick();
      std.time.Clock.sleep(0.004);
    }
    final pose = [for (item in materia.machine.sim.ui.ApplicationSimulation.of(editor).environmentVisualState())
      if (item.id == "worker-demo-part") item][0];
    final table = [for (item in editor.scene.records()) if (item.id == "worker-demo-table") item][0];
    final part = [for (item in editor.scene.records()) if (item.id == "worker-demo-part") item][0];
    final horizontal = Math.sqrt(Math.pow(pose.position[0] - (table.x + 0.1),
      2) + Math.pow(pose.position[1] - (table.y - 0.05),
      2));
    final vertical = Math.abs(pose.position[2] - (table.z + table.depth / 2 + part.depth / 2));
    if (horizontal > 0.02
      || vertical > 0.01) {
      throw 'Stalled realtime run missed the table: horizontal=$horizontal vertical=$vertical';
    }
    println('stalled realtime placement: horizontal=$horizontal vertical=$vertical');
    editor.dispose();
  }

  static function distance(a:Array<Float>,
      b:Array<Float>):Float return Math.sqrt(Math.pow(a[0] - b[0], 2) + Math.pow(a[1] - b[1],
    2) + Math.pow(a[2] - b[2],
    2));

  static function motionCodec():Void {
    final tracks = materia.project.RobotMotionTrack.decode([{
      version: 1,
      robotId: "arm",
      joint: 0,
      loop: true,
      keys: [{time: 0.0, position: 0.0}, {time: 1.0, position: 0.6}, {time: 2.0, position: 0.0}]
    }]);
    if (tracks.length != 1 || Math.abs(tracks[0].sample(0.5) - 0.3) > 1e-9
      || Math.abs(tracks[0].sample(2.5) - 0.3) > 1e-9
      || materia.project.RobotMotionTrack.decode([tracks[0].record()]).length
      != 1) {
      throw "Robot motion interpolation or codec failed";
    }
    var rejected = false;
    try materia.project.RobotMotionTrack.decode([{
      version: 1,
      robotId: "arm",
      joint: 0,
      loop: true,
      keys: [{time: 0.0, position: 0.0}, {time: 0.0, position: 1.0}]
    }]) catch (_:Exception) rejected = true;
    if (!rejected) throw "Robot motion accepted non-increasing key times";
  }

  static function linkBounds():Void {
    final quarter = Math.sqrt(0.5);
    final center = materia.process.session.RobotLinkBounds.worldCenter([1.0,
      2.0, 1.3], [0.0, 0.0, quarter, quarter], [
        0.45,
        0.0,
        0.0
      ]);
    if (Math.abs(center.x - 1.0) > 0.000000001
      || Math.abs(center.y - 2.45) > 0.000000001) {
      throw "Link bound centre did not follow its rotation";
    }
  }
}
