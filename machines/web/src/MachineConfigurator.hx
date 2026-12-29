package machines.web;

import materia.component.ComponentContract.ParameterSource;
import materia.component.ComponentRegistry;
import materia.component.QuantityUnits;
import materia.jobs.CamPostProcessor;
import machines.web.MachineCatalog.MachineCatalogEntry;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.AssemblyParam;
import materia.project.authoring.ComponentAssembly.AssemblyParameterState;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ConstrainedAssemblyDrag;
import std.Int64;
import std.expression.Value;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.TextCursor;

private class MachineSession {
  public var assemblySource:String;
  public var jointOverrides:Map<String, Float>;
  public var subAssemblyJointOverrides:Map<String, Map<String, Float>>;
  public var activeVariantId:Null<String>;
  public var activeDrag:Null<ConstrainedAssemblyDrag>;
  public var dragStartGrab:Null<{x:Float, y:Float, z:Float}>;
  public var dragStartOccId:Null<String>;

  public function new(public final entry:MachineCatalogEntry) {
    this.assemblySource = entry.assemblySource;
    this.jointOverrides = Map();
    this.subAssemblyJointOverrides = Map();
    this.activeVariantId = entry.defaultVariant;
    this.activeDrag = null;
    this.dragStartGrab = null;
    this.dragStartOccId = null;
  }

  public function clearDrag():Void {
    this.activeDrag = null;
    this.dragStartGrab = null;
    this.dragStartOccId = null;
  }
}

/**
 * Pure-data stateful machine configurator engine covering all 20 ADR-006 machines.
 *
 * Works identically on Host (unit tests) and `--target wasm-gc` (browser & Node V8)
 * with zero OCCT and zero filesystem dependencies.
 */
class MachineConfigurator {
  final sessions:Map<String, MachineSession>;

  function new(final registry:ComponentRegistry, final entries:Array<MachineCatalogEntry>) {
    this.sessions = Map();
    for (entry in entries) {
      sessions.set(entry.id, MachineSession(entry));
    }
  }

  /** Create a new configurator session initialized with all 20 embedded machines. */
  public static function create():Result<MachineConfigurator, String> {
    final registry = try MachineCatalog.buildRegistry();
    return Ok(MachineConfigurator(registry, MachineCatalog.all()));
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
          final defaultVar = entry.defaultVariant != null ? entry.variantById(entry.defaultVariant) : null;
          final jobKind = defaultVar?.jobKind;
          items.push(Object(JsonObject.of([
            JsonField("id", Text(entry.id)),
            JsonField("title", Text(entry.title)),
            JsonField("category", Text(entry.category)),
            JsonField("occurrenceCount", Integer(Int64.ofInt(evaluated.resolved.length))),
            JsonField("jointCount", Integer(Int64.ofInt(jointCount))),
            JsonField("hasSubAssemblies", Bool(hasSub)),
            JsonField("variantCount", Integer(Int64.ofInt(entry.variants.length))),
            JsonField("defaultVariant", entry.defaultVariant == null ? Null : Text(entry.defaultVariant)),
            JsonField("jobKind", jobKind == null ? Null : Text(jobKind)),
            JsonField("lockfileStatus", Text(lockStatus))
          ])));
        case Err(err):
          final defaultVar = entry.defaultVariant != null ? entry.variantById(entry.defaultVariant) : null;
          final jobKind = defaultVar?.jobKind;
          items.push(Object(JsonObject.of([
            JsonField("id", Text(entry.id)),
            JsonField("title", Text(entry.title)),
            JsonField("category", Text(entry.category)),
            JsonField("occurrenceCount", Integer(Int64.ofInt(0))),
            JsonField("jointCount", Integer(Int64.ofInt(0))),
            JsonField("hasSubAssemblies", Bool(entry.subAssemblies.length > 0)),
            JsonField("variantCount", Integer(Int64.ofInt(entry.variants.length))),
            JsonField("defaultVariant", entry.defaultVariant == null ? Null : Text(entry.defaultVariant)),
            JsonField("jobKind", jobKind == null ? Null : Text(jobKind)),
            JsonField("lockfileStatus", Text("broken")),
            JsonField("error", Text(err))
          ])));
      }
    }
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("count", Integer(Int64.ofInt(items.length))),
      JsonField("machines", List(items))
    ]));
  }

  /** Evaluate any pure-data ADR-006 `.assembly.hxon` source string (optionally with live joint overrides) against the catalog registry. */
  public function evaluateAssembly(source:String, ?jointOverrides:Map<String, Float>):JsonValue {
    final baseEval = switch ComponentAssembly.open(source, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };
    final evaluated = if (jointOverrides != null && hasAnyEntries(jointOverrides)) {
      switch baseEval.withJointValues(jointOverrides, registry) {
        case Ok(ev): ev;
        case Err(e): return errorJson(e);
      }
    } else {
      baseEval;
    };
    final poses:Array<JsonValue> = [];
    for (occ in evaluated.resolved) {
      final p = occ.pose;
      poses.push(Object(JsonObject.of([
        JsonField("id", Text(occ.id)),
        JsonField("pose", List([
          numJson(p.ox), numJson(p.oy), numJson(p.oz),
          numJson(p.xx), numJson(p.xy), numJson(p.xz),
          numJson(p.yx), numJson(p.yy), numJson(p.yz),
          numJson(p.zx), numJson(p.zy), numJson(p.zz)
        ]))
      ])));
    }
    final coupledDriven = Map<String, Bool>();
    final couplesJson:Array<JsonValue> = [];
    for (c in evaluated.couples) {
      coupledDriven.set(c.driven, true);
      final termsJson:Array<JsonValue> = [
        for (t in c.terms)
          Object(JsonObject.of([JsonField("joint", Text(t.joint)), JsonField("ratio", numJson(t.ratio))]))
      ];
      couplesJson.push(Object(JsonObject.of([
        JsonField("id", c.id == null ? Null : Text(c.id)),
        JsonField("label", Text(c.label)),
        JsonField("driven", Text(c.driven)),
        JsonField("offset", numJson(c.offset)),
        JsonField("terms", List(termsJson))
      ])));
    }
    final jointsJson:Array<JsonValue> = [];
    for (mate in evaluated.mates) {
      if (!mate.isKinematic()) continue;
      final key = mateKey(mate);
      jointsJson.push(Object(JsonObject.of([
        JsonField("key", Text(key)),
        JsonField("kind", Text(mate.kind.trim().toLowerCase())),
        JsonField("value", numJson(mate.value)),
        JsonField("coupled", Bool(coupledDriven.exists(key)))
      ])));
    }
    final diags:Array<JsonValue> = [];
    for (d in evaluated.diagnostics) {
      final sev = switch d.severity {
        case Error: "error";
        case Warning: "warning";
      };
      diags.push(Object(JsonObject.of([
        JsonField("code", Text(d.code)),
        JsonField("id", Text(d.id)),
        JsonField("severity", Text(sev)),
        JsonField("message", Text(d.message))
      ])));
    }
    final movable:Array<JsonValue> = [for (id in evaluated.movableOccurrences) Text(id)];
    final pendingTopo:Array<JsonValue> = [for (id in evaluated.pendingTopologyMates) Text(id)];
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("hasErrors", Bool(evaluated.hasErrors())),
      JsonField("freeDofs", Integer(Int64.ofInt(evaluated.freeDofs))),
      JsonField("movableOccurrences", List(movable)),
      JsonField("pendingTopologyMates", List(pendingTopo)),
      JsonField("diagnostics", List(diags)),
      JsonField("joints", List(jointsJson)),
      JsonField("couples", List(couplesJson)),
      JsonField("poses", List(poses))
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
   * Live kinematic forward kinematics via `EvaluatedAssembly.withJointValues(...)` (or
   * `withSubAssemblyJointValues(...)` for flexible sub-assembly joints keyed as `occId::jointKey`),
   * updating `previewScene` world poses without modifying `.assembly.hxon`.
   */
  public function setJointValue(machineId:String, jointKey:String, value:Float):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    if (!Math.isFinite(value)) return fieldErrorJson('Joint value must be finite', "joint", jointKey);

    session.clearDrag();
    final baseEval = switch ComponentAssembly.open(session.assemblySource, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };

    final sepParts = jointKey.split("::");
    if (sepParts.length >= 2) {
      final occId = sepParts[0].trim();
      final innerKey = sepParts.slice(1).join("::").trim();
      if (occId == "" || innerKey == "") {
        return fieldErrorJson('Invalid flexible sub-assembly joint key "$jointKey"', "joint", jointKey);
      }
      final existingSub = session.subAssemblyJointOverrides.get(occId);
      final candidateSub = Map<String, Float>();
      if (existingSub != null) {
        for (k => v in existingSub) candidateSub.set(k, v);
      }
      candidateSub.set(innerKey, value);

      final posedBase = if (hasAnyEntries(session.jointOverrides)) {
        switch baseEval.withJointValues(session.jointOverrides, registry) {
          case Ok(ev): ev;
          case Err(e): return fieldErrorJson(e, "joint", jointKey);
        }
      } else {
        baseEval;
      };
      final nextEval = switch posedBase.withSubAssemblyJointValues(occId, candidateSub, registry) {
        case Ok(ev): ev;
        case Err(e): return fieldErrorJson(e, "joint", jointKey);
      };
      session.subAssemblyJointOverrides.set(occId, candidateSub);
      return buildSnapshot(session, nextEval);
    }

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
    final candidateOverrides = Map<String, Float>();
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
    final finalEval = applySubAssemblyOverrides(session, posedEval);
    return buildSnapshot(session, finalEval);
  }

  /**
   * Begin a live pure-data constrained 3D drag session on occurrence `occId` using
   * `EvaluatedAssembly.beginConstrainedDragAt(...)`.
   */
  public function beginDrag(machineId:String, occId:String, ?grabX:Float, ?grabY:Float,
      ?grabZ:Float):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    final currentEval = switch evaluateCurrentAssembly(session) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };
    final topOccId = occId.split("/")[0];
    final occ = currentEval.occurrence(topOccId);
    if (occ == null) return errorJson('Unknown occurrence "$occId"');

    final gx = grabX != null && Math.isFinite(grabX) ? grabX : occ.pose.ox;
    final gy = grabY != null && Math.isFinite(grabY) ? grabY : occ.pose.oy;
    final gz = grabZ != null && Math.isFinite(grabZ) ? grabZ : occ.pose.oz;

    final drag = switch currentEval.beginConstrainedDragAt(topOccId, gx, gy, gz) {
      case Ok(d): d;
      case Err(e):
        session.clearDrag();
        return Object(JsonObject.of([
          JsonField("ok", Bool(false)),
          JsonField("machineId", Text(machineId)),
          JsonField("occurrenceId", Text(topOccId)),
          JsonField("movable", Bool(false)),
          JsonField("error", Text(e))
        ]));
    };

    session.activeDrag = drag;
    session.dragStartGrab = {x: gx, y: gy, z: gz};
    session.dragStartOccId = topOccId;

    final jointsJson:Array<JsonField> = [];
    for (k => v in drag.currentJointValues()) {
      jointsJson.push(JsonField(k, numJson(v)));
    }
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("machineId", Text(machineId)),
      JsonField("occurrenceId", Text(topOccId)),
      JsonField("movable", Bool(true)),
      JsonField("freeDofs", Integer(Int64.ofInt(currentEval.freeDofs))),
      JsonField("grabPoint", List([numJson(gx), numJson(gy), numJson(gz)])),
      JsonField("jointValues", Object(JsonObject.of(jointsJson)))
    ]));
  }

  /**
   * Advance the active constrained drag by delta `(dxMm, dyMm, dzMm)` in world millimetres,
   * returning the live updated machine snapshot with `dragStatus`.
   */
  public function updateDrag(machineId:String, dxMm:Float, dyMm:Float, dzMm:Float):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    final drag = session.activeDrag;
    final startGrab = session.dragStartGrab;
    if (drag == null || startGrab == null) {
      return errorJson('No active drag session on "$machineId"; call beginDrag first');
    }
    if (!Math.isFinite(dxMm) || !Math.isFinite(dyMm) || !Math.isFinite(dzMm)) {
      return errorJson("Drag delta coordinates must be finite numbers");
    }

    final step = drag.moveTo(startGrab.x + dxMm, startGrab.y + dyMm, startGrab.z + dzMm);
    final changedJoints = drag.changedJointValues();
    final changedFields:Array<JsonField> = [];
    for (k => v in changedJoints) {
      changedFields.push(JsonField(k, numJson(v)));
    }
    if (step.converged) {
      for (k => v in step.jointValues) {
        session.jointOverrides.set(k, v);
      }
    }

    final snap = buildSnapshot(session, step.assembly);
    return switch snap {
      case Object(obj):
        final fields:Array<JsonField> = [for (f in obj) f];
        fields.push(JsonField("dragStatus", Object(JsonObject.of([
          JsonField("active", Bool(true)),
          JsonField("occurrenceId", Text(drag.occurrenceId)),
          JsonField("converged", Bool(step.converged)),
          JsonField("following", Bool(step.following)),
          JsonField("iterations", Integer(Int64.ofInt(step.iterations))),
          JsonField("residual", numJson(step.residual)),
          JsonField("targetError", numJson(step.targetError)),
          JsonField("maxPositionError", numJson(step.maxPositionError)),
          JsonField("maxAngularError", numJson(step.maxAngularError)),
          JsonField("grabbedPoint", List([
            numJson(step.grabbedPoint.x),
            numJson(step.grabbedPoint.y),
            numJson(step.grabbedPoint.z)
          ])),
          JsonField("message", Text(step.message)),
          JsonField("changedJoints", Object(JsonObject.of(changedFields)))
        ]))));
        Object(JsonObject.of(fields));
      default:
        snap;
    };
  }

  /** End the active constrained drag session, committing solved joint values into session state. */
  public function endDrag(machineId:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    final drag = session.activeDrag;
    var changedJointCount = 0;
    var movedFreeCount = 0;
    if (drag != null) {
      final changed = drag.changedJointValues();
      for (k => v in changed) {
        session.jointOverrides.set(k, v);
        changedJointCount++;
      }
      final freeMoved = drag.movedFreeOccurrences();
      for (_ in freeMoved.keys()) movedFreeCount++;
      if (movedFreeCount > 0) {
        if (drag.buildCommitSource(session.assemblySource) is Ok(nextSrc)) {
          if (ComponentAssembly.open(nextSrc, registry) is Ok(ev)) {
            if (!ev.hasErrors()) session.assemblySource = nextSrc;
          }
        }
      }
      session.clearDrag();
    }
    final snap = evaluateSession(session);
    return switch snap {
      case Object(obj):
        final fields:Array<JsonField> = [for (f in obj) f];
        fields.push(JsonField("dragCommitted", Object(JsonObject.of([
          JsonField("changedJointCount", Integer(Int64.ofInt(changedJointCount))),
          JsonField("movedFreeCount", Integer(Int64.ofInt(movedFreeCount)))
        ]))));
        Object(JsonObject.of(fields));
      default:
        snap;
    };
  }

  /** Reset all kinematic, flexible sub-assembly, and active drag joint overrides without losing parameter edits. */
  public function resetJoints(machineId:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    session.clearDrag();
    session.jointOverrides = Map();
    session.subAssemblyJointOverrides = Map();
    return evaluateSession(session);
  }

  /** Generate a multi-view A3 engineering drawing SVG (Front/Right/Top/ISO + dims + balloons + BOM table). */
  public function renderDrawingSvg(machineId:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    final evaluated = switch evaluateCurrentAssembly(session) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };
    final svg = switch DrawingSvgGenerator.renderAssembly(session.entry.title, session.entry.id, evaluated,
      registry) {
        case Ok(s): s;
        case Err(e): return errorJson(e);
      };
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("machineId", Text(session.entry.id)),
      JsonField("filename", Text('${session.entry.id}-drawing.svg')),
      JsonField("format", Text("A3")),
      JsonField("svg", Text(svg))
    ]));
  }

  /** Evaluate an arbitrary `.part.hxon` source string into a Manifold-ready FeatureGraph program JSON. */
  public function evaluatePartHxon(sourceText:String, ?paramsJson:String):JsonValue {
    return PartPlayground.evaluate(sourceText, paramsJson);
  }

  /** List starter `.part.hxon` presets for the client-side Part Playground. */
  public function listPartPresets():JsonValue {
    return PartPlayground.listPresets();
  }

  /** List available project variants (bare `"assembly"` plus all declared `.project.hxon` variants) for `machineId`. */
  public function listVariants(machineId:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("machineId", Text(session.entry.id)),
      JsonField("defaultVariant", session.entry.defaultVariant == null ? Null : Text(session.entry.defaultVariant)),
      JsonField("activeVariant", Text(session.activeVariantId ?? "assembly")),
      JsonField("variants", List(projectVariantListJson(session.entry)))
    ]));
  }

  /** Switch the active project variant (`"assembly"` / `null` for bare assembly, or a declared variant ID) and return the updated snapshot. */
  public function setVariant(machineId:String, variantId:Null<String>):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    final trimmed = variantId?.trim() ?? "";
    if (trimmed == "" || trimmed == "assembly") {
      session.activeVariantId = null;
      return evaluateSession(session);
    }
    if (session.entry.variantById(trimmed) == null) {
      return errorJson('Unknown variant "$trimmed" on machine "$machineId"');
    }
    session.activeVariantId = trimmed;
    return evaluateSession(session);
  }

  /**
   * Evaluate the `.job.hxon` preview overlay & live envelope diagnostics for `machineId` and `variantId`
   * against the current session assembly (or optional transient `paramsJson` parameter overrides).
   */
  public function evaluateJobOverlay(machineId:String, variantId:Null<String>, ?paramsJson:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');

    var source = session.assemblySource;
    if (paramsJson != null && paramsJson.trim() != "") {
      source = switch applyTransientParams(source, paramsJson) {
        case Ok(next): next;
        case Err(msg): return errorJson(msg);
      };
    }

    final baseEval = switch ComponentAssembly.open(source, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };
    final hasOverrides = hasAnyEntries(session.jointOverrides);
    final evaluated = if (hasOverrides) {
      switch baseEval.withJointValues(session.jointOverrides, registry) {
        case Ok(posed): posed;
        case Err(_): baseEval;
      }
    } else {
      baseEval;
    };

    final targetVariant:Null<String> = if (variantId == null) {
      null;
    } else {
      final trimmed = variantId.trim();
      trimmed == "" || trimmed == "assembly" ? null : trimmed;
    };

    final overlay = switch JobOverlayEvaluator.evaluate(session.entry, evaluated, targetVariant) {
      case Ok(val): val;
      case Err(e): return errorJson(e);
    };
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("machineId", Text(session.entry.id)),
      JsonField("variantId", Text(targetVariant ?? "assembly")),
      JsonField("jobOverlay", overlay ?? Null)
    ]));
  }

  /**
   * Generate shop-floor CAM / robot program output (`grbl`, `linuxcnc`, `klipper`, `marlin`, `xyuv`,
   * `urscript`, `bend-csv`) directly in Wasm-GC using `materia.jobs.CamPostProcessor`.
   * Validates the attached `.job.hxon` against the live configured assembly first and cleanly
   * refuses out-of-envelope jobs, matching Desktop and CLI behavior.
   */
  public function exportCam(machineId:String, variantId:Null<String>, ?format:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');

    final requestedFmt = format?.trim() ?? "auto";
    final effectiveFmt = requestedFmt == "" ? "auto" : requestedFmt;
    if (!CamPostProcessor.isSupportedCamFormat(effectiveFmt)) {
      return errorJson('Unsupported CAM format "$effectiveFmt"');
    }

    final baseEval = switch ComponentAssembly.open(session.assemblySource, registry) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };
    final hasOverrides = hasAnyEntries(session.jointOverrides);
    final evaluated = if (hasOverrides) {
      switch baseEval.withJointValues(session.jointOverrides, registry) {
        case Ok(posed): posed;
        case Err(_): baseEval;
      }
    } else {
      baseEval;
    };

    final targetVariant:Null<String> = if (variantId != null && variantId.trim() != "") {
      variantId.trim();
    } else {
      session.activeVariantId;
    };
    if (targetVariant == null || targetVariant == "assembly") {
      return errorJson('Select a job variant on "${session.entry.id}" before exporting CAM');
    }

    final built = switch JobOverlayEvaluator.buildValidatedAttachment(session.entry, evaluated, targetVariant) {
      case Ok(v): v;
      case Err(e): return errorJson('Cannot export CAM — job validation failed: $e');
    };
    final posted = switch CamPostProcessor.post(built.payload, effectiveFmt) {
      case Ok(res): res;
      case Err(e): return errorJson(e);
    };

    final filename = '${session.entry.id}-${built.variant.id}.${posted.extension}';
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("machineId", Text(session.entry.id)),
      JsonField("variantId", Text(built.variant.id)),
      JsonField("kind", Text(posted.kind)),
      JsonField("format", Text(posted.format)),
      JsonField("extension", Text(posted.extension)),
      JsonField("filename", Text(filename)),
      JsonField("lineCount", Integer(Int64.ofInt(posted.lineCount))),
      JsonField("estimatedCycleTimeSec", numJson(posted.estimatedCycleTimeSec)),
      JsonField("estimatedDistanceMm", numJson(posted.estimatedDistanceMm)),
      JsonField("programText", Text(posted.programText))
    ]));
  }

  /** Restore a machine to its checked-in default `.assembly.hxon`, default variant, and clear all joint overrides. */
  public function resetMachine(machineId:String):JsonValue {
    final session = sessions.get(machineId);
    if (session == null) return errorJson('Unknown machine "$machineId"');
    session.clearDrag();
    session.assemblySource = session.entry.assemblySource;
    session.jointOverrides = Map();
    session.subAssemblyJointOverrides = Map();
    session.activeVariantId = session.entry.defaultVariant;
    return evaluateSession(session);
  }

  function evaluateCurrentAssembly(session:MachineSession):Result<EvaluatedAssembly, String> {
    final baseEval = try ComponentAssembly.open(session.assemblySource, registry);
    final hasOverrides = hasAnyEntries(session.jointOverrides);
    final posedEval = if (hasOverrides) {
      switch baseEval.withJointValues(session.jointOverrides, registry) {
        case Ok(posed): posed;
        case Err(_): baseEval;
      }
    } else {
      baseEval;
    };
    return Ok(applySubAssemblyOverrides(session, posedEval));
  }

  function applySubAssemblyOverrides(session:MachineSession, evaluated:EvaluatedAssembly):EvaluatedAssembly {
    var current = evaluated;
    for (occId => overrides in session.subAssemblyJointOverrides) {
      if (!hasAnyEntries(overrides)) continue;
      if (current.withSubAssemblyJointValues(occId, overrides, registry) is Ok(next)) {
        current = next;
      }
    }
    return current;
  }

  function evaluateSession(session:MachineSession):JsonValue {
    final finalEval = switch evaluateCurrentAssembly(session) {
      case Ok(ev): ev;
      case Err(e): return errorJson(e);
    };
    return buildSnapshot(session, finalEval);
  }

  function buildSnapshot(session:MachineSession, evaluated:EvaluatedAssembly):JsonValue {
    final entry = session.entry;
    final assemblySource = session.assemblySource;
    final activeVariantId = session.activeVariantId;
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
        JsonField("id", Text(v.id)),
        JsonField("label", Text(v.label)),
        JsonField("alias", Text(v.alias)),
        JsonField("params", List([for (s in states) paramStateJson(s)]))
      ])));
    }

    final occurrencesJson:Array<JsonValue> = [];
    for (occ in evaluated.resolved) {
      final states = switch ComponentAssembly.inspect(evaluated, occ.id) {
        case Ok(list): list;
        case Err(_): [];
      };
      occurrencesJson.push(Object(JsonObject.of([
        JsonField("id", Text(occ.id)),
        JsonField("label", Text(occ.label)),
        JsonField("componentId", Text(occ.componentId)),
        JsonField("version", Text(occ.version)),
        JsonField("sourceKind", Text(ComponentLockfile.formatSourceKind(occ.sourceKind))),
        JsonField("variantId", occ.variantId == null ? Null : Text(occ.variantId)),
        JsonField("hash", occ.hash == null ? Null : Text(occ.hash)),
        JsonField("pose", PreviewSceneBuilder.poseJson(occ.pose)),
        JsonField("params", List([for (s in states) paramStateJson(s)]))
      ])));
    }

    final coupledDriven = Map<String, Bool>();
    final couplesJson:Array<JsonValue> = [];
    for (c in evaluated.couples) {
      coupledDriven.set(c.driven, true);
      final termsJson:Array<JsonValue> = [
        for (t in c.terms)
          Object(JsonObject.of([JsonField("joint", Text(t.joint)), JsonField("ratio", numJson(t.ratio))]))
      ];
      couplesJson.push(Object(JsonObject.of([
        JsonField("id", c.id == null ? Null : Text(c.id)),
        JsonField("label", Text(c.label)),
        JsonField("driven", Text(c.driven)),
        JsonField("offset", numJson(c.offset)),
        JsonField("terms", List(termsJson))
      ])));
    }

    final jointsJson:Array<JsonValue> = [];
    for (mate in evaluated.mates) {
      if (!mate.isKinematic()) continue;
      final kindLower = mate.kind.trim().toLowerCase();
      final unit = kindLower == "prismatic" ? "mm" : "deg";
      final key = mateKey(mate);
      jointsJson.push(Object(JsonObject.of([
        JsonField("key", Text(key)),
        JsonField("label", Text(mate.label)),
        JsonField("kind", Text(kindLower)),
        JsonField("source", Text("explicit")),
        JsonField("unit", Text(unit)),
        JsonField("min", mate.min == null ? Null : numJson(mate.min)),
        JsonField("max", mate.max == null ? Null : numJson(mate.max)),
        JsonField("home", numJson(mate.home)),
        JsonField("value", numJson(mate.value)),
        JsonField("coupled", Bool(coupledDriven.exists(key))),
        JsonField("axis", Text(mate.axis)),
        JsonField("axisVector", List([numJson(mate.axisX), numJson(mate.axisY), numJson(mate.axisZ)])),
        JsonField("from", Text(mate.from)),
        JsonField("to", Text(mate.to))
      ])));
    }

    final inferredJson:Array<JsonValue> = [];
    for (inf in evaluated.inferredJoints) {
      inferredJson.push(Object(JsonObject.of([
        JsonField("id", Text(inf.id)),
        JsonField("kind", Text('${inf.kind}')),
        JsonField("parentBody", Text(inf.parentBody)),
        JsonField("childBody", Text(inf.childBody)),
        JsonField("pivot", List([numJson(inf.pivot.x), numJson(inf.pivot.y), numJson(inf.pivot.z)])),
        JsonField("axis", List([numJson(inf.axis.x), numJson(inf.axis.y), numJson(inf.axis.z)])),
        JsonField("mateIds", List([for (mId in inf.mateIds) Text(mId)]))
      ])));
    }

    final flexibleJson:Array<JsonValue> = collectFlexibleJointsJson(session, evaluated);
    final movableSet = Map<String, Bool>();
    final movableJson:Array<JsonValue> = [];
    for (id in evaluated.movableOccurrences) {
      if (!movableSet.exists(id)) {
        movableSet.set(id, true);
        movableJson.push(Text(id));
      }
    }
    for (mate in evaluated.mates) {
      if (!mate.isKinematic()) continue;
      final targetOcc = mate.to.split(".")[0].trim();
      if (targetOcc != "" && !movableSet.exists(targetOcc)) {
        movableSet.set(targetOcc, true);
        movableJson.push(Text(targetOcc));
      }
    }

    final bomLines = evaluated.billOfMaterials();
    final bomJson:Array<JsonValue> = [];
    for (line in bomLines) {
      bomJson.push(Object(JsonObject.of([
        JsonField("partNumber", Text(line.partNumber)),
        JsonField("description", Text(line.description)),
        JsonField("quantity", numJson(line.quantity)),
        JsonField("unit", Text(line.unit)),
        JsonField("category", Text(line.category)),
        JsonField("manufacturer", line.manufacturer == null ? Null : Text(line.manufacturer)),
        JsonField("sources", List([for (s in line.sources) Text(s)]))
      ])));
    }

    final lockJson = lockfileJson(evaluated, entry.lockSource);
    final sceneJson = PreviewSceneBuilder.build(evaluated, registry);
    final jobOverlayJson:JsonValue = switch JobOverlayEvaluator.evaluate(entry, evaluated, activeVariantId) {
      case Ok(overlay): overlay ?? Null;
      case Err(err):
        Object(JsonObject.of([
          JsonField("variantId", Text(activeVariantId ?? "assembly")),
          JsonField("valid", Bool(false)),
          JsonField("errors", List([Text(err)])),
          JsonField("warnings", List([])),
          JsonField("summaryMetrics", List([])),
          JsonField("segments", List([])),
          JsonField("markers", List([]))
        ]));
    };

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("machine", Object(JsonObject.of([
        JsonField("id", Text(entry.id)),
        JsonField("title", Text(entry.title)),
        JsonField("category", Text(entry.category)),
        JsonField("name", Text(evaluated.name)),
        JsonField("lengthUnit", Text(evaluated.lengthUnit))
      ]))),
      JsonField("projectVariants", Object(JsonObject.of([
        JsonField("defaultVariant", entry.defaultVariant == null ? Null : Text(entry.defaultVariant)),
        JsonField("activeVariant", Text(activeVariantId ?? "assembly")),
        JsonField("variants", List(projectVariantListJson(entry)))
      ]))),
      JsonField("jobOverlay", jobOverlayJson),
      JsonField("params", Object(JsonObject.of([
        JsonField("assembly", List(assemblyParamsJson)),
        JsonField("variants", List(variantsJson)),
        JsonField("occurrences", List(occurrencesJson))
      ]))),
      JsonField("joints", List(jointsJson)),
      JsonField("inferredJoints", List(inferredJson)),
      JsonField("flexibleJoints", List(flexibleJson)),
      JsonField("couples", List(couplesJson)),
      JsonField("movableOccurrences", List(movableJson)),
      JsonField("freeDofs", Integer(Int64.ofInt(evaluated.freeDofs))),
      JsonField("bom", List(bomJson)),
      JsonField("massBudget", massBudgetJson(evaluated)),
      JsonField("lockfile", lockJson),
      JsonField("diagnostics", List(diagnosticsJson(evaluated))),
      JsonField("previewScene", sceneJson),
      JsonField("assemblySource", Text(assemblySource))
    ]));
  }

  /** Mass, centre of gravity and mass by material; `estimatedParts` counts those weighed from their bounding box. */
  function massBudgetJson(evaluated:EvaluatedAssembly):JsonValue {
    final mass = AssemblyMassEvaluator.evaluate(evaluated, registry);
    final cog = mass.worldCogMm;
    final estimated = [for (b in mass.bodies) if (b.source == AnalyticEstimate) b].length;
    return Object(JsonObject.of([
      JsonField("totalMassKg", numJson(mass.totalMassKg)),
      JsonField("cogMm", List([numJson(cog.x), numJson(cog.y), numJson(cog.z)])),
      JsonField("estimatedParts", Integer(Int64.ofInt(estimated))),
      JsonField("byMaterial", List([
        for (item in mass.byMaterial) Object(JsonObject.of([
          JsonField("materialId", Text(item.materialId)),
          JsonField("materialName", Text(item.materialName)),
          JsonField("totalMassKg", numJson(item.totalMassKg)),
          JsonField("occurrenceCount", Integer(Int64.ofInt(item.occurrenceCount)))
        ]))
      ]))
    ]));
  }

  function applyTransientParams(baseSource:String, paramsJson:String):Result<String, String> {
    final parsed = try Json.parse(paramsJson).mapErr(e -> 'Invalid paramsJson: $e');
    final rootObj = switch parsed {
      case Object(o): o;
      default: return Err("paramsJson must be a JSON object");
    };
    var source = baseSource;

    final asmField = rootObj.field("assembly");
    if (asmField != null) {
      if (asmField is Object(asmObj)) {
        final curEval = try ComponentAssembly.open(source, registry);
        final updates = Map<String, Value>();
        for (f in asmObj) {
          final param = curEval.param(f.name);
          if (param == null) return Err('Unknown assembly parameter "${f.name}"');
          final rawText = jsonValueToRawText(f.value);
          final parsedVal = try parseValueMatchingExisting(rawText, param.value);
          updates.set(f.name, parsedVal);
        }
        source = try ComponentAssembly.applyParams(source, updates);
      }
    }

    final occsField = rootObj.field("occurrences");
    if (occsField != null) {
      if (occsField is Object(occsObj)) {
        for (occField in occsObj) {
          if (occField.value is Object(paramObj)) {
            for (pField in paramObj) {
              final curEval = try ComponentAssembly.open(source, registry);
              final paramState = try ComponentAssembly.inspectParam(curEval, occField.name, pField.name);
              final rawText = jsonValueToRawText(pField.value);
              final parsedVal = try parseInputValue(rawText, paramState.spec.type, paramState.value,
                paramState.control.hints.choices);
              source = try ComponentAssembly.setInput(source, occField.name, pField.name, parsedVal);
            }
          }
        }
      }
    }

    return Ok(source);
  }

  static function jsonValueToRawText(v:JsonValue):String {
    return switch v {
      case Text(s): s;
      case Number(n): '$n';
      case Integer(i): '$i';
      case Bool(b): b ? "true" : "false";
      default: "";
    };
  }

  static function projectVariantListJson(entry:MachineCatalogEntry):Array<JsonValue> {
    final out:Array<JsonValue> = [
      Object(JsonObject.of([
        JsonField("id", Text("assembly")),
        JsonField("label", Text("Bare Assembly")),
        JsonField("summary", Text("Machine assembly without a process job overlay.")),
        JsonField("hasJob", Bool(false)),
        JsonField("jobKind", Null),
        JsonField("jobPath", Null)
      ]))
    ];
    for (v in entry.variants) {
      out.push(Object(JsonObject.of([
        JsonField("id", Text(v.id)),
        JsonField("label", Text(v.label)),
        JsonField("summary", Text(v.summary)),
        JsonField("hasJob", Bool(v.jobPath != null)),
        JsonField("jobKind", v.jobKind == null ? Null : Text(v.jobKind)),
        JsonField("jobPath", v.jobPath == null ? Null : Text(v.jobPath))
      ])));
    }
    return out;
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
      JsonField("name", Text(p.name)),
      JsonField("id", p.id == null ? Null : Text(p.id)),
      JsonField("type", Text(typeStr)),
      JsonField("dimension", Text(dimStr)),
      JsonField("unit", Text(unitStr)),
      JsonField("value", valJson),
      JsonField("exported", Bool(p.exported)),
      JsonField("formula", Bool(p.formula)),
      JsonField("expression", p.expression == null ? Null : Text(p.expression))
    ]));
  }

  static function paramStateJson(state:AssemblyParameterState):JsonValue {
    final dim = dimensionFromType(state.spec.type, state.value);
    final unit = state.spec.unit ?? (if (dim != "") QuantityUnits.displayUnit(dim) else "");
    final sourceInfo:{kind:String, inheritedFrom:Null<String>} = switch state.source {
      case SchemaDefault: {kind: "default", inheritedFrom: null};
      case Authored: {kind: "authored", inheritedFrom: null};
      case Inherited(defId): {kind: "inherited", inheritedFrom: defId};
    };

    return Object(JsonObject.of([
      JsonField("name", Text(state.spec.name)),
      JsonField("type", Text(state.spec.type)),
      JsonField("dimension", Text(dim)),
      JsonField("unit", Text(unit)),
      JsonField("min", state.control.hints.minimum == null ? Null : numJson(state.control.hints.minimum)),
      JsonField("max", state.control.hints.maximum == null ? Null : numJson(state.control.hints.maximum)),
      JsonField("choices", List([for (c in state.control.hints.choices) Text(c)])),
      JsonField("value", valueToJson(state.value)),
      JsonField("source", Text(sourceInfo.kind)),
      JsonField("inheritedFrom", sourceInfo.inheritedFrom == null ? Null : Text(sourceInfo.inheritedFrom)),
      JsonField("formula", Bool(state.formula)),
      JsonField("expression", state.expression == null ? Null : Text(state.expression)),
      JsonField("canReset", Bool(state.canReset)),
      JsonField("visible", Bool(state.control.visible)),
      JsonField("enabled", Bool(state.control.enabled)),
      JsonField("description", Text(state.spec.description))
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
            JsonField("kind", Text('${f.kind}')),
            JsonField("target", Text(f.target)),
            JsonField("componentId", f.componentId == null ? Null : Text(f.componentId)),
            JsonField("message", Text(f.message))
          ])));
        }
        final totalOccs = evaluated.resolved.length;
        final driftedTargets = Map<String, Bool>();
        final brokenTargets = Map<String, Bool>();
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
        final status = if (v.clean) "pinned" else if (brokenCount > 0) "broken" else "drifted";
        Object(JsonObject.of([
          JsonField("clean", Bool(v.clean)),
          JsonField("status", Text(status)),
          JsonField("totalCount", Integer(Int64.ofInt(totalOccs))),
          JsonField("pinnedCount", Integer(Int64.ofInt(pinnedCount))),
          JsonField("driftedCount", Integer(Int64.ofInt(driftedCount))),
          JsonField("brokenCount", Integer(Int64.ofInt(brokenCount))),
          JsonField("findings", List(findingItems))
        ]));
      case Err(err):
        Object(JsonObject.of([
          JsonField("clean", Bool(false)),
          JsonField("status", Text("broken")),
          JsonField("totalCount", Integer(Int64.ofInt(evaluated.resolved.length))),
          JsonField("pinnedCount", Integer(Int64.ofInt(0))),
          JsonField("driftedCount", Integer(Int64.ofInt(0))),
          JsonField("brokenCount", Integer(Int64.ofInt(1))),
          JsonField("findings", List([
            Object(JsonObject.of([
              JsonField("kind", Text("ParseError")),
              JsonField("target", Text("materia.lock.hxon")),
              JsonField("componentId", Null),
              JsonField("message", Text(err))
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
        JsonField("severity", Text(d.severity == Error ? "error" : "warning")),
        JsonField("code", Text(d.code)),
        JsonField("id", Text(d.id)),
        JsonField("message", Text(d.message))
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
    final cursor = TextCursor(specType);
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
    final kept = Map<String, Float>();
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
      JsonField("ok", Bool(false)),
      JsonField("error", Text(message))
    ]));
  }

  static function fieldErrorJson(message:String, target:String, field:String,
      ?diagnostics:Array<JsonValue>):JsonValue {
    final fields:Array<JsonField> = [
      JsonField("ok", Bool(false)),
      JsonField("error", Text(message)),
      JsonField("target", Text(target)),
      JsonField("field", Text(field))
    ];
    if (diagnostics != null) fields.push(JsonField("diagnostics", List(diagnostics)));
    return Object(JsonObject.of(fields));
  }

  static function numJson(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }

  function collectFlexibleJointsJson(session:MachineSession, evaluated:EvaluatedAssembly):Array<JsonValue> {
    final out:Array<JsonValue> = [];
    for (occ in evaluated.resolved) {
      if (!occ.flexible || occ.sourceKind != Assembly || occ.isPatternInstance) continue;
      final subEntry = session.entry.subAssemblies.find(s -> s.id == occ.componentId);
      if (subEntry == null) continue;
      final subEval = switch ComponentAssembly.open(subEntry.source, registry) {
        case Ok(ev): ev;
        case Err(_): continue;
      };
      final activeOverrides = session.subAssemblyJointOverrides.get(occ.id);
      for (mate in subEval.mates) {
        if (!mate.isKinematic()) continue;
        final innerKey = mateKey(mate);
        final kindLower = mate.kind.trim().toLowerCase();
        final unit = kindLower == "prismatic" ? "mm" : "deg";
        final overridden = activeOverrides?.get(innerKey) ?? occ.jointOverrides.get(innerKey);
        final currentVal = overridden ?? mate.value;
        out.push(Object(JsonObject.of([
          JsonField("key", Text('${occ.id}::$innerKey')),
          JsonField("occurrenceId", Text(occ.id)),
          JsonField("innerKey", Text(innerKey)),
          JsonField("label", Text('${occ.label}: ${mate.label}')),
          JsonField("kind", Text(kindLower)),
          JsonField("source", Text("flexible")),
          JsonField("unit", Text(unit)),
          JsonField("min", mate.min == null ? Null : numJson(mate.min)),
          JsonField("max", mate.max == null ? Null : numJson(mate.max)),
          JsonField("home", numJson(mate.home)),
          JsonField("value", numJson(currentVal)),
          JsonField("axis", Text(mate.axis)),
          JsonField("from", Text('${occ.id}/${mate.from}')),
          JsonField("to", Text('${occ.id}/${mate.to}'))
        ])));
      }
    }
    return out;
  }
}
