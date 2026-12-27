package machines.web;

import componentkit.ComponentContract.ParameterSource;
import componentkit.ComponentRegistry;
import componentkit.QuantityUnits;
import machines.web.MachineCatalog.MachineCatalogEntry;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.AssemblyParam;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentLockfile;
import std.Int64;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.TextCursor;

private class MachineSession {
  public final entry:MachineCatalogEntry;
  public var assemblySource:String;
  public var jointOverrides:Map<String, Float>;

  public function new(entry:MachineCatalogEntry) {
    this.entry = entry;
    this.assemblySource = entry.assemblySource;
    this.jointOverrides = new Map();
  }
}

/**
 * Pure-data stateful machine configurator engine covering all 20 ADR-006 machines.
 *
 * Works identically on Host (unit tests) and `--target wasm-gc` (browser & Node V8)
 * with zero OCCT and zero filesystem dependencies.
 */
class MachineConfigurator {
  final registry:ComponentRegistry;
  final entries:Array<MachineCatalogEntry>;
  final sessions:Map<String, MachineSession>;

  function new(registry:ComponentRegistry, entries:Array<MachineCatalogEntry>) {
    this.registry = registry;
    this.entries = entries;
    this.sessions = new Map();
    for (entry in entries) {
      sessions.set(entry.id, new MachineSession(entry));
    }
  }

  /** Create a new configurator session initialized with all 20 embedded machines. */
  public static function create():Result<MachineConfigurator, String> {
    final registry = try MachineCatalog.buildRegistry();
    return Ok(new MachineConfigurator(registry, MachineCatalog.all()));
  }

  /** Return a JSON catalog listing all 20 machines with counts, sub-assembly flag, and lockfile status. */
  public function listMachines():JsonValue {
    final items:Array<JsonValue> = [];
    for (entry in entries) {
      final session = sessions.get(entry.id);
      final source = session?.assemblySource ?? entry.assemblySource;
      final evalRes = ComponentAssembly.open(source, registry);
      switch evalRes {
        case Ok(evaluated):
          var jointCount = 0;
          for (mate in evaluated.mates) {
            if (mate.isKinematic()) jointCount++;
          }
          var hasSub = entry.subAssemblies.length > 0;
          if (!hasSub) {
            for (occ in evaluated.resolved) {
              if (occ.sourceKind == Assembly) {
                hasSub = true;
                break;
              }
            }
          }
          final lockStatus = computeLockStatus(evaluated, entry.lockSource);
          items.push(Object(JsonObject.of([
            new JsonField("id", Text(entry.id)),
            new JsonField("title", Text(entry.title)),
            new JsonField("category", Text(entry.category)),
            new JsonField("occurrenceCount", Integer(Int64.ofInt(evaluated.resolved.length))),
            new JsonField("jointCount", Integer(Int64.ofInt(jointCount))),
            new JsonField("hasSubAssemblies", Bool(hasSub)),
            new JsonField("lockfileStatus", Text(lockStatus))
          ])));
        case Err(err):
          items.push(Object(JsonObject.of([
            new JsonField("id", Text(entry.id)),
            new JsonField("title", Text(entry.title)),
            new JsonField("category", Text(entry.category)),
            new JsonField("occurrenceCount", Integer(Int64.ofInt(0))),
            new JsonField("jointCount", Integer(Int64.ofInt(0))),
            new JsonField("hasSubAssemblies", Bool(entry.subAssemblies.length > 0)),
            new JsonField("lockfileStatus", Text("broken")),
            new JsonField("error", Text(err))
          ])));
      }
    }
    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("count", Integer(Int64.ofInt(items.length))),
      new JsonField("machines", List(items))
    ]));
  }

  /** Evaluate `machineId` (with any active session edits & joint overrides) and return a full JSON snapshot. */
  public function openMachine(machineId:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    return evaluateSession(session);
  }

  /**
   * Parse `rawText` with Layer 1 `QuantityUnits.parseDisplayValue` (accepting typed physical units like
   * `"1.5in"`, `"400W"`, `"1200mm"`, `"30deg"`), losslessly update `.assembly.hxon` via
   * `ComponentAssembly.setInput`, re-evaluate, and return the updated snapshot or structured error.
   */
  public function setParam(machineId:String, occId:String, paramName:String, rawText:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');

    final currentEval = switch ComponentAssembly.open(session.assemblySource, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };

    final paramState = switch ComponentAssembly.inspectParam(currentEval, occId, paramName) {
      case Ok(state): state;
      case Err(e): return fieldErrorJson(e, occId, paramName);
    };

    if (paramState.formula) {
      return fieldErrorJson('Parameter "$paramName" on #$occId is driven by a formula (${paramState.expression ?? ""}); edit the top-level assembly parameter instead',
        occId, paramName);
    }

    final parsedVal = switch parseInputValue(rawText, paramState.spec.type, paramState.value,
      paramState.control.hints.choices) {
        case Ok(v): v;
        case Err(msg): return fieldErrorJson(msg, occId, paramName);
      };

    final nextSource = switch ComponentAssembly.setInput(session.assemblySource, occId, paramName, parsedVal) {
      case Ok(src): src;
      case Err(e): return fieldErrorJson(e, occId, paramName);
    };

    final nextEval = switch ComponentAssembly.open(nextSource, registry) {
      case Ok(ev): ev;
      case Err(e): return fieldErrorJson(e, occId, paramName);
    };

    if (nextEval.hasErrors()) {
      return fieldErrorJson(firstErrorMessage(nextEval), occId, paramName, diagnosticsJson(nextEval));
    }

    session.assemblySource = nextSource;
    pruneOutOfRangeJoints(session, nextEval);
    return evaluateSession(session);
  }

  /**
   * Parse `rawText` for top-level assembly `param`, update `.assembly.hxon` via `ComponentAssembly.applyParams`
   * (propagating `#id.field` formulas automatically), re-evaluate, and return the updated snapshot.
   */
  public function setAssemblyParam(machineId:String, paramName:String, rawText:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');

    final currentEval = switch ComponentAssembly.open(session.assemblySource, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };

    final param = currentEval.param(paramName);
    if (param == null) return fieldErrorJson('Unknown assembly parameter "$paramName"', "assembly", paramName);
    if (param.formula) {
      return fieldErrorJson('Assembly parameter "$paramName" is a computed formula', "assembly", paramName);
    }

    final parsedVal = switch parseValueMatchingExisting(rawText, param.value) {
      case Ok(v): v;
      case Err(msg): return fieldErrorJson(msg, "assembly", paramName);
    };

    final nextSource = switch ComponentAssembly.applyParams(session.assemblySource, [paramName => parsedVal]) {
      case Ok(src): src;
      case Err(e): return fieldErrorJson(e, "assembly", paramName);
    };

    final nextEval = switch ComponentAssembly.open(nextSource, registry) {
      case Ok(ev): ev;
      case Err(e): return fieldErrorJson(e, "assembly", paramName);
    };

    if (nextEval.hasErrors()) {
      return fieldErrorJson(firstErrorMessage(nextEval), "assembly", paramName, diagnosticsJson(nextEval));
    }

    session.assemblySource = nextSource;
    pruneOutOfRangeJoints(session, nextEval);
    return evaluateSession(session);
  }

  /**
   * Live kinematic forward kinematics via `EvaluatedAssembly.withJointValues(...)`, updating
   * `previewScene` world poses without modifying `.assembly.hxon`.
   */
  public function setJointValue(machineId:String, jointKey:String, value:Float):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    if (!Math.isFinite(value)) return fieldErrorJson('Joint value must be finite', "joint", jointKey);

    final baseEval = switch ComponentAssembly.open(session.assemblySource, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };

    var matchedMate:Null<AssemblyMate> = null;
    for (mate in baseEval.mates) {
      if (!mate.isKinematic()) continue;
      if (mateKey(mate) == jointKey || mate.id == jointKey || mate.label == jointKey) {
        matchedMate = mate;
        break;
      }
    }
    if (matchedMate == null) {
      return fieldErrorJson('Unknown kinematic joint "$jointKey"', "joint", jointKey);
    }

    final canonicalKey = mateKey(matchedMate);
    final candidateOverrides = new Map<String, Float>();
    for (k => v in session.jointOverrides) candidateOverrides.set(k, v);
    candidateOverrides.set(canonicalKey, value);

    final posedEval = switch baseEval.withJointValues(candidateOverrides, registry) {
      case Ok(ev): ev;
      case Err(e): return fieldErrorJson(e, "joint", canonicalKey);
    };

    if (posedEval.hasErrors()) {
      return fieldErrorJson(firstErrorMessage(posedEval), "joint", canonicalKey, diagnosticsJson(posedEval));
    }

    session.jointOverrides = candidateOverrides;
    return buildSnapshot(session.entry, posedEval, session.assemblySource);
  }

  /** Restore a machine to its checked-in default `.assembly.hxon` and clear all joint overrides. */
  public function resetMachine(machineId:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    session.assemblySource = session.entry.assemblySource;
    session.jointOverrides = new Map();
    return evaluateSession(session);
  }

  function evaluateSession(session:MachineSession):JsonValue {
    final baseEval = switch ComponentAssembly.open(session.assemblySource, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };

    final hasOverrides = hasAnyEntries(session.jointOverrides);
    final finalEval = if (hasOverrides) {
      switch baseEval.withJointValues(session.jointOverrides, registry) {
        case Ok(posed): posed;
        case Err(_): baseEval;
      }
    } else {
      baseEval;
    };

    return buildSnapshot(session.entry, finalEval, session.assemblySource);
  }

  function buildSnapshot(entry:MachineCatalogEntry, evaluated:EvaluatedAssembly, assemblySource:String):JsonValue {
    final assemblyParamsJson:Array<JsonValue> = [];
    for (p in evaluated.params) {
      assemblyParamsJson.push(assemblyParamJson(p));
    }

    final variantsJson:Array<JsonValue> = [];
    for (v in evaluated.variants) {
      final states = switch ComponentAssembly.inspect(evaluated, v.id) {
        case Ok(list): list;
        case Err(_): [];
      };
      variantsJson.push(Object(JsonObject.of([
        new JsonField("id", Text(v.id)),
        new JsonField("label", Text(v.label)),
        new JsonField("alias", Text(v.alias)),
        new JsonField("params", List([for (s in states) paramStateJson(s)]))
      ])));
    }

    final occurrencesJson:Array<JsonValue> = [];
    for (occ in evaluated.resolved) {
      final states = switch ComponentAssembly.inspect(evaluated, occ.id) {
        case Ok(list): list;
        case Err(_): [];
      };
      occurrencesJson.push(Object(JsonObject.of([
        new JsonField("id", Text(occ.id)),
        new JsonField("label", Text(occ.label)),
        new JsonField("componentId", Text(occ.componentId)),
        new JsonField("version", Text(occ.version)),
        new JsonField("sourceKind", Text(ComponentLockfile.formatSourceKind(occ.sourceKind))),
        new JsonField("variantId", occ.variantId == null ? Null : Text(occ.variantId)),
        new JsonField("hash", occ.hash == null ? Null : Text(occ.hash)),
        new JsonField("pose", PreviewSceneBuilder.poseJson(occ.pose)),
        new JsonField("params", List([for (s in states) paramStateJson(s)]))
      ])));
    }

    final jointsJson:Array<JsonValue> = [];
    for (mate in evaluated.mates) {
      if (!mate.isKinematic()) continue;
      final kindLower = mate.kind.trim().toLowerCase();
      final unit = kindLower == "prismatic" ? "mm" : "deg";
      jointsJson.push(Object(JsonObject.of([
        new JsonField("key", Text(mateKey(mate))),
        new JsonField("label", Text(mate.label)),
        new JsonField("kind", Text(kindLower)),
        new JsonField("unit", Text(unit)),
        new JsonField("min", mate.min == null ? Null : numJson(mate.min)),
        new JsonField("max", mate.max == null ? Null : numJson(mate.max)),
        new JsonField("home", numJson(mate.home)),
        new JsonField("value", numJson(mate.value)),
        new JsonField("axis", Text(mate.axis)),
        new JsonField("axisVector", List([numJson(mate.axisX), numJson(mate.axisY), numJson(mate.axisZ)])),
        new JsonField("from", Text(mate.from)),
        new JsonField("to", Text(mate.to))
      ])));
    }

    final bomLines = evaluated.billOfMaterials();
    final bomJson:Array<JsonValue> = [];
    for (line in bomLines) {
      bomJson.push(Object(JsonObject.of([
        new JsonField("partNumber", Text(line.partNumber)),
        new JsonField("description", Text(line.description)),
        new JsonField("quantity", numJson(line.quantity)),
        new JsonField("unit", Text(line.unit)),
        new JsonField("category", Text(line.category)),
        new JsonField("manufacturer", line.manufacturer == null ? Null : Text(line.manufacturer)),
        new JsonField("sources", List([for (s in line.sources) Text(s)]))
      ])));
    }

    final lockJson = lockfileJson(evaluated, entry.lockSource);
    final sceneJson = PreviewSceneBuilder.build(evaluated, registry);

    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("machine", Object(JsonObject.of([
        new JsonField("id", Text(entry.id)),
        new JsonField("title", Text(entry.title)),
        new JsonField("category", Text(entry.category)),
        new JsonField("name", Text(evaluated.name)),
        new JsonField("lengthUnit", Text(evaluated.lengthUnit))
      ]))),
      new JsonField("params", Object(JsonObject.of([
        new JsonField("assembly", List(assemblyParamsJson)),
        new JsonField("variants", List(variantsJson)),
        new JsonField("occurrences", List(occurrencesJson))
      ]))),
      new JsonField("joints", List(jointsJson)),
      new JsonField("bom", List(bomJson)),
      new JsonField("lockfile", lockJson),
      new JsonField("diagnostics", List(diagnosticsJson(evaluated))),
      new JsonField("previewScene", sceneJson),
      new JsonField("assemblySource", Text(assemblySource))
    ]));
  }

  static function assemblyParamJson(p:AssemblyParam):JsonValue {
    var typeStr = "Any";
    var dimStr = "";
    var unitStr = "";
    var valJson:JsonValue = Null;
    if (p.value != null) {
      switch p.value {
        case Number(n, dim):
          dimStr = dim;
          if (dim != "") {
            typeStr = "quantity:" + dim;
            unitStr = QuantityUnits.displayUnit(dim);
          } else {
            typeStr = "Float";
          }
          valJson = numJson(n);
        case Boolean(b):
          typeStr = "Bool";
          valJson = Bool(b);
        case Text(s):
          typeStr = "String";
          valJson = Text(s);
        case Nil:
          valJson = Null;
        default:
          valJson = Text('${p.value}');
      }
    }
    return Object(JsonObject.of([
      new JsonField("name", Text(p.name)),
      new JsonField("id", p.id == null ? Null : Text(p.id)),
      new JsonField("type", Text(typeStr)),
      new JsonField("dimension", Text(dimStr)),
      new JsonField("unit", Text(unitStr)),
      new JsonField("value", valJson),
      new JsonField("exported", Bool(p.exported)),
      new JsonField("formula", Bool(p.formula)),
      new JsonField("expression", p.expression == null ? Null : Text(p.expression))
    ]));
  }

  static function paramStateJson(state:AssemblyParameterState):JsonValue {
    final dim = dimensionFromType(state.spec.type, state.value);
    final unit = state.spec.unit ?? (dim != "" ? QuantityUnits.displayUnit(dim) : "");
    final sourceInfo:{kind:String, inheritedFrom:Null<String>} = switch state.source {
      case SchemaDefault: {kind: "default", inheritedFrom: null};
      case Authored: {kind: "authored", inheritedFrom: null};
      case Inherited(defId): {kind: "inherited", inheritedFrom: defId};
    };

    return Object(JsonObject.of([
      new JsonField("name", Text(state.spec.name)),
      new JsonField("type", Text(state.spec.type)),
      new JsonField("dimension", Text(dim)),
      new JsonField("unit", Text(unit)),
      new JsonField("min", state.control.hints.minimum == null ? Null : numJson(state.control.hints.minimum)),
      new JsonField("max", state.control.hints.maximum == null ? Null : numJson(state.control.hints.maximum)),
      new JsonField("choices", List([for (c in state.control.hints.choices) Text(c)])),
      new JsonField("value", valueToJson(state.value)),
      new JsonField("source", Text(sourceInfo.kind)),
      new JsonField("inheritedFrom", sourceInfo.inheritedFrom == null ? Null : Text(sourceInfo.inheritedFrom)),
      new JsonField("formula", Bool(state.formula)),
      new JsonField("expression", state.expression == null ? Null : Text(state.expression)),
      new JsonField("canReset", Bool(state.canReset)),
      new JsonField("visible", Bool(state.control.visible)),
      new JsonField("enabled", Bool(state.control.enabled)),
      new JsonField("description", Text(state.spec.description))
    ]));
  }

  static function lockfileJson(evaluated:EvaluatedAssembly, lockSource:String):JsonValue {
    return switch ComponentLockfile.verify(evaluated, lockSource) {
      case Ok(v):
        var driftedCount = 0;
        var brokenCount = 0;
        final findingItems:Array<JsonValue> = [];
        for (f in v.findings) {
          switch f.kind {
            case BlueprintDrift, UnpinnedPackage, VersionMismatch:
              driftedCount++;
            case AssetHashMismatch, MissingLockedOccurrence, UnresolvedOccurrence:
              brokenCount++;
          }
          findingItems.push(Object(JsonObject.of([
            new JsonField("kind", Text('${f.kind}')),
            new JsonField("target", Text(f.target)),
            new JsonField("componentId", f.componentId == null ? Null : Text(f.componentId)),
            new JsonField("message", Text(f.message))
          ])));
        }
        final totalOccs = evaluated.resolved.length;
        final driftedTargets = new Map<String, Bool>();
        final brokenTargets = new Map<String, Bool>();
        for (f in v.findings) {
          switch f.kind {
            case BlueprintDrift, UnpinnedPackage, VersionMismatch:
              driftedTargets.set(f.target, true);
            case AssetHashMismatch, MissingLockedOccurrence, UnresolvedOccurrence:
              brokenTargets.set(f.target, true);
          }
        }
        var pinnedCount = 0;
        for (occ in evaluated.resolved) {
          if (!driftedTargets.exists(occ.id) && !brokenTargets.exists(occ.id)) pinnedCount++;
        }
        final status = v.clean ? "pinned" : (brokenCount > 0 ? "broken" : "drifted");
        Object(JsonObject.of([
          new JsonField("clean", Bool(v.clean)),
          new JsonField("status", Text(status)),
          new JsonField("totalCount", Integer(Int64.ofInt(totalOccs))),
          new JsonField("pinnedCount", Integer(Int64.ofInt(pinnedCount))),
          new JsonField("driftedCount", Integer(Int64.ofInt(driftedCount))),
          new JsonField("brokenCount", Integer(Int64.ofInt(brokenCount))),
          new JsonField("findings", List(findingItems))
        ]));
      case Err(err):
        Object(JsonObject.of([
          new JsonField("clean", Bool(false)),
          new JsonField("status", Text("broken")),
          new JsonField("totalCount", Integer(Int64.ofInt(evaluated.resolved.length))),
          new JsonField("pinnedCount", Integer(Int64.ofInt(0))),
          new JsonField("driftedCount", Integer(Int64.ofInt(0))),
          new JsonField("brokenCount", Integer(Int64.ofInt(1))),
          new JsonField("findings", List([
            Object(JsonObject.of([
              new JsonField("kind", Text("ParseError")),
              new JsonField("target", Text("materia.lock.hxon")),
              new JsonField("componentId", Null),
              new JsonField("message", Text(err))
            ]))
          ]))
        ]));
    };
  }

  static function computeLockStatus(evaluated:EvaluatedAssembly, lockSource:String):String {
    return switch ComponentLockfile.verify(evaluated, lockSource) {
      case Ok(v):
        if (v.clean) {
          "pinned";
        } else {
          var broken = false;
          for (f in v.findings) {
            switch f.kind {
              case AssetHashMismatch, MissingLockedOccurrence, UnresolvedOccurrence:
                broken = true;
              case BlueprintDrift, UnpinnedPackage, VersionMismatch:
            }
          }
          broken ? "broken" : "drifted";
        }
      case Err(_): "broken";
    };
  }

  static function diagnosticsJson(evaluated:EvaluatedAssembly):Array<JsonValue> {
    final out:Array<JsonValue> = [];
    for (d in evaluated.diagnostics) {
      out.push(Object(JsonObject.of([
        new JsonField("severity", Text(d.severity == Error ? "error" : "warning")),
        new JsonField("code", Text(d.code)),
        new JsonField("id", Text(d.id)),
        new JsonField("message", Text(d.message))
      ])));
    }
    return out;
  }

  static function parseInputValue(rawText:String, specType:String, currentValue:Value,
      choices:Array<String>):Result<Value, String> {
    final dim = dimensionFromType(specType, currentValue);
    if (specType == "Bool") {
      return parseBoolText(rawText);
    }
    if (specType == "String") {
      final clean = rawText.trim();
      if (choices.length > 0 && !choices.contains(clean)) {
        return Err('Invalid choice "$clean"; allowed: ${choices.join(", ")}');
      }
      return Ok(Text(clean));
    }
    if (dim != "" || specType == "Float" || specType == "Int") {
      final parsed = try QuantityUnits.parseDisplayValue(rawText, dim);
      if (specType == "Int") {
        final rounded = Math.fround(parsed);
        if (Math.abs(parsed - rounded) > 1e-6) {
          return Err('Expected an integer value, got "$rawText"');
        }
        return Ok(Number(rounded, dim));
      }
      return Ok(Number(parsed, dim));
    }
    return parseValueMatchingExisting(rawText, currentValue);
  }

  static function parseValueMatchingExisting(rawText:String, existing:Null<Value>):Result<Value, String> {
    if (existing == null) return Ok(Text(rawText.trim()));
    return switch existing {
      case Number(_, dim):
        final parsed = try QuantityUnits.parseDisplayValue(rawText, dim);
        Ok(Number(parsed, dim));
      case Boolean(_):
        parseBoolText(rawText);
      case Text(_):
        Ok(Text(rawText.trim()));
      default:
        Ok(Text(rawText.trim()));
    };
  }

  static function parseBoolText(rawText:String):Result<Value, String> {
    final lower = rawText.trim().toLowerCase();
    return switch lower {
      case "true", "1", "yes", "on": Ok(Boolean(true));
      case "false", "0", "no", "off": Ok(Boolean(false));
      default: Err('Invalid boolean value "$rawText" (expected "true" or "false")');
    };
  }

  static function dimensionFromType(specType:String, currentValue:Value):String {
    final cursor = new TextCursor(specType);
    if (cursor.skipText("quantity:")) return specType.slice(cursor.index()).trim();
    return switch currentValue {
      case Number(_, dim): dim;
      default: "";
    };
  }

  static function valueToJson(v:Value):JsonValue {
    return switch v {
      case Number(n, _): numJson(n);
      case Boolean(b): Bool(b);
      case Text(s): Text(s);
      case Nil: Null;
      default: Text('$v');
    };
  }

  static function mateKey(mate:AssemblyMate):String {
    if (mate.id != null && mate.id.trim() != "") return mate.id.trim();
    if (mate.label.trim() != "") return mate.label.trim();
    return mate.to;
  }

  static function pruneOutOfRangeJoints(session:MachineSession, evaluated:EvaluatedAssembly):Void {
    if (!hasAnyEntries(session.jointOverrides)) return;
    final kept = new Map<String, Float>();
    for (mate in evaluated.mates) {
      if (!mate.isKinematic()) continue;
      final key = mateKey(mate);
      final val = session.jointOverrides.get(key);
      if (val == null) continue;
      final inMin = mate.min == null || val >= mate.min;
      final inMax = mate.max == null || val <= mate.max;
      if (inMin && inMax) kept.set(key, val);
    }
    session.jointOverrides = kept;
  }

  static function hasAnyEntries(map:Map<String, Float>):Bool {
    for (_ in map.keys()) return true;
    return false;
  }

  static function firstErrorMessage(evaluated:EvaluatedAssembly):String {
    for (d in evaluated.diagnostics) {
      if (d.severity == Error) return d.message;
    }
    return "Validation error";
  }

  static function errorJson(message:String):JsonValue {
    return Object(JsonObject.of([
      new JsonField("ok", Bool(false)),
      new JsonField("error", Text(message))
    ]));
  }

  static function fieldErrorJson(message:String, target:String, field:String,
      ?diagnostics:Array<JsonValue>):JsonValue {
    final fields:Array<JsonField> = [
      new JsonField("ok", Bool(false)),
      new JsonField("error", Text(message)),
      new JsonField("target", Text(target)),
      new JsonField("field", Text(field))
    ];
    if (diagnostics != null) fields.push(new JsonField("diagnostics", List(diagnostics)));
    return Object(JsonObject.of(fields));
  }

  static function numJson(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }
}
