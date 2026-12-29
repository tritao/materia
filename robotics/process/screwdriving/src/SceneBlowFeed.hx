package materia.process.screwdriving;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.SceneScrewInvocation;
import materia.project.JsonText;
import materia.project.JsonWireNumbers;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactMission;
import std.json.Json;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** One commissioned tube/receiver path; seconds, bar and millimetres are explicit. */
@:wire typedef SceneBlowFeed = {
  @:id(1) var id:String;
  @:id(2) var receiver:String;
  @:id(3) var socketConnector:String;
  @:id(4) var receiptSensor:String;
  @:id(5) var inventory:Array<String>;
  @:id(6) var bufferCapacity:Int;
  @:id(7) var trackDelay:Float;
  @:id(8) var deliveryDelay:Float;
  @:id(9) var deliveryTimeout:Float;
  @:id(10) var airPulse:Float;
  @:id(11) var airPressureBar:Float;
  @:id(12) var tube:String;
  @:id(13) var externalTubeLengthMm:Float;
  @:id(14) var minimumBendRadiusMm:Float;
  @:id(15) var receivingAngularSpeed:Float;
  @:id(16) var receivingFeedSpeed:Float;
}
class SceneBlowFeeds {
  public static function decode(value:JsonValue):Array<SceneBlowFeed> {
    final source = JsonWireNumbers.preserveNumbers(Json.print(value));
    final result:Array<SceneBlowFeed> = switch JsonWire.decode<Array<SceneBlowFeed>>(source) {
      case Ok(decoded): decoded;
      case Err(error): throw WireFailure(error);
    };
    final inputField = JsonText.parse(source, "blow feeds").field("value");
    final outputField = JsonText.parse(JsonWire.encode(result), "encoded blow feeds").field("value");
    final inputs = inputField?.asList();
    final outputs = outputField?.asList();
    if (inputs == null || outputs == null) throw "Blow feed wire envelope missing value list";
    for (i in 0...result.length) JsonWireNumbers.integerFields(inputs[i], outputs[i], ["bufferCapacity"]);
    return result;
  }
  public static function validate(paths:Null<Array<SceneBlowFeed>>,
      mission:SceneArtifactMission, scene:SceneArtifactData):Void {
    if (mission == null) return;
    final jobs = [for (step in mission.steps) if (step.kind == "screw")
      SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step), mission.steps)];
    final ids:Map<String, Bool> = [];
    final bodies:Map<String, Bool> = [];
    final receivers:Map<String, Bool> = [];
    final feeders = ScrewdrivingArtifact.settings(mission).screwFeeders;
    if (feeders != null) {
      for (feeder in feeders) {
        for (id in feeder.inventory) {
          bodies.set(id,
            true);
        }
      }
    }
    if (paths != null) {
      if (scene.assemblyDefinition == null
        || paths.length == 0 || paths.length > 32) {
        throw "Blow feed needs bounded paths and actual assembly data";
      }
      final flat = AssemblyDefinitionFlattener.flattenView(scene.assemblyDefinition);
      for (path in paths) {
        if (path == null || path.id == null || path.id == "" || ids.exists(path.id)
          || receivers.exists(path.receiver)) {
          throw "Blow-feed paths need distinct identities and receivers";
        }
        ids.set(path.id, true);
        receivers.set(path.receiver, true);
        for (member in [path.receiver, path.tube]) {
          if ([for (item in flat.occurrences) if (item.id
            == member) item].length != 1) {
            throw 'Blow-feed "${path.id}" lost its CAD occurrence "$member"';
          }
        }
        final receiver = [for (item in flat.occurrences) if (item.id == path.receiver) item][0];
        final component = [for (item in flat.definitions) if (item.id == receiver.definition) item][0];
        if ([for (connector in component.connectors) if (connector.name == path.socketConnector) connector].length
          != 1) {
          throw 'Blow-feed "${path.id}" lost its named receiving socket';
        }
        if (flat.sensors == null || [for (sensor in flat.sensors) if (sensor.id == path.receiptSensor
          && sensor.kind == "presence" && sensor.occurrence
          == path.receiver) sensor].length != 1) {
          throw 'Blow-feed "${path.id}" needs actual receiving presence';
        }
        if (path.inventory == null || path.inventory.length == 0 || path.inventory.length > 256 || path.bufferCapacity
          < 1 || path.bufferCapacity > 256) {
          throw "Blow feed needs bounded identified inventory and buffering";
        }
        for (value in [
          path.trackDelay,
          path.deliveryDelay,
          path.deliveryTimeout,
          path.airPulse,
          path.airPressureBar,
          path.externalTubeLengthMm,
          path.minimumBendRadiusMm,
          path.receivingAngularSpeed,
          path.receivingFeedSpeed
        ]) {
          if (!Math.isFinite(value)
            || value <= 0) {
            throw "Blow-feed commissioned timing, air and routing inputs must be positive and finite";
          }
        }
        if (path.deliveryTimeout <= path.deliveryDelay
          || path.deliveryTimeout <= path.airPulse || path.externalTubeLengthMm <= 2 * Math.PI
          * path.minimumBendRadiusMm) {
          throw "Blow-feed receipt timeout or reserved tube bend/slack is inconsistent";
        }
        final actual:Array<SceneScrew> = [];
        for (job in jobs) {
          if (job != null) {
            switch job.delivery {
              case BlowFeed(id):
                if (id == path.id) actual.push(job);
              case Presented:
                {}
            }
          }
        }
        if (actual.length == 0) throw 'Blow-feed "${path.id}" supplies no named fastening';
        final expected = [for (item in flat.occurrences) if (item.id == actual[0].screw) item.definition];
        if (expected.length != 1) throw "Blow feed lost its commissioned screw recipe";
        for (job in actual) {
          if (!path.inventory.contains(job.screw)) throw 'Blow-feed "${path.id}" does not own "${job.screw}"';
        }
        for (body in path.inventory) {
          final found = [for (item in flat.occurrences) if (item.id == body) item];
          if (bodies.exists(body) || found.length != 1 || found[0].definition != expected[0]
            || [for (joint in flat.joints) if (joint.parent == body || joint.child == body) joint].length
            != 0) {
            throw 'Blow-feed "${path.id}" supply "$body" must be a distinct free instance of the actual commissioned screw';
          }
          bodies.set(body, true);
        }
      }
    }
    for (job in jobs) {
      if (job != null) {
        switch job.delivery {
          case BlowFeed(id):
            if (!ids.exists(id)) throw 'Fastening "${job.fastening}" lost blow-feed path "$id"';
          case Presented:
            {}
        }
      }
    }
  }
}
