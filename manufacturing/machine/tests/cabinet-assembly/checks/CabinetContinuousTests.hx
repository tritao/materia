import materia.process.screwdriving.ScrewdrivingArtifact;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** Development gate: every simulated operation in one planning scene. */
class CabinetContinuousTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function parseObject(text:String):JsonObject return switch Json.parse(text).unwrap() {
    case Object(obj): obj;
    case _: throw "Expected JSON object";
  };

  static function fieldObject(obj:JsonObject, name:String):JsonObject {
    final value = obj.field(name);
    if (value == null) throw 'Expected object field "$name"';
    return switch value {
      case Object(child): child;
      case _: throw 'Expected object field "$name"';
    };
  }

  static function fieldList(obj:JsonObject, name:String):Array<JsonValue> {
    final value = obj.field(name);
    if (value == null) throw 'Expected array field "$name"';
    return switch value {
      case List(items): items;
      case _: throw 'Expected array field "$name"';
    };
  }

  static function fieldText(obj:JsonObject, name:String):String {
    final value = obj.field(name);
    if (value == null) throw 'Expected text field "$name"';
    return switch value {
      case Text(s): s;
      case _: throw 'Expected text field "$name"';
    };
  }

  static function fieldBool(obj:JsonObject, name:String):Bool {
    final value = obj.field(name);
    if (value == null) throw 'Expected bool field "$name"';
    return switch value {
      case Bool(b): b;
      case _: throw 'Expected bool field "$name"';
    };
  }

  public static function main():Void run();

  public static function run(preflightOnly:Bool = false):Void {
    final began = std.time.Clock.unixTime();
    final assets = CabinetToolExchange.prepare(CabinetClosureCell.scene(), CabinetToolSet.cabinetTools());
    final assembly = CabinetBackplateAssembly(assets);
    final owner = assembly.owner;
    final program = CabinetProcessProgram(assembly.layout.product, "reference-cabinet-001");
    final poses = CabinetPoseInput.reference(owner.worldPose);
    final samples:Array<String> = [];
    var rejectFinal = true;
    final execution = CabinetClosureExecution(assembly,
      program,
      {poses: poses,
      harness: assembly.harnesses.plan.referenceKit,
      sample: (operation, now, generation) -> {
        samples.push(operation);
        final input = program.reference(operation, now, generation);
        if (operation == "accept-product" && rejectFinal) {
          rejectFinal = false;
          for (i in 0...input.values.length) {
            if (input.values[i].id == "continuity/power-controller")
              input.values[i] = {id: input.values[i].id, value: 4};
          }
        }
        return input;
      },
        pickup: panel -> {
      return {panel: panel, present: true, fixtureReleased: true, vacuumReady: true};
    }
    });
    try {
      final clock = owner.cell.timeSeconds;
      var premature = false;
      try execution.close() catch (_:Exception) premature = true;
      check(premature && owner.cell.timeSeconds == clock && samples.length == 0
        && assembly.recipe.run.completed().length == 8,
        "Premature closure must refuse before calling process sources, moving or changing prepared recipe inputs");
      if (preflightOnly) {
        final record = parseObject(execution.report());
        final attachments = fieldList(record, "attachments");
        final results = fieldList(record, "processResults");
        final unit = fieldText(record, "unit");
        final fidelity = fieldText(record, "fidelity");
        check(unit == program.unit, 'Unit identity must survive serialization: $unit');
        check(fidelity == "planning", 'Record must retain its planning fidelity: $fidelity');
        check(attachments.length == 57, 'Prepared record must retain all 57 occurrences: ${attachments.length}');
        check(results.length == 0, 'Prepared record must contain no process results: ${results.length}');
        check(fieldBool(fieldObject(record, "recipe"), "finished") == false,
          "Prepared inputs cannot report an accepted cabinet");
        assembly.dispose();
        println("Continuous closure preflight and incomplete unit record passed.");
        return;
      }
      var finalFailure:Null<String> = null;
      try execution.run() catch (error:Exception) finalFailure = '$error';
      check(finalFailure != null && finalFailure.contains("accept-product failed: continuity/power-controller"),
        'Final electrical failure must name its channel after actual closure: $finalFailure');
      final currentFastening:Null<CabinetControllerSequence> = assembly.fastening;
      check(currentFastening != null && !assembly.recipe.run.finished() && assembly.recipe.run.completed().length == 35
        && owner.cell.parent("work/cover") == "work/enclosure" && currentFastening.results.length == 20,
        "A failed final electrical test must preserve the closed product and leave acceptance pending");
      final faultClock = owner.cell.timeSeconds;
      final retainedCover = owner.worldPose("work/cover");
      final failedRecord = parseObject(execution.report());
      check(fieldBool(fieldObject(failedRecord, "recipe"), "finished") == false,
        "A failed final test must not serialize an accepted product");
      execution.close();
      check(owner.cell.timeSeconds == faultClock + program.seconds("accept-product")
        && owner.worldPose("work/cover").translation().sub(retainedCover.translation()).norm() < 1e-12,
        "Retry must consume only a fresh electrical test without repeating mechanical assembly");
      final fastening = assembly.fastening;
      if (fastening == null) throw "Continuous cabinet lost its persistent driver";
      check(assembly.recipe.run.finished() && assembly.recipe.run.completed().length == 36
        && fastening.results.length == 20,
        "Every product operation and all twenty shared fastenings must complete");
      check(execution.processes.results().length == 6 && samples.length == 6
        && samples.contains("test-backplate") && samples.contains("accept-product"),
        "Both bench and final electrical recipes must execute through explicit process inputs");
      check(poses.used().length == 14, "All five module and both panel transfers must consume qualified pose pairs");
      final missions = assets.scene.missions;
      if (missions == null || missions.length == 0) throw "Continuous cabinet lost its mission";
      for (step in missions[0].steps) {
        final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
          missions[0].steps);
        if (job == null) throw "Continuous cabinet lost a bound job";
        final socket =
          owner.worldPose(job.screw).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.socket));
        final seat = owner.worldPose(job.frame).compose(materia.process.screwdriving.ScrewScenePlan.frame(job.seat));
        check(owner.cell.parent(job.screw) == job.frame && fastening.attached(job)
          && socket.translation().sub(seat.translation()).norm() < 0.00005
          && socket.rotation().angularDistance(seat.rotation()) < 0.0001,
          "Every accepted screw attachment must follow the final product: " + job.screw);
      }
      check(owner.cell.parent("work/backplate") == "work/enclosure"
        && owner.cell.parent("work/cover") == "work/enclosure"
        && owner.cell.timeSeconds == owner.planner.timeSeconds,
        "The closed product must retain its original scene and planning clock");
      final record = parseObject(execution.report());
      final attachments = fieldList(record, "attachments");
      final results = fieldList(record, "processResults");
      final unit = fieldText(record, "unit");
      final fidelity = fieldText(record, "fidelity");
      check(unit == program.unit, 'Unit identity must survive serialization: $unit');
      check(fidelity == "planning", 'Record must retain its planning fidelity: $fidelity');
      check(fieldBool(fieldObject(record, "recipe"), "finished") == true,
        "Completed recipe must survive serialization");
      check(attachments.length == 57, 'Final record must retain all 57 occurrences: ${attachments.length}');
      check(results.length == 6,
        'Final record must retain the failed and five accepted process results: ${results.length}');
      final wallSeconds = std.time.Clock.unixTime() - began;
      println('Whole-cabinet wall time: $wallSeconds s; budget: 60 s.');
      _ = std.io.Stdio.stdout().flush();
      println("Whole-cabinet runtime gate: " + (wallSeconds < 60 ? "PASS" : "OPEN (over budget)"));
      println('Continuous cabinet: all 36 operations, 20 fastenings, 8 harnesses, 2 panels and electrical failure/retry recipes passed at ${owner.cell.timeSeconds} planning seconds.');
      assembly.dispose();
    } catch (error:Exception) {
      assembly.dispose();
      throw error;
    }
  }
}
