package materia.machine.process.assembly;

import materia.machine.process.assembly.PlanningFasteningEvidence.PlanningFasteningPolicy;
import materia.machine.process.assembly.PlanningFasteningEvidence.PlanningFasteningReceipt;
import materia.process.screwdriving.ScrewStartBinding;
import materia.process.screwdriving.ScrewStartBinding.ScrewStartObservation;
import materia.project.CanonicalJson;
import materia.robot.manipulation.FasteningEvidence;
import materia.robot.manipulation.FasteningEvidence.FasteningAcquisition;
import materia.robot.manipulation.FasteningEvidence.FasteningTorqueSource;
import materia.robot.manipulation.FasteningPolicy;
import materia.robot.manipulation.FasteningPolicy.FasteningConfig;
import materia.robot.manipulation.FasteningRetentionEvidence;
import materia.robot.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Installed connections require tool withdrawal; isolated drive-stop references
 * must declare their narrower scope explicitly.
 */
enum abstract AssemblyFasteningScope(String) from String to String {
  var Installed = "installed";
  var DriveStop = "drive-stop";
}

typedef AssemblyRetentionPolicy = {
  var toolId:String;
  var minimumClearanceM:Float;
}

typedef AssemblyCheck = {
  var id:String;
  var kind:String;
  var subject:String;
  @:optional var positionToleranceMm:Float;
  @:optional var angleToleranceRad:Float;
  /** Unset while supplier/joint acceptance criteria are unknown. Planning remains possible. */
  @:optional var fasteningPolicy:FasteningConfig;
  @:optional var fasteningTorqueSource:FasteningTorqueSource;
  @:optional var fasteningScope:AssemblyFasteningScope;
  @:optional var fasteningRetention:AssemblyRetentionPolicy;
  /** When set, require measured start geometry within this qualified lead-in. */
  @:optional var fasteningLeadInM:Float;
  /** Explicit planning/controller acceptance; it cannot qualify physical retention. */
  @:optional var planningFastening:PlanningFasteningPolicy;
}

typedef AssemblyOperation = {
  var id:String;
  var label:String;
  var skill:String;
  var executor:String;
  var requires:Array<String>;
  var parts:Array<String>;
  var tools:Array<String>;
  var checks:Array<AssemblyCheck>;
  var recovery:String;
  @:optional var pick:{part:String, connector:String};
  @:optional var place:{part:String, connector:String};
  @:optional var approachMm:Float;
}

typedef AssemblyRecipeData = {
  var version:Int;
  var product:String;
  var lengthUnit:String;
  var parts:Array<String>;
  var tools:Array<String>;
  var connections:Array<String>;
  var operations:Array<AssemblyOperation>;
}

typedef AssemblyEvidence = {
  var checkId:String;
  var passed:Bool;
  @:optional var positionErrorMm:Float;
  @:optional var angleErrorRad:Float;
  @:optional var fasteningAcquisitions:Array<FasteningAcquisition>;
  @:optional var fasteningRetentionAcquisitions:Array<FasteningRetentionAcquisition>;
  @:optional var fasteningStart:ScrewStartObservation;
  @:optional var planningFastening:PlanningFasteningReceipt;
}

/** Product operation graph. Evidence is an external observation, never inferred from a move. */
class AssemblyRecipe {
  public static inline final VERSION:Int = 4;

  public function new(public final data:AssemblyRecipeData) {
    validate();
  }

  public function encode():String return CanonicalJson.write(data);

  public static function decode(text:String):AssemblyRecipe {
    final parsed = switch Json.parse(text) {
      case Ok(value): value;
      case Err(error): throw 'Invalid assembly recipe JSON: $error';
    };
    final root = requireObject(parsed, "recipe");
    final version = number(root, "version");
    if (version == null || version != VERSION) throw "Unsupported assembly recipe version";
    return AssemblyRecipe({version: VERSION,
      product: string(root, "product"),
      lengthUnit: string(root, "lengthUnit"),
      parts: strings(root, "parts"),
      tools: strings(root, "tools"),
      connections: strings(root, "connections"),
      operations: [for (item in array(root, "operations")) {
        final op = requireObject(item, "operation");
        {id: string(op, "id"),
          label: string(op, "label"),
          skill: string(op, "skill"),
          executor: string(op, "executor"),
          requires: strings(op, "requires"),
          parts: strings(op, "parts"),
          tools: strings(op, "tools"),
          recovery: string(op, "recovery"),
          pick: frame(op, "pick"),
          place: frame(op, "place"),
          approachMm: number(op, "approachMm"),
          checks: [for (checkItem in array(op, "checks")) {
            final check = requireObject(checkItem, "check");
            {
              id: string(check, "id"),
              kind: string(check, "kind"),
              subject: string(check, "subject"),
              positionToleranceMm: number(check, "positionToleranceMm"),
              angleToleranceRad: number(check, "angleToleranceRad"),
              fasteningPolicy: fasteningPolicy(check),
              fasteningTorqueSource: torqueSource(check),
              fasteningScope: fasteningScope(check),
              fasteningRetention: retentionPolicy(check),
              fasteningLeadInM: number(check, "fasteningLeadInM"),
              planningFastening: planningPolicy(check)
            };
          }]};
      }]});
  }

  static function requireObject(value:JsonValue, label:String):JsonObject return switch value {
    case Object(object): object;
    case _: throw 'Recipe field "$label" needs an object';
  };

  static function optionalObject(object:JsonObject, field:String):Null<JsonObject> {
    final value = object.field(field);
    if (value == null) return null;
    return switch value {
      case Null: null;
      case Object(child): child;
      case _: throw 'Recipe field "$field" needs an object';
    };
  }

  static function planningPolicy(check:JsonObject):Null<PlanningFasteningPolicy> {
    final p = optionalObject(check, "planningFastening");
    if (p == null) return null;
    final program = optionalObject(p, "program");
    if (program == null) throw "Planning fastening needs its program";
    final sourceVal = program.field("targetTorqueSource");
    var source:Null<String> = null;
    if (sourceVal != null) {
      switch sourceVal {
        case Null: source = null;
        case Text(s): source = s;
        case _: throw "Planning torque reference needs a string";
      }
    }
    return {
      fastening: string(p, "fastening"),
      member: string(p, "member"),
      maximumSeconds: requiredNumber(p, "maximumSeconds"),
      program: {
        targetTorqueSource: source,
        runDownSpeed: requiredNumber(program, "runDownSpeed"),
        finalSpeed: requiredNumber(program, "finalSpeed"),
        targetTorque: requiredNumber(program, "targetTorque"),
        minimumAngle: requiredNumber(program, "minimumAngle"),
        maximumAngle: requiredNumber(program, "maximumAngle"),
        runDownTorqueLimit: requiredNumber(program, "runDownTorqueLimit"),
        finalTorqueLimit: requiredNumber(program, "finalTorqueLimit"),
        maximumRunDownAngle: requiredNumber(program, "maximumRunDownAngle"),
        minimumStroke: requiredNumber(program, "minimumStroke"),
        maximumStroke: requiredNumber(program, "maximumStroke")
      }
    };
  }

  static function fasteningScope(check:JsonObject):Null<AssemblyFasteningScope> {
    final scope = check.field("fasteningScope");
    if (scope == null) return null;
    return switch scope {
      case Null: null;
      case Text(s): s;
      case _: throw "Fastening scope needs a string";
    };
  }

  static function retentionPolicy(check:JsonObject):Null<AssemblyRetentionPolicy> {
    final policy = optionalObject(check, "fasteningRetention");
    return policy == null ? null : {
      toolId: string(policy, "toolId"),
      minimumClearanceM: requiredNumber(policy, "minimumClearanceM")
    };
  }

  static function torqueSource(check:JsonObject):Null<FasteningTorqueSource> {
    final source = check.field("fasteningTorqueSource");
    if (source == null) return null;
    return switch source {
      case Null: null;
      case Text(s): FasteningEvidence.parseTorqueSource(s);
      case _: throw "Fastening torque source needs a string";
    };
  }

  static function fasteningPolicy(check:JsonObject):Null<FasteningConfig> {
    final p = optionalObject(check, "fasteningPolicy");
    if (p == null) return null;
    return {
      pitchM: requiredNumber(p, "pitchM"),
      advanceM: requiredNumber(p, "advanceM"),
      depthToleranceM: requiredNumber(p, "depthToleranceM"),
      leadToleranceM: requiredNumber(p, "leadToleranceM"),
      driveSpeedRadps: requiredNumber(p, "driveSpeedRadps"),
      targetTorqueNm: requiredNumber(p, "targetTorqueNm"),
      torqueToleranceNm: requiredNumber(p, "torqueToleranceNm"),
      maximumTorqueNm: requiredNumber(p, "maximumTorqueNm"),
      maximumRundownTorqueNm: requiredNumber(p, "maximumRundownTorqueNm"),
      minimumClampN: requiredNumber(p, "minimumClampN"),
      maximumClampN: requiredNumber(p, "maximumClampN"),
      stableSeconds: requiredNumber(p, "stableSeconds"),
      timeoutSeconds: requiredNumber(p, "timeoutSeconds"),
      maximumSampleAgeSeconds: requiredNumber(p, "maximumSampleAgeSeconds"),
      restAngularSpeedRadps: requiredNumber(p, "restAngularSpeedRadps"),
      restAxialSpeedMps: requiredNumber(p, "restAxialSpeedMps"),
      reverseToleranceRad: requiredNumber(p, "reverseToleranceRad")
    };
  }

  static function requiredNumber(object:JsonObject, field:String):Float {
    final value = number(object, field);
    if (value == null) throw 'Missing fastening policy field "$field"';
    return value;
  }

  static function string(object:JsonObject, field:String):String {
    final value = object.field(field);
    if (value == null) throw 'Recipe field "$field" needs a string';
    return switch value {
      case Text(s): s;
      case _: throw 'Recipe field "$field" needs a string';
    };
  }

  static function array(object:JsonObject, field:String):Array<JsonValue> {
    final value = object.field(field);
    if (value == null) throw 'Recipe field "$field" needs an array';
    return switch value {
      case List(items): items;
      case _: throw 'Recipe field "$field" needs an array';
    };
  }

  static function strings(object:JsonObject, field:String):Array<String> {
    final result:Array<String> = [];
    for (item in array(object, field)) {
      switch item {
        case Text(s): result.push(s);
        case _: throw 'Recipe field "$field" needs strings';
      }
    }
    return result;
  }

  static function number(object:JsonObject, field:String):Null<Float> {
    final value = object.field(field);
    if (value == null) return null;
    return switch value {
      case Null: null;
      case Number(n): n;
      case Integer(i): i.toFloat();
      case _: throw 'Recipe field "$field" needs a number';
    };
  }

  static function frame(object:JsonObject, field:String):Null<{part:String, connector:String}> {
    final value = optionalObject(object, field);
    return value == null ? null : {part: string(value, "part"), connector: string(value, "connector")};
  }

  public function operation(id:String):AssemblyOperation {
    for (op in data.operations) {
      if (op.id == id) return op;
    }
    throw 'Unknown assembly operation "$id"';
  }

  /** Live collection and persisted replay bind the same nominal policy. */
  public static function boundFasteningPolicy(check:AssemblyCheck,
      start:Null<ScrewStartObservation>,
      first:Null<FasteningAcquisition>):FasteningPolicy {
    if (check.kind != "fastener" || check.fasteningPolicy == null)
      throw "Fastening needs authored joint acceptance limits";
    final nominal = FasteningPolicy(check.fasteningPolicy);
    final lead = check.fasteningLeadInM;
    if (lead == null) {
      if (start != null) throw "Measured fastening start needs a recipe-qualified lead-in";
      return nominal;
    }
    if (start == null || first == null)
      throw "Physical start binding needs its nominal policy, qualified lead-in and first acquisition";
    return ScrewStartBinding.policy(nominal, lead, start, first);
  }

  public function ordered():Array<AssemblyOperation> {
    final result:Array<AssemblyOperation> = [];
    final done = Map<String, Bool>();
    while (result.length < data.operations.length) {
      var progress = false;
      for (op in data.operations) {
        if (!done.exists(op.id)) {
          var ready = true;
          for (id in op.requires) {
            if (!done.exists(id)) ready = false;
          }
          if (ready) {
            result.push(op);
            done.set(op.id, true);
            progress = true;
          }
        }
      }
      if (!progress) throw "Assembly recipe contains a dependency cycle";
    }
    return result;
  }

  public function validate():Void {
    if (data == null || data.version != VERSION || data.lengthUnit != "mm" || data.product == null
      || data.product == "") {
      throw "Assembly recipe needs version 4, a product and millimetre units";
    }
    unique(data.parts, "part");
    unique(data.tools, "tool");
    unique(data.connections, "connection");
    if (data.operations == null || data.operations.length == 0) throw "Assembly recipe needs operations";
    unique([for (op in data.operations) op.id], "operation");
    final ids = [for (op in data.operations) op.id];
    for (op in data.operations) {
      if (op.label == null || op.label == "" || op.skill == null || op.skill == ""
        || op.recovery == null || op.recovery == ""
        || (switch op.executor {
          case "robot" | "operator" | "test-station": false;
          default: true;
        })) {
        throw 'Operation "${op.id}" needs a label, skill, executor and recovery';
      }
      unique(op.requires, "prerequisite");
      unique(op.parts, "operation part");
      unique(op.tools, "operation tool");
      for (id in op.requires) {
        if (id == op.id || !ids.contains(id))
          throw 'Invalid prerequisite "$id" in ${op.id}';
      }
      for (id in op.parts) {
        if (!data.parts.contains(id)) throw 'Unknown part "$id" in ${op.id}';
      }
      for (id in op.tools) {
        if (!data.tools.contains(id)) throw 'Unknown tool "$id" in ${op.id}';
      }
      if (op.skill == "pick-align-place" && (op.pick == null || op.place == null || !positive(op.approachMm)))
        throw 'Placement "${op.id}" needs pick/place frames and an approach distance';
      for (frame in [op.pick, op.place]) {
        if (frame != null && (!data.parts.contains(frame.part)
          || frame.connector == null || frame.connector == "")) {
          throw 'Invalid frame in ${op.id}';
        }
      }
      if (op.checks == null || op.checks.length == 0) throw 'Operation "${op.id}" needs acceptance checks';
      unique([for (check in op.checks) check.id], "check");
      for (check in op.checks) {
        if ((switch check.kind {
          case "pose" | "fastener" | "connection" | "inspection": false;
          default: true;
        })) {
          throw 'Unknown check kind "${check.kind}"';
        }
        if (check.subject == null
          || !(check.kind == "connection" ? data.connections : data.parts).contains(check.subject)) {
          throw 'Unknown check subject "${check.subject}"';
        }
        if (check.kind == "pose" && (!positive(check.positionToleranceMm) || !positive(check.angleToleranceRad)))
          throw 'Pose check "${check.id}" needs finite positive tolerances';
        if (check.kind == "fastener" && !op.parts.contains(check.subject))
          throw 'Fastener "${check.subject}" is missing from operation parts';
        if (check.kind == "fastener") {
          if (check.fasteningScope != AssemblyFasteningScope.Installed
            && check.fasteningScope != AssemblyFasteningScope.DriveStop) {
            throw "Fastener checks need an explicit installed or drive-stop scope";
          }
        } else if (check.fasteningScope != null || check.fasteningRetention != null)
          throw "Fastening scope and withdrawal policy belong to a fastener check";
        final planning = check.planningFastening;
        if (planning != null) {
          if (check.kind != "fastener" || !data.parts.contains(planning.member)
            || planning.member == check.subject) {
            throw "Planning fastening needs a fastener check and named recipe member";
          }
          PlanningFasteningEvidence.validatePolicy(planning);
        }
        final retention = check.fasteningRetention;
        if (retention != null && (check.fasteningScope != AssemblyFasteningScope.Installed
          || retention.toolId == null || retention.toolId.trim() == "" || retention.toolId == "unspecified"
          || !positive(retention.minimumClearanceM))) {
          throw "Installed fastening withdrawal needs an identified tool and positive measured clearance";
        }
        final fp = check.fasteningPolicy;
        final ts = check.fasteningTorqueSource;
        if (fp != null || ts != null) {
          if (check.kind != "fastener" || fp == null || ts == null)
            throw "Fastening qualification needs a policy and explicit torque source on a fastener check";
          FasteningEvidence.parseTorqueSource(ts);
          FasteningPolicy(fp);
        }
        if (check.fasteningLeadInM != null && (check.kind != "fastener" || !positive(check.fasteningLeadInM)
          || check.fasteningPolicy == null || check.fasteningTorqueSource == null)) {
          throw "Measured fastening start needs a qualified positive lead-in and joint policy";
        }
      }
    }
    ordered();
  }

  static function positive(value:Null<Float>):Bool return value != null && Math.isFinite(value) && value > 0;

  static function unique(values:Array<String>, kind:String):Void {
    if (values == null) throw 'Missing $kind list';
    final seen = Map<String, Bool>();
    for (value in values) {
      if (value == null || value == "" || seen.exists(value)) throw 'Invalid or duplicate $kind "$value"';
      seen.set(value, true);
    }
  }
}

/** One execution has one evidence domain; a walkthrough can never become a physical completion. */
class AssemblyRun {
  public static inline final REPORT_VERSION:Int = 6;
  /** A detached view; editing it cannot change this execution's acceptance rules. */
  public var recipe:AssemblyRecipe {
    get return AssemblyRecipe.decode(boundRecipe.encode());
  }
  final boundRecipe:AssemblyRecipe;
  public final recipeSha256:String;
  /** Rework invalidates in-flight captures as well as recorded completions. */
  public private(set) var generation:Int = 0;
  final records:Map<String, Array<AssemblyEvidence>> = [];

  public function new(recipe:AssemblyRecipe, public final mode:String) {
    if ((switch mode {
      case "walkthrough" | "planning" | "simulation" | "physical": false;
      default: true;
    })) {
      throw 'Unknown assembly run mode "$mode"';
    }
    if (recipe == null) throw "Assembly run needs a validated recipe";
    // Decode validates the entire graph and detaches all nested collections.
    // Subsequent authoring edits belong to a new execution, never this one.
    boundRecipe = AssemblyRecipe.decode(recipe.encode());
    recipeSha256 = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(boundRecipe.encode())).toHex();
  }

  public function ready():Array<AssemblyOperation> return [for (op in recipe.data.operations)
    if (!records.exists(op.id) && prerequisitesMet(op)) op];

  function prerequisitesMet(op:AssemblyOperation):Bool {
    for (id in op.requires) {
      if (!records.exists(id)) return false;
    }
    return true;
  }

  /** Validate the whole result before recording anything; failed checks leave the operation pending. */
  public function complete(id:String, source:String, evidence:Array<AssemblyEvidence>):Void {
    final op = boundRecipe.operation(id);
    if (source != mode) throw "Evidence domain does not match this assembly run";
    if (records.exists(id)) throw 'Operation "$id" is already complete';
    if (!prerequisitesMet(op)) throw 'Prerequisites for "$id" are incomplete';
    if (evidence == null || evidence.length != op.checks.length) throw 'Incomplete evidence for "$id"';
    final seen = Map<String, Bool>();
    for (record in evidence) {
      if (record == null || record.checkId == null || seen.exists(record.checkId) || record.passed != true)
        throw 'Failed or duplicate evidence for "$id"';
      seen.set(record.checkId, true);
      final checks = [for (check in op.checks) if (check.id == record.checkId) check];
      if (checks.length != 1) throw 'Unknown check "${record.checkId}"';
      final check = checks[0];
      if (record.planningFastening != null && (mode != "planning" || check.kind != "fastener"))
        throw "Planning process receipts belong only to planning fastener checks";
      if (mode == "planning" && (record.fasteningStart != null || record.fasteningAcquisitions != null
        || record.fasteningRetentionAcquisitions != null)) {
        throw "Planning process receipts cannot stand in for acquired qualification traces";
      }
      if (record.fasteningStart != null && (check.kind != "fastener" || mode == "walkthrough"))
        throw "Measured fastening start belongs to an acquired fastener check";
      if (check.kind == "pose" && (!within(record.positionErrorMm, check.positionToleranceMm)
        || !within(record.angleErrorRad, check.angleToleranceRad))) {
        throw 'Pose acceptance failed for "$id"';
      }
      if (record.fasteningRetentionAcquisitions != null
        && (check.kind != "fastener" || check.fasteningScope != AssemblyFasteningScope.Installed)) {
        throw "Withdrawal evidence belongs to an installed-fastener check";
      }
      if (check.kind == "fastener" && mode == "planning") {
        final planning = check.planningFastening;
        if (planning == null) throw 'Fastener "${check.subject}" needs an authored planning process policy';
        PlanningFasteningEvidence.validate(check.subject, planning, record.planningFastening, generation);
      } else if (check.kind == "fastener" && mode != "walkthrough") {
        if (check.fasteningPolicy == null) throw 'Fastener "${check.subject}" needs authored joint acceptance limits';
        final torqueSource = check.fasteningTorqueSource;
        if (torqueSource == null) throw 'Fastener "${check.subject}" needs qualified torque provenance';
        final acquisitions = record.fasteningAcquisitions;
        final policy = AssemblyRecipe.boundFasteningPolicy(check,
          record.fasteningStart,
          acquisitions == null || acquisitions.length == 0 ? null : acquisitions[0]);
        final drive = FasteningEvidence.replay(policy,
          check.subject,
          torqueSource,
          mode,
          acquisitions ?? []);
        if (check.fasteningScope == AssemblyFasteningScope.Installed) {
          final retention = check.fasteningRetention;
          if (retention == null) throw 'Installed fastener "${check.subject}" needs qualified withdrawal acceptance';
          final retentionAcquisitions = record.fasteningRetentionAcquisitions;
          FasteningRetentionEvidence.replay(drive,
            retention.toolId,
            retention.minimumClearanceM,
            retentionAcquisitions ?? []);
        }
      }
    }
    records.set(id, [for (record in evidence) {
      checkId: record.checkId,
      passed: record.passed,
      positionErrorMm: record.positionErrorMm,
      angleErrorRad: record.angleErrorRad,
      planningFastening: record.planningFastening == null
        ? null : PlanningFasteningEvidence.copy(record.planningFastening),
      fasteningStart: record.fasteningStart == null ? null : ScrewStartBinding.copy(record.fasteningStart),
      fasteningAcquisitions: record.fasteningAcquisitions == null ? null : [for (sample in record.fasteningAcquisitions)
        FasteningEvidence.copy(sample)],
      fasteningRetentionAcquisitions: record.fasteningRetentionAcquisitions == null
        ? null : [for (sample in record.fasteningRetentionAcquisitions) FasteningRetentionEvidence.copy(sample)]
    }]);
  }

  static function within(value:Null<Float>, limit:Null<Float>):Bool
    return value != null && limit != null && Math.isFinite(value) && value >= 0 && value <= limit;

  public function finished():Bool return [for (id in records.keys()) id].length == boundRecipe.data.operations.length;

  /** Rework invalidates every dependent acceptance record, including testing and final acceptance. */
  public function invalidate(id:String):Array<String> {
    boundRecipe.operation(id);
    generation++;
    final affected = Map<String, Bool>();
    affected.set(id, true);
    var changed = true;
    while (changed) {
      changed = false;
      for (op in boundRecipe.data.operations) {
        if (!affected.exists(op.id)) {
          for (prior in op.requires) {
            if (affected.exists(prior)) {
              affected.set(op.id, true);
              changed = true;
              break;
            }
          }
        }
      }
    }
    final removed:Array<String> = [];
    for (op in boundRecipe.ordered()) {
      if (affected.exists(op.id) && records.exists(op.id)) {
        records.remove(op.id);
        removed.push(op.id);
      }
    }
    return removed;
  }

  public function completed():Array<String> return [for (op in boundRecipe.ordered()) if (records.exists(op.id)) op.id];

  public function report():String return CanonicalJson.write({
    version: REPORT_VERSION,
    product: boundRecipe.data.product,
    mode: mode,
    recipeSha256: recipeSha256,
    finished: finished(),
    completed: completed(),
    evidence: [for (id in completed()) {operationId: id, checks: records.get(id)}]
  });
}
