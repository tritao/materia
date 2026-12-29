import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.screwdriving.SceneScrewFeeder;
import materia.process.screwdriving.SceneScrewFeeder.SceneScrewFeeders;
import materia.process.screwdriving.SceneScrewInvocation.ScrewInvocation;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact.SceneArtifactMission;

/** Wire identity and numeric fields must survive the mission envelope without coercion. */
class SceneScrewFeederTests {
  static var checks = 0;
  static function check(on:Bool, message:String):Void {
    checks++;
    if (!on) throw message;
  }
  static function refuses(source:std.json.JsonValue):Void {
    var failure = false;
    try {
      SceneScrewFeeders.decode(source);
    } catch (_:Exception) failure = true;
    check(failure, "Feeder wire must reject an invalid integer");
  }
  public static function run():Void {
    checks = 0;
    final feeder:SceneScrewFeeder = {
      id: "bowl",
      presenter: "nest",
      presentSensor: "nest/present",
      inventory: ["a", "b"],
      deposit: AssemblyFrames.translation(0, 0, 0.03),
      bufferCapacity: 2,
      trackDelay: 0.1,
      deliveryDelay: 0.2,
      deliveryTimeout: 2
    };
    final mission:SceneArtifactMission = {
      steps: [],
      extensions: [ScrewdrivingArtifact.missionExtension({screwFeeders: [feeder]})]
    };
    final source = @:privateAccess materia.project.SceneArtifact.encodeMission(mission);
    final decoded = @:privateAccess materia.project.SceneArtifact.decodeMission(source);
    final paths = ScrewdrivingArtifact.settings(decoded).screwFeeders;
    check(paths != null && paths.length == 1 && paths[0].inventory.join(",") == "a,b",
      "Mission wire retains inventory identity/order");
    check(paths != null && paths[0].deposit.z == 0.03 && paths[0].bufferCapacity == 2,
      "Mission wire retains deposit units and buffering");
    final envelope = std.json.Json.parse(std.wire.JsonWire.encode([feeder])).unwrap();
    final valueField = envelope.field("value");
    final value = valueField?.asList();
    if (value == null) throw "Generated feeder schema missing value";
    final fields = value[0].asList();
    if (fields == null) throw "Generated feeder schema missing fields";
    var capacity:Null<Array<std.json.JsonValue>> = null;
    for (pair in fields) {
      final tuple = pair.asList();
      if (tuple == null) continue;
      final label = tuple[0].asText();
      if (label != null && label.contains(":bufferCapacity")) capacity = tuple;
    }
    if (capacity == null) throw "Generated feeder schema lost its capacity ID";
    capacity[1] = std.json.JsonValue.Text("2");
    refuses(envelope);
    capacity[1] = std.json.JsonValue.Number(4294967298.0);
    refuses(envelope);
    capacity[1] = std.json.JsonValue.Number(2.5);
    refuses(envelope);
    capacity[1] = std.json.JsonValue.Integer(std.Int64.ofInt(2));
    final largeFeeder:SceneScrewFeeder = {
      id: feeder.id,
      presenter: feeder.presenter,
      presentSensor: feeder.presentSensor,
      inventory: feeder.inventory,
      deposit: AssemblyFrame(4294967296.0, feeder.deposit.y, feeder.deposit.z, feeder.deposit.qx, feeder.deposit.qy,
        feeder.deposit.qz, feeder.deposit.qw),
      bufferCapacity: feeder.bufferCapacity,
      trackDelay: feeder.trackDelay,
      deliveryDelay: feeder.deliveryDelay,
      deliveryTimeout: feeder.deliveryTimeout
    };
    final large = SceneScrewFeeders.decode(std.json.Json
      .parse(materia.project.JsonWireNumbers.preserveNumbers(std.wire.JsonWire.encode([largeFeeder]))).unwrap());
    check(large[0].deposit.x == largeFeeder.deposit.x,
      "Feeder Float coordinates cannot wrap through Int32 parsing");
    final job = @:privateAccess SceneScrewTests.job();
    final feed:SceneScrewFeeder = {
      id: "bowl",
      presenter: "nest",
      presentSensor: "nest/present",
      inventory: ["screw1"],
      deposit: AssemblyFrames.translation(0, 0, 0.1),
      bufferCapacity: 2,
      trackDelay: 0.1,
      deliveryDelay: 0.2,
      deliveryTimeout: 2
    };
    final flat:materia.assembly.AssemblyDefinition = {
      schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
      id: "feeder-test",
      lengthUnit: "mm",
      definitions: [],
      joints: [],
      occurrences: [for (id in [
        "screw1",
        "work",
        "nest",
        "stock"
      ]) {
        id: id, definition: "same", initialPose: AssemblyFrames.identity()
      }],
      sensors: [{id: "nest/present", kind: "presence", occurrence: "nest", connector: "sense", range: 8}]
    };
    final feedMission:SceneArtifactMission = {
      steps: [{kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(job))]}],
      extensions: [ScrewdrivingArtifact.missionExtension({screwFeeders: [feed]})]
    };
    final scene:materia.project.SceneArtifact.SceneArtifactData = {
      metresPerUnit: 0.001,
      parts: [],
      assemblyDefinition: flat,
      missions: [feedMission]
    };
    SceneScrewFeeders.validate([feed], feedMission, scene);
    check(true, "Feeder packet resolves its named free supply and sensor");
    function withFeed(f:SceneScrewFeeder, ?presentSensor:String, ?inventory:Array<String>,
        ?deposit:AssemblyFrame, ?bufferCapacity:Int,
        ?deliveryTimeout:Float):SceneScrewFeeder return {
          id: f.id,
          presenter: f.presenter,
          presentSensor: presentSensor ?? f.presentSensor,
          inventory: inventory ?? f.inventory,
          deposit: deposit ?? f.deposit,
          bufferCapacity: bufferCapacity ?? f.bufferCapacity,
          trackDelay: f.trackDelay,
          deliveryDelay: f.deliveryDelay,
          deliveryTimeout: deliveryTimeout ?? f.deliveryTimeout
        };
    function invalid(bad:SceneScrewFeeder, ?badScene:materia.project.SceneArtifact.SceneArtifactData):Void {
      var failed = false;
      try SceneScrewFeeders.validate([bad], feedMission, badScene ?? scene) catch (_:Exception) failed = true;
      check(failed, "Invalid feeder ownership or commissioning must be rejected");
    }
    final baseDeposit = feed.deposit;
    invalid(withFeed(feed, null, null, AssemblyFrame(0.1, baseDeposit.y, baseDeposit.z, baseDeposit.qx,
      baseDeposit.qy, baseDeposit.qz, baseDeposit.qw)));
    invalid(withFeed(feed, null, null, null, 0));
    invalid(withFeed(feed, null, null, null, null, 0.1));
    invalid(withFeed(feed, null, null, AssemblyFrame(baseDeposit.x, baseDeposit.y, baseDeposit.z, baseDeposit.qx,
      baseDeposit.qy, baseDeposit.qz, 2)));
    invalid(withFeed(feed, "missing"));
    invalid(withFeed(feed, null, ["screw1", "screw1"]));
    invalid(withFeed(feed, null, ["work"]));
    final badFlat:materia.assembly.AssemblyDefinition = {
      schemaVersion: flat.schemaVersion,
      id: flat.id,
      lengthUnit: flat.lengthUnit,
      definitions: flat.definitions,
      joints: flat.joints,
      occurrences: [for (i in 0...flat.occurrences.length) i == 3 ? {
        id: flat.occurrences[i].id,
        definition: "wrong",
        initialPose: flat.occurrences[i].initialPose
      } : flat.occurrences[i]],
      sensors: flat.sensors
    };
    invalid(withFeed(feed, null, ["screw1", "stock"]), {
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: badFlat,
      missions: scene.missions
    });
    println('Scene screw feeder wire tests passed ($checks checks)');
  }
}
