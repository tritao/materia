import materia.assembly.AssemblyFrames;
import materia.process.screwdriving.SceneBlowFeed;
import materia.process.screwdriving.SceneBlowFeed.SceneBlowFeeds;
import materia.process.screwdriving.SceneScrewDefinition;
import materia.process.screwdriving.SceneScrewInvocation.ScrewInvocation;
import materia.process.screwdriving.ScrewdrivingArtifact;

/** Explicit acquisition modes and one receiver packet survive the current wire format. */
class SceneBlowFeedTests {
  static var checks = 0;
  static function check(on:Bool, label:String):Void {
    if (!on) throw label;
    checks++;
  }
  static function rejects(run:() -> Void, label:String):Void {
    var failed = false;
    try run() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function withJob(j:SceneScrewDefinition.SceneScrew,
      ?delivery:materia.process.screwdriving.SceneScrewDefinition.ScrewDeliveryMode,
      ?pickup:materia.assembly.AssemblyRecord.AssemblyFrame,
      clearPresenter:Bool = false):SceneScrewDefinition.SceneScrew return {
        fastening: j.fastening,
        screw: j.screw,
        frame: j.frame,
        threadFace: j.threadFace,
        presenter: clearPresenter ? null : j.presenter,
        presentSensor: clearPresenter ? null : j.presentSensor,
        socket: j.socket,
        pickup: clearPresenter ? null : (pickup ?? j.pickup),
        entry: j.entry,
        seat: j.seat,
        hole: j.hole,
        leadMm: j.leadMm,
        hand: j.hand,
        slot: j.slot,
        program: j.program,
        simulation: j.simulation,
        approach: j.approach,
        recovery: j.recovery,
        delivery: delivery ?? j.delivery,
        clamped: j.clamped
      };

  static function withFeed(p:SceneBlowFeed, ?socketConnector:String, ?receiptSensor:String,
      ?inventory:Array<String>, ?airPulse:Float, ?airPressureBar:Float,
      ?externalTubeLengthMm:Float):SceneBlowFeed return {
        id: p.id,
        receiver: p.receiver,
        socketConnector: socketConnector ?? p.socketConnector,
        receiptSensor: receiptSensor ?? p.receiptSensor,
        inventory: inventory ?? p.inventory,
        bufferCapacity: p.bufferCapacity,
        trackDelay: p.trackDelay,
        deliveryDelay: p.deliveryDelay,
        deliveryTimeout: p.deliveryTimeout,
        airPulse: airPulse ?? p.airPulse,
        airPressureBar: airPressureBar ?? p.airPressureBar,
        tube: p.tube,
        externalTubeLengthMm: externalTubeLengthMm ?? p.externalTubeLengthMm,
        minimumBendRadiusMm: p.minimumBendRadiusMm,
        receivingAngularSpeed: p.receivingAngularSpeed,
        receivingFeedSpeed: p.receivingFeedSpeed
      };

  public static function run():Void {
    checks = 0;
    final baseJob = @:privateAccess SceneScrewTests.job();
    final job = withJob(baseJob, BlowFeed("blow"), null, true);
    SceneScrewDefinition.validate(job, ["screw1", "work", "clamp"]);
    check(true, "Blow mode needs no remote presenter");
    final fakePickup = withJob(job, null, AssemblyFrames.identity());
    rejects(() -> SceneScrewDefinition.validate(fakePickup, ["screw1", "work", "clamp"]),
      "Blow mode rejects a fake pickup");
    final path:SceneBlowFeed = {
      id: "blow",
      receiver: "nose",
      socketConnector: "receipt",
      receiptSensor: "nose/present",
      inventory: ["screw1"],
      bufferCapacity: 2,
      trackDelay: 0.1,
      deliveryDelay: 0.4,
      deliveryTimeout: 3,
      airPulse: 0.2,
      airPressureBar: 4,
      tube: "tube",
      externalTubeLengthMm: 2500,
      minimumBendRadiusMm: 200,
      receivingAngularSpeed: 0.01,
      receivingFeedSpeed: 0.001
    };
    final flat:materia.assembly.AssemblyDefinition = {
      schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
      id: "blow-test",
      lengthUnit: "mm",
      definitions: [{
        id: "same",
        connectors: [{name: "receipt", frame: AssemblyFrames.identity()}]
      }],
      joints: [],
      occurrences: [for (id in [
        "screw1",
        "work",
        "clamp",
        "nose",
        "tube"
      ]) {
        id: id, definition: "same", initialPose: AssemblyFrames.identity()
      }],
      sensors: [{id: "nose/present", kind: "presence", occurrence: "nose", connector: "receipt", range: 10}]
    };
    final mission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(job))]}],
      extensions: [ScrewdrivingArtifact.missionExtension({blowFeeds: [path]})]
    };
    final scene:materia.project.SceneArtifact.SceneArtifactData = {
      metresPerUnit: 0.001,
      parts: [],
      assemblyDefinition: flat,
      missions: [mission]
    };
    SceneBlowFeeds.validate([path], mission, scene);
    check(true, "Named tube/receiver, actual sensor and owned inventory qualify");
    final source = @:privateAccess materia.project.SceneArtifact.encodeMission(mission);
    final decoded = @:privateAccess materia.project.SceneArtifact.decodeMission(source);
    final paths = ScrewdrivingArtifact.settings(decoded).blowFeeds;
    check(paths != null && paths.length == 1 && paths[0].inventory[0] == "screw1" && paths[0].airPulse == 0.2,
      "Mission wire retains inventory and air timing");
    final again = materia.process.screwdriving.SceneScrewInvocation
      .job(ScrewdrivingArtifact.invocation(decoded.steps[0]), decoded.steps);
    check(again != null && again.presenter == null && again.pickup == null,
      "Saved blow delivery never grows presenter fields");
    rejects(() -> SceneBlowFeeds.validate([], mission, scene), "Blow job cannot lose its delivery path");
    function invalid(bad:SceneBlowFeed):Void {
      rejects(() -> SceneBlowFeeds.validate([bad], mission, scene),
        "Invalid blow-feed commissioning or ownership rejected");
    }
    invalid(withFeed(path, null, "missing"));
    invalid(withFeed(path, "missing"));
    invalid(withFeed(path, null, null, null, 3));
    invalid(withFeed(path, null, null, null, null, 0));
    invalid(withFeed(path, null, null, null, null, null, 100));
    invalid(withFeed(path, null, null, ["screw1", "screw1"]));
    final envelope = std.json.Json.parse(std.wire.JsonWire.encode([path])).unwrap();
    final valueField = envelope.field("value");
    final entries = valueField?.asList();
    if (entries == null) throw "Blow feed wire envelope missing value";
    final fields = entries[0].asList();
    if (fields == null) throw "Blow feed wire envelope missing fields";
    var capacity:Null<Array<std.json.JsonValue>> = null;
    for (pair in fields) {
      final field = pair.asList();
      if (field == null) continue;
      final label = field[0].asText();
      if (label != null && label.contains(":bufferCapacity")) capacity = field;
    }
    if (capacity == null) throw "Blow feed lost capacity wire ID";
    capacity[1] = std.json.JsonValue.Text("2");
    rejects(() -> {
      SceneBlowFeeds.decode(envelope);
    }, "Wire capacity cannot be a numeric string");
    capacity[1] = std.json.JsonValue.Number(4294967298.0);
    rejects(() -> {
      SceneBlowFeeds.decode(envelope);
    }, "Wire capacity cannot wrap Int32");
    trace('Scene blow-feed wire tests passed ($checks checks)');
  }
}
