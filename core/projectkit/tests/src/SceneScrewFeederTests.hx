import materia.project.SceneScrewInvocation.ScrewInvocation;
import materia.project.SceneScrewFeeder;
import materia.project.SceneScrewFeeder.SceneScrewFeeders;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.assembly.AssemblyFrames;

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
    var feeder:SceneScrewFeeder = {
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
    var mission:SceneArtifactMission = {steps: [], screwFeeders: [feeder]};
    var source = @:privateAccess materia.project.SceneArtifact.encodeMission(mission);
    var decoded = @:privateAccess materia.project.SceneArtifact.decodeMission(source);
    var paths = decoded.screwFeeders;
    check(paths != null && paths.length == 1 && paths[0].inventory.join(",") == "a,b",
      "Mission wire retains inventory identity/order");
    check(paths != null && paths[0].deposit.z == 0.03 && paths[0].bufferCapacity == 2,
      "Mission wire retains deposit units and buffering");
    var envelope = std.json.Json.parse(std.wire.JsonWire.encode([feeder])).unwrap();
    var valueField = envelope.field("value");
    var value = valueField == null ? null : valueField.asList();
    if (value == null) throw "Generated feeder schema missing value";
    var fields = value[0].asList();
    if (fields == null) throw "Generated feeder schema missing fields";
    var capacity:Null<Array<std.json.JsonValue>> = null;
    for (pair in fields) {
      var tuple = pair.asList();
      if (tuple == null) continue;
      var label = tuple[0].asText();
      if (label != null && label.indexOf(":bufferCapacity") >= 0) capacity = tuple;
    }
    if (capacity == null) throw "Generated feeder schema lost its capacity ID";
    capacity[1] = std.json.JsonValue.Text("2");
    refuses(envelope);
    capacity[1] = std.json.JsonValue.Number(4294967298.0);
    refuses(envelope);
    capacity[1] = std.json.JsonValue.Number(2.5);
    refuses(envelope);
    capacity[1] = std.json.JsonValue.Integer(std.Int64.ofInt(2));
    var largeFeeder:SceneScrewFeeder = {
      id: feeder.id,
      presenter: feeder.presenter,
      presentSensor: feeder.presentSensor,
      inventory: feeder.inventory,
      deposit: {
        x: 4294967296.0,
        y: feeder.deposit.y,
        z: feeder.deposit.z,
        qx: feeder.deposit.qx,
        qy: feeder.deposit.qy,
        qz: feeder.deposit.qz,
        qw: feeder.deposit.qw
      },
      bufferCapacity: feeder.bufferCapacity,
      trackDelay: feeder.trackDelay,
      deliveryDelay: feeder.deliveryDelay,
      deliveryTimeout: feeder.deliveryTimeout
    };
    var large = SceneScrewFeeders.decode(std.json.Json
      .parse(materia.project.SceneWireJson.preserveNumbers(std.wire.JsonWire.encode([largeFeeder]))).unwrap());
    check(large[0].deposit.x == largeFeeder.deposit.x,
      "Feeder Float coordinates cannot wrap through Int32 parsing");
    var job = @:privateAccess SceneScrewTests.job();
    var feed:SceneScrewFeeder = {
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
    var flat:materia.assembly.AssemblyDefinition = {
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
    var feedMission:SceneArtifactMission = {steps: [{kind: "screw", screw: Single(job)}], screwFeeders: [feed]};
    var scene:materia.project.SceneArtifact.SceneArtifactData = {
      metresPerUnit: 0.001,
      parts: [],
      assemblyDefinition: flat,
      missions: [feedMission]
    };
    SceneScrewFeeders.validate([feed], feedMission, scene);
    check(true, "Feeder packet resolves its named free supply and sensor");
    function withFeed(f:SceneScrewFeeder, ?presentSensor:String, ?inventory:Array<String>,
        ?deposit:materia.assembly.AssemblyRecord.AssemblyFrame, ?bufferCapacity:Int,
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
    var baseDeposit = feed.deposit;
    invalid(withFeed(feed, null, null, {
      x: 0.1,
      y: baseDeposit.y,
      z: baseDeposit.z,
      qx: baseDeposit.qx,
      qy: baseDeposit.qy,
      qz: baseDeposit.qz,
      qw: baseDeposit.qw
    }));
    invalid(withFeed(feed, null, null, null, 0));
    invalid(withFeed(feed, null, null, null, null, 0.1));
    invalid(withFeed(feed, null, null, {
      x: baseDeposit.x,
      y: baseDeposit.y,
      z: baseDeposit.z,
      qx: baseDeposit.qx,
      qy: baseDeposit.qy,
      qz: baseDeposit.qz,
      qw: 2
    }));
    invalid(withFeed(feed, "missing"));
    invalid(withFeed(feed, null, ["screw1", "screw1"]));
    invalid(withFeed(feed, null, ["work"]));
    var badFlat:materia.assembly.AssemblyDefinition = {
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
