package projectkit.authoring;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentContract.ParameterSource;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import componentkit.TypeFamily;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.json.Json;
import std.schema.Schema;
import std.text.Format;
import std.text.StringBuilder;

/** One authored `set` or `host` assignment preserved with its original expression text. */
struct AuthoredAssignment {
  public final name:String;
  public final value:Value;
  public final expression:String;
  public final formula:Bool;
  public final offset:Int;
}

/** One `use` declaration binding a local alias to a component ID and optional version/digest pin. */
class AssemblyUse {
  public final alias:String;
  public final componentId:String;
  public final version:Null<String>;
  public final sha256:Null<String>;
  public final descriptor:Null<ComponentDescriptor>;
  public final offset:Int;

  public function new(alias:String, componentId:String, version:Null<String>, sha256:Null<String>,
      descriptor:Null<ComponentDescriptor>, offset:Int) {
    this.alias = alias;
    this.componentId = componentId;
    this.version = version;
    this.sha256 = sha256;
    this.descriptor = descriptor;
    this.offset = offset;
  }
}

/** One assembly-level `param` declaration, optionally exported when the assembly is reused as a component. */
class AssemblyParam {
  public final name:String;
  public final value:Null<Value>;
  public final exported:Bool;
  public final formula:Bool;
  public final expression:Null<String>;
  public final offset:Int;

  public function new(name:String, value:Null<Value>, exported:Bool, formula:Bool, expression:Null<String>,
      offset:Int) {
    this.name = name;
    this.value = value;
    this.exported = exported;
    this.formula = formula;
    this.expression = expression;
    this.offset = offset;
  }
}

/** One reusable `variant` preset targeting a `use` alias. */
class AssemblyVariant {
  public final id:String;
  public final label:String;
  public final alias:String;
  public final authoredInputs:Map<String, AuthoredAssignment>;
  public final offset:Int;

  public function new(id:String, label:String, alias:String, authoredInputs:Map<String, AuthoredAssignment>,
      offset:Int) {
    this.id = id;
    this.label = label;
    this.alias = alias;
    this.authoredInputs = authoredInputs;
    this.offset = offset;
  }
}

/** One placed occurrence whose `use` package resolved against the scoped ComponentRegistry. */
class ResolvedOccurrence {
  public final id:String;
  public final label:String;
  public final alias:String;
  public final componentId:String;
  public final version:String;
  public final sourceKind:ComponentSourceKind;
  public final variantId:Null<String>;
  public final pose:BlueprintPose;
  public final descriptor:ComponentDescriptor;
  public final authoredInputs:Map<String, AuthoredAssignment>;
  public final resolvedInputs:Map<String, Value>;
  public final hostInputs:Map<String, AuthoredAssignment>;
  public final resolvedHost:Map<String, Value>;
  public final interfaceState:InterfaceState;
  public final blueprint:Null<Blueprint>;
  public final hash:Null<String>;
  public final diagnostics:ReadonlyArray<ComponentDiagnostic>;

  public function new(id:String, label:String, alias:String, componentId:String, version:String,
      sourceKind:ComponentSourceKind, variantId:Null<String>, pose:BlueprintPose, descriptor:ComponentDescriptor,
      authoredInputs:Map<String, AuthoredAssignment>, resolvedInputs:Map<String, Value>,
      hostInputs:Map<String, AuthoredAssignment>, resolvedHost:Map<String, Value>, interfaceState:InterfaceState,
      blueprint:Null<Blueprint>, hash:Null<String>, diagnostics:Array<ComponentDiagnostic>) {
    this.id = id;
    this.label = label;
    this.alias = alias;
    this.componentId = componentId;
    this.version = version;
    this.sourceKind = sourceKind;
    this.variantId = variantId;
    this.pose = pose;
    this.descriptor = descriptor;
    this.authoredInputs = authoredInputs;
    this.resolvedInputs = resolvedInputs;
    this.hostInputs = hostInputs;
    this.resolvedHost = resolvedHost;
    this.interfaceState = interfaceState;
    this.blueprint = blueprint;
    this.hash = hash;
    this.diagnostics = diagnostics;
  }

  internal function withPose(nextPose:BlueprintPose):ResolvedOccurrence {
    return new ResolvedOccurrence(id, label, alias, componentId, version, sourceKind, variantId, nextPose, descriptor,
      authoredInputs, resolvedInputs, hostInputs, resolvedHost, interfaceState, blueprint, hash,
      [for (d in diagnostics) d]);
  }
}

/** One placed occurrence whose package is missing or unresolved, preserved intact for editing and retry. */
class UnresolvedOccurrence {
  public final id:String;
  public final label:String;
  public final alias:String;
  public final componentId:Null<String>;
  public final version:Null<String>;
  public final variantId:Null<String>;
  public final pose:BlueprintPose;
  public final authoredInputs:Map<String, AuthoredAssignment>;
  public final hostInputs:Map<String, AuthoredAssignment>;
  public final diagnostic:ComponentDiagnostic;

  public function new(id:String, label:String, alias:String, componentId:Null<String>, version:Null<String>,
      variantId:Null<String>, pose:BlueprintPose, authoredInputs:Map<String, AuthoredAssignment>,
      hostInputs:Map<String, AuthoredAssignment>, diagnostic:ComponentDiagnostic) {
    this.id = id;
    this.label = label;
    this.alias = alias;
    this.componentId = componentId;
    this.version = version;
    this.variantId = variantId;
    this.pose = pose;
    this.authoredInputs = authoredInputs;
    this.hostInputs = hostInputs;
    this.diagnostic = diagnostic;
  }
}

/** One port-to-port mate connecting two occurrences (fixed or kinematic joint). */
struct AssemblyMate {
  public final id:Null<String>;
  public final label:String;
  public final from:String;
  public final to:String;
  public final kind:String;
  public final offset:Int;
  public final axis:String = "z";
  public final axisX:Float = 0.0;
  public final axisY:Float = 0.0;
  public final axisZ:Float = 1.0;
  public final min:Null<Float> = null;
  public final max:Null<Float> = null;
  public final value:Float = 0.0;
  public final home:Float = 0.0;

  public function isKinematic():Bool {
    final k = kind.trim().toLowerCase();
    return k == "prismatic" || k == "revolute" || k == "continuous";
  }

  public function hasLimits():Bool
    return min != null && max != null && Math.isFinite(min) && Math.isFinite(max) && max >= min;

  public function axisVector():Array<Float> return [axisX, axisY, axisZ];

  internal function withValue(nextValue:Float):AssemblyMate {
    return new AssemblyMate(id, label, from, to, kind, offset, axis, axisX, axisY, axisZ, min, max, nextValue, home);
  }
}

/** One service connection (hose, cable, pneumatic line, signal bus) routed between two occurrence ports. */
struct AssemblyConnection {
  public final id:Null<String>;
  public final label:String;
  public final kind:String;
  public final from:String;
  public final to:String;
  public final spec:Null<String>;
  public final length:Null<Float>;
  public final offset:Int;
}

/** One parts-list-only item with no 3D geometry (e.g. wire spool, contact tips, shielding gas). */
struct AssemblyBomItem {
  public final id:Null<String>;
  public final description:String;
  public final partNumber:String;
  public final quantity:Float;
  public final unit:String;
  public final category:String;
  public final manufacturer:Null<String>;
  public final forOccurrence:Null<String>;
  public final offset:Int;
}

/** One aggregated line in the unified bill of materials (components + assembly-level bomItems). */
struct BomLine {
  public final partNumber:String;
  public final description:String;
  public final quantity:Float;
  public final unit:String;
  public final category:String;
  public final manufacturer:Null<String>;
  public final sources:ReadonlyArray<String>;
}

/** One child port promoted onto the assembly boundary so the assembly can be placed as a component. */
struct AssemblyPromotedPort {
  public final name:String;
  public final target:String;
  public final resolved:Null<BlueprintPort>;
  public final offset:Int;
}

/** Uniform inspector state for a single parameter on any component occurrence or variant. */
struct AssemblyParameterState {
  public final spec:InputSpec;
  public final value:Value;
  public final source:ParameterSource;
  public final formula:Bool;
  public final expression:Null<String>;
  public final canReset:Bool;
  public final control:FieldControl;
}

/** Optional placement, identity, variant and initial assignments for `ComponentAssembly.insertComponent`. */
class InsertComponentOptions {
  public final id:Null<String>;
  public final alias:Null<String>;
  public final version:Null<String>;
  public final sha256:Null<String>;
  public final variantId:Null<String>;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final yaw:Float;
  public final pitch:Float;
  public final roll:Float;
  public final inputs:Null<Map<String, Value>>;
  public final host:Null<Map<String, Value>>;

  public function new(?id:String, ?alias:String, ?version:String, ?sha256:String, ?variantId:String,
      x:Float = 0.0, y:Float = 0.0, z:Float = 0.0, yaw:Float = 0.0, pitch:Float = 0.0, roll:Float = 0.0,
      ?inputs:Map<String, Value>, ?host:Map<String, Value>) {
    this.id = id;
    this.alias = alias;
    this.version = version;
    this.sha256 = sha256;
    this.variantId = variantId;
    this.x = x;
    this.y = y;
    this.z = z;
    this.yaw = yaw;
    this.pitch = pitch;
    this.roll = roll;
    this.inputs = inputs;
    this.host = host;
  }
}

/** Pure-data evaluated view of a fixed-grammar HXON assembly against a scoped ComponentRegistry. */
class EvaluatedAssembly {
  public final name:String;
  public final lengthUnit:String;
  public final source:String;
  public final document:Document;
  public final uses:ReadonlyArray<AssemblyUse>;
  public final params:ReadonlyArray<AssemblyParam>;
  public final variants:ReadonlyArray<AssemblyVariant>;
  public final resolved:ReadonlyArray<ResolvedOccurrence>;
  public final unresolved:ReadonlyArray<UnresolvedOccurrence>;
  public final mates:ReadonlyArray<AssemblyMate>;
  public final connections:ReadonlyArray<AssemblyConnection>;
  public final bomItems:ReadonlyArray<AssemblyBomItem>;
  public final ports:ReadonlyArray<AssemblyPromotedPort>;
  public final diagnostics:ReadonlyArray<ComponentDiagnostic>;

  final usesByAlias:Map<String, AssemblyUse>;
  final paramsByName:Map<String, AssemblyParam>;
  final variantsById:Map<String, AssemblyVariant>;
  final resolvedById:Map<String, ResolvedOccurrence>;
  final unresolvedById:Map<String, UnresolvedOccurrence>;
  final restPosesById:Map<String, BlueprintPose>;

  internal function new(name:String, lengthUnit:String, source:String, document:Document, uses:Array<AssemblyUse>,
      params:Array<AssemblyParam>, variants:Array<AssemblyVariant>, resolved:Array<ResolvedOccurrence>,
      unresolved:Array<UnresolvedOccurrence>, mates:Array<AssemblyMate>, connections:Array<AssemblyConnection>,
      bomItems:Array<AssemblyBomItem>, ports:Array<AssemblyPromotedPort>, diagnostics:Array<ComponentDiagnostic>,
      ?restPoses:Map<String, BlueprintPose>) {
    this.name = name;
    this.lengthUnit = lengthUnit;
    this.source = source;
    this.document = document;
    this.uses = uses;
    this.params = params;
    this.variants = variants;
    this.resolved = resolved;
    this.unresolved = unresolved;
    this.mates = mates;
    this.connections = connections;
    this.bomItems = bomItems;
    this.ports = ports;
    this.diagnostics = diagnostics;
    usesByAlias = new Map();
    for (u in uses) if (!usesByAlias.exists(u.alias)) usesByAlias.set(u.alias, u);
    paramsByName = new Map();
    for (p in params) if (!paramsByName.exists(p.name)) paramsByName.set(p.name, p);
    variantsById = new Map();
    for (v in variants) if (!variantsById.exists(v.id)) variantsById.set(v.id, v);
    resolvedById = new Map();
    for (r in resolved) if (!resolvedById.exists(r.id)) resolvedById.set(r.id, r);
    unresolvedById = new Map();
    for (u in unresolved) if (!unresolvedById.exists(u.id)) unresolvedById.set(u.id, u);
    restPosesById = new Map();
    if (restPoses != null) {
      for (k => p in restPoses) restPosesById.set(k, p);
    } else {
      for (r in resolved) restPosesById.set(r.id, r.pose);
    }
  }

  public function useByAlias(alias:String):Null<AssemblyUse> return usesByAlias.get(alias);

  public function param(name:String):Null<AssemblyParam> return paramsByName.get(name);

  public function variant(id:String):Null<AssemblyVariant> return variantsById.get(id);

  public function occurrence(id:String):Null<ResolvedOccurrence> return resolvedById.get(id);

  public function unresolvedOccurrence(id:String):Null<UnresolvedOccurrence> return unresolvedById.get(id);

  public function blueprint(id:String):Null<Blueprint> return resolvedById.get(id)?.blueprint;

  public function hash(id:String):Null<String> return resolvedById.get(id)?.hash;

  public function hasErrors():Bool {
    for (d in diagnostics) if (d.severity == Error) return true;
    return false;
  }

  /**
   * Aggregate purchasing lines uniformly from BOTH resolved components' `"machinekit.purchasing"` /
   * `"supplykit.item"` facets AND assembly-level `bomItem` blocks, grouping identical part numbers
   * and summing their quantities.
   */
  public function billOfMaterials():Array<BomLine> {
    final byPartNumber = new Map<String, {
      partNumber:String,
      description:String,
      quantity:Float,
      unit:String,
      category:String,
      manufacturer:Null<String>,
      sources:Array<String>
    }>();
    final orderedKeys:Array<String> = [];

    function addLine(partNumber:String, description:String, quantity:Float, unit:String, category:String,
        manufacturer:Null<String>, sourceTag:String):Void {
      final pn = partNumber.trim();
      if (pn == "" || !Math.isFinite(quantity) || quantity <= 0.0) return;
      final existing = byPartNumber.get(pn);
      if (existing != null) {
        existing.sources.push(sourceTag);
        final desc = existing.description == "" && description.trim() != "" ? description.trim() : existing.description;
        final mfg = existing.manufacturer == null && manufacturer != null && manufacturer.trim() != ""
          ? manufacturer.trim() : existing.manufacturer;
        byPartNumber.set(pn, {
          partNumber: existing.partNumber,
          description: desc,
          quantity: Math.round((existing.quantity + quantity) * 1e6) / 1e6,
          unit: existing.unit,
          category: existing.category,
          manufacturer: mfg,
          sources: existing.sources
        });
      } else {
        orderedKeys.push(pn);
        final cleanMfg = (manufacturer != null && manufacturer.trim() != "") ? manufacturer.trim() : null;
        byPartNumber.set(pn, {
          partNumber: pn,
          description: description.trim() != "" ? description.trim() : pn,
          quantity: Math.round(quantity * 1e6) / 1e6,
          unit: unit.trim() != "" ? unit.trim() : "ea",
          category: category.trim() != "" ? category.trim() : "component",
          manufacturer: cleanMfg,
          sources: [sourceTag]
        });
      }
    }

    for (occ in resolved) {
      final bp = occ.blueprint;
      if (bp == null) continue;
      for (facet in bp.facets) {
        if (facet.kind != "machinekit.purchasing" && facet.kind != "supplykit.item") continue;
        final pn = facetString(facet, "partNumber") ?? facetString(facet, "sku");
        if (pn == null || pn.trim() == "") continue;
        final desc = facetString(facet, "description") ?? (occ.label.trim() != "" ? occ.label : occ.descriptor.label);
        final qty = facetFloat(facet, "quantity") ?? 1.0;
        final unit = facetString(facet, "unit") ?? "ea";
        final cat = facetString(facet, "category") ?? facetString(facet, "policy") ?? "component";
        final mfg = facetString(facet, "manufacturer");
        addLine(pn, desc, qty, unit, cat, mfg, occ.id);
      }
    }

    for (item in bomItems) {
      final tag = item.id != null ? item.id : item.description;
      addLine(item.partNumber, item.description, item.quantity, item.unit, item.category, item.manufacturer, tag);
    }

    final lines:Array<BomLine> = [];
    for (pn in orderedKeys) {
      final e = byPartNumber.get(pn);
      if (e != null) {
        lines.push(new BomLine(e.partNumber, e.description, e.quantity, e.unit, e.category, e.manufacturer, e.sources));
      }
    }
    return lines;
  }

  static function facetString(facet:BlueprintFacet, key:String):Null<String> {
    return switch facet.fields.get(key) {
      case Text(s) if (s.trim() != ""): s.trim();
      default: null;
    };
  }

  static function facetFloat(facet:BlueprintFacet, key:String):Null<Float> {
    return switch facet.fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  /**
   * Build structured facets rolling up child purchasing/BOM lines, assembly-level `bomItem`s,
   * and `connection` declarations so parent assemblies automatically roll up BOMs and services.
   */
  public function rollupFacets():Array<BlueprintFacet> {
    final out:Array<BlueprintFacet> = [];
    for (line in billOfMaterials()) {
      final fields = new Map<String, Value>();
      fields.set("partNumber", Text(line.partNumber));
      fields.set("description", Text(line.description));
      fields.set("quantity", Number(line.quantity, ""));
      fields.set("unit", Text(line.unit));
      fields.set("category", Text(line.category));
      if (line.manufacturer != null) fields.set("manufacturer", Text(line.manufacturer));
      out.push(new BlueprintFacet("machinekit.purchasing", fields));
    }
    for (conn in connections) {
      final fields = new Map<String, Value>();
      if (conn.id != null) fields.set("id", Text(conn.id));
      fields.set("label", Text(conn.label));
      fields.set("kind", Text(conn.kind));
      fields.set("from", Text(conn.from));
      fields.set("to", Text(conn.to));
      if (conn.spec != null) fields.set("spec", Text(conn.spec));
      if (conn.length != null) fields.set("length", Number(conn.length, "length"));
      out.push(new BlueprintFacet("assembly.connection", fields));
    }
    for (item in bomItems) {
      final fields = new Map<String, Value>();
      if (item.id != null) fields.set("id", Text(item.id));
      fields.set("description", Text(item.description));
      fields.set("partNumber", Text(item.partNumber));
      fields.set("quantity", Number(item.quantity, ""));
      fields.set("unit", Text(item.unit));
      fields.set("category", Text(item.category));
      if (item.manufacturer != null) fields.set("manufacturer", Text(item.manufacturer));
      if (item.forOccurrence != null) fields.set("forOccurrence", Text(item.forOccurrence));
      out.push(new BlueprintFacet("assembly.bomItem", fields));
    }
    return out;
  }

  /** Project this evaluated assembly as a pure-data SubAssembly Blueprint with promoted ports and rolled-up BOM facets. */
  public function toBlueprint(componentId:String, version:String,
      ?facets:Array<BlueprintFacet>):Blueprint {
    final children:Array<BlueprintChild> = [];
    for (occ in resolved) {
      children.push(new BlueprintChild(occ.id, occ.componentId, occ.version, occ.resolvedInputs, occ.pose));
    }
    final promoted:Array<BlueprintPort> = [];
    for (p in ports) {
      if (p.resolved != null) promoted.push(p.resolved);
    }
    final combinedFacets = rollupFacets();
    if (facets != null) for (f in facets) combinedFacets.push(f);
    return new Blueprint(componentId, version, SubAssembly(children), promoted, combinedFacets, diagnostics);
  }

  /**
   * Evaluate a new pure-data `EvaluatedAssembly` with kinematic joint coordinates overridden by `overrides`
   * (keyed by mate `#id`, target occurrence `toInstance`, or mate label), starting from authored rest poses
   * and propagating forward-kinematics transforms through all downstream occurrences and promoted ports.
   */
  public function withJointValues(overrides:Map<String, Float>,
      registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    _ = registry;
    final matchedOverride = new Map<String, Bool>();
    for (key => val in overrides) {
      if (!Math.isFinite(val)) return Err('Joint override "$key" must be a finite number');
    }

    final nextMates:Array<AssemblyMate> = [];
    final nextDiagnostics:Array<ComponentDiagnostic> = [
      for (d in diagnostics) if (d.code != "assembly.mateValueOutOfRange") d
    ];

    for (mate in mates) {
      final toOcc = ComponentAssembly.occurrenceIdFromPortRef(mate.to);
      var overridden:Null<Float> = null;
      var usedKey:Null<String> = null;
      if (mate.id != null && overrides.exists(mate.id)) {
        overridden = overrides.get(mate.id);
        usedKey = mate.id;
      } else if (toOcc != null && overrides.exists(toOcc)) {
        overridden = overrides.get(toOcc);
        usedKey = toOcc;
      } else if (mate.label.trim() != "" && overrides.exists(mate.label)) {
        overridden = overrides.get(mate.label);
        usedKey = mate.label;
      }

      if (usedKey != null && overridden != null) {
        if (!mate.isKinematic()) {
          return Err('Mate "$usedKey" is not kinematic (kind="${mate.kind}")');
        }
        matchedOverride.set(usedKey, true);
      }

      final updated = overridden != null ? mate.withValue(overridden) : mate;
      if (updated.isKinematic()) {
        final ownerId = updated.id ?? (updated.label.trim() != "" ? updated.label : updated.to);
        if ((updated.min != null && updated.value < updated.min - 1e-9)
          || (updated.max != null && updated.value > updated.max + 1e-9)) {
          final loStr = updated.min != null ? '${updated.min}' : "-inf";
          final hiStr = updated.max != null ? '${updated.max}' : "+inf";
          nextDiagnostics.push(new ComponentDiagnostic("assembly.mateValueOutOfRange", ownerId,
            'Mate "$ownerId" value (${updated.value}) is outside limits [$loStr, $hiStr]', Error, updated.offset));
        }
      }
      nextMates.push(updated);
    }

    for (key in overrides.keys()) {
      if (!matchedOverride.exists(key)) return Err('Unknown kinematic mate "$key"');
    }

    final nextPoses = ComponentAssembly.applyKinematicMates(resolved, nextMates, restPosesById);
    final nextResolved:Array<ResolvedOccurrence> = [];
    final nextResolvedById = new Map<String, ResolvedOccurrence>();
    for (occ in resolved) {
      final pose = nextPoses.get(occ.id) ?? occ.pose;
      final shifted = occ.withPose(pose);
      nextResolved.push(shifted);
      nextResolvedById.set(shifted.id, shifted);
    }

    final portDiagnostics:Array<ComponentDiagnostic> = [];
    final nextPorts:Array<AssemblyPromotedPort> = [];
    for (p in ports) {
      final resolvedPort = ComponentAssembly.resolvePromotedPortFor(p.name, p.target, p.offset, nextResolvedById,
        unresolvedById, portDiagnostics);
      nextPorts.push(new AssemblyPromotedPort(p.name, p.target, resolvedPort, p.offset));
    }

    return Ok(new EvaluatedAssembly(name, lengthUnit, source, document, [for (u in uses) u], [for (p in params) p],
      [for (v in variants) v], nextResolved, [for (u in unresolved) u], nextMates, [for (c in connections) c],
      [for (b in bomItems) b], nextPorts, nextDiagnostics, restPosesById));
  }

  /** Losslessly add a `component` occurrence referencing an existing `use` alias. */
  public function addComponent(id:String, alias:String, ?variantName:String, ?inputs:Map<String, Value>,
      ?label:String, x:Float = 0.0, y:Float = 0.0, z:Float = 0.0, yaw:Float = 0.0, pitch:Float = 0.0,
      roll:Float = 0.0, ?host:Map<String, Value>):Result<String, String> {
    return ComponentAssembly.addComponent(source, id, alias, variantName, inputs, label, x, y, z, yaw, pitch, roll,
      host);
  }

  /**
   * Losslessly remove component `#id`. When `pruneReferences` is true (default), also removes mates,
   * connections, promoted ports, and occurrence-scoped `bomItem`s referencing `#id` in one transaction.
   */
  public function removeComponent(id:String, pruneReferences:Bool = true):Result<String, String> {
    return ComponentAssembly.removeComponent(source, id, pruneReferences);
  }

  /** Losslessly update the pose fields (`x`, `y`, `z`, and optional rotation) of component `#occurrenceId`. */
  public function setPose(occurrenceId:String, x:Float, y:Float, z:Float, ?yaw:Float, ?pitch:Float,
      ?roll:Float):Result<String, String> {
    return ComponentAssembly.setPose(source, occurrenceId, x, y, z, yaw, pitch, roll);
  }

  /** Losslessly add a `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort`. */
  public function addMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String = "fixed", ?label:String, ?id:String):Result<String, String> {
    return ComponentAssembly.addMate(source, fromInstance, fromPort, toInstance, toPort, kind, label, id)
      .map(result -> result.source);
  }

  /** Losslessly remove the `mate` block at 0-based `index`. */
  public function removeMate(index:Int):Result<String, String> {
    return ComponentAssembly.removeMate(source, index);
  }

  /** Losslessly remove a `mate` block by its `#id`. */
  public function removeMateById(id:String):Result<String, String> {
    return ComponentAssembly.removeMateById(source, id);
  }

  /** Losslessly remove the first `mate` block matching `(fromInstance.fromPort, toInstance.toPort)`. */
  public function removeMateByEndpoints(fromInstance:String, fromPort:String, toInstance:String,
      toPort:String):Result<String, String> {
    return ComponentAssembly.removeMateByEndpoints(source, fromInstance, fromPort, toInstance, toPort);
  }

  /** Losslessly add a `connection` block routing a service between two occurrence ports. */
  public function addConnection(id:String, fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String, ?length:String, ?spec:String, ?label:String):Result<String, String> {
    return ComponentAssembly.addConnectionBetween(source, id, fromInstance, fromPort, toInstance, toPort, kind,
      length, spec, label).map(result -> result.source);
  }

  /** Losslessly remove the `connection` block with `#id` (or matching label). */
  public function removeConnection(id:String):Result<String, String> {
    return ComponentAssembly.removeConnection(source, id);
  }

  /** Losslessly add a parts-list-only `bomItem` block (`sku` stored as `partNumber`). */
  public function addBomItem(id:String, sku:String, qty:Float, unit:String = "ea", ?description:String,
      category:String = "consumable", ?manufacturer:String, ?forOccurrence:String):Result<String, String> {
    return ComponentAssembly.addBomItem(source, description ?? sku, sku, qty, unit, category, manufacturer,
      forOccurrence, id).map(result -> result.source);
  }

  /** Losslessly remove the `bomItem` block with `#id` (or matching label). */
  public function removeBomItem(id:String):Result<String, String> {
    return ComponentAssembly.removeBomItem(source, id);
  }
}

/**
 * Pure-data evaluator, uniform inspector, and source-preserving editor for the fixed ADR-006
 * HXON assembly grammar (`assembly.schema.hxon`). Has zero native CAD and zero MachineKit dependency.
 */
class ComponentAssembly {
  static inline final MAX_SUBASSEMBLY_DEPTH = 16;
  @:processWide("recursion stack for sub-assembly cycle detection during single-threaded evaluation, popped via defer before returning")
  static final activeSubAssemblies:Array<String> = [];

  static final parsedSchema = switch Schema.parse(Embed.text("../assembly.schema.hxon")) {
    case Ok(s): s;
    case Err(error): throw new Exception('Invalid assembly.schema.hxon: $error');
  };

  public static function schema():Schema return parsedSchema;

  /** Standard physical units supported in assembly expressions (canonical base units: mm, deg, W, Nm, ...). */
  public static function context():Context {
    final ctx = new Context();
    // Length (canonical: mm)
    ctx.units.set("mm", {factor: 1.0, dimension: "length"});
    ctx.units.set("cm", {factor: 10.0, dimension: "length"});
    ctx.units.set("m", {factor: 1000.0, dimension: "length"});
    ctx.units.set("in", {factor: 25.4, dimension: "length"});
    ctx.units.set("ft", {factor: 304.8, dimension: "length"});
    // Angle (canonical: deg)
    ctx.units.set("deg", {factor: 1.0, dimension: "angle"});
    ctx.units.set("rad", {factor: 180.0 / Math.PI, dimension: "angle"});
    // Power (canonical: W)
    ctx.units.set("W", {factor: 1.0, dimension: "power"});
    ctx.units.set("kW", {factor: 1000.0, dimension: "power"});
    ctx.units.set("mW", {factor: 0.001, dimension: "power"});
    // Torque (canonical: Nm)
    ctx.units.set("Nm", {factor: 1.0, dimension: "torque"});
    ctx.units.set("mNm", {factor: 0.001, dimension: "torque"});
    ctx.units.set("Nmm", {factor: 0.001, dimension: "torque"});
    // Force (canonical: N)
    ctx.units.set("N", {factor: 1.0, dimension: "force"});
    ctx.units.set("kN", {factor: 1000.0, dimension: "force"});
    // Mass (canonical: kg)
    ctx.units.set("kg", {factor: 1.0, dimension: "mass"});
    ctx.units.set("g", {factor: 0.001, dimension: "mass"});
    // Time (canonical: s)
    ctx.units.set("s", {factor: 1.0, dimension: "time"});
    ctx.units.set("ms", {factor: 0.001, dimension: "time"});
    ctx.units.set("min", {factor: 60.0, dimension: "time"});
    // Electrical / rotational
    ctx.units.set("V", {factor: 1.0, dimension: "voltage"});
    ctx.units.set("mV", {factor: 0.001, dimension: "voltage"});
    ctx.units.set("A", {factor: 1.0, dimension: "current"});
    ctx.units.set("mA", {factor: 0.001, dimension: "current"});
    ctx.units.set("Hz", {factor: 1.0, dimension: "frequency"});
    ctx.units.set("kHz", {factor: 1000.0, dimension: "frequency"});
    ctx.units.set("rpm", {factor: 1.0, dimension: "angular_velocity"});
    return ctx;
  }

  /** Canonical suffix (factor = 1.0) for encoding a quantity dimension back to HXON source. */
  public static function canonicalUnit(dimension:String):Null<String> {
    return switch dimension {
      case "length": "mm";
      case "angle": "deg";
      case "power": "W";
      case "torque": "Nm";
      case "force": "N";
      case "mass": "kg";
      case "time": "s";
      case "voltage": "V";
      case "current": "A";
      case "frequency": "Hz";
      case "angular_velocity": "rpm";
      default: null;
    };
  }

  /**
   * Parse, schema-validate and evaluate a fixed-grammar assembly against a scoped ComponentRegistry.
   * Missing packages and duplicate `use` aliases produce structured diagnostics rather than failing open().
   */
  public static function open(source:String, registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];
    for (child in root.children) {
      if (child.kind == "mate" && child.labels.length > 1)
        return Err('Wrong label count for mate: expected 0 or 1, found ${child.labels.length}');
    }
    final pathFn = blockPaths();
    final ctx = context();
    final model = try parsedSchema.validate(doc, ctx, pathFn);

    final assemblyName = root.labels[0];
    final lengthUnit = switch try model.resolve(pathFn(root) + ".length_unit") {
      case Text(u): u;
      default: "mm";
    };

    final diagnostics:Array<ComponentDiagnostic> = [];
    final uses:Array<AssemblyUse> = [];
    final usesByAlias = new Map<String, AssemblyUse>();
    final useErrors = new Map<String, ComponentDiagnostic>();
    final params:Array<AssemblyParam> = [];
    final paramNames = new Map<String, Bool>();
    final variants:Array<AssemblyVariant> = [];
    final variantsById = new Map<String, AssemblyVariant>();

    // Pass 1: collect `use`, `param`, and `variant` declarations.
    for (block in root.children) {
      final prefix = pathFn(block);
      switch block.kind {
        case "use":
          final alias = block.labels[0];
          if (alias.trim() == "") {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidUse", "", "Empty use alias", Error, block.start));
            continue;
          }
          final compText = resolveOptionalString(model, block, prefix, "component");
          final pkgText = resolveOptionalString(model, block, prefix, "package");
          final versionText = resolveOptionalString(model, block, prefix, "version");
          final shaText = resolveOptionalString(model, block, prefix, "sha256");

          if (usesByAlias.exists(alias)) {
            diagnostics.push(new ComponentDiagnostic("assembly.duplicateUse", alias,
              'Duplicate use alias "$alias"', Error, block.start));
            continue;
          }
          var componentId = "";
          var resolveDiag:Null<ComponentDiagnostic> = null;
          if ((compText == null || compText.trim() == "") && (pkgText == null || pkgText.trim() == "")) {
            resolveDiag = new ComponentDiagnostic("assembly.useMissingComponent", alias,
              'use "$alias" must specify "component" or "package"', Error, block.start);
          } else if (compText != null && pkgText != null && compText != pkgText) {
            componentId = compText;
            resolveDiag = new ComponentDiagnostic("assembly.useConflict", alias,
              'use "$alias" specifies conflicting component "$compText" and package "$pkgText"', Error, block.start);
          } else {
            componentId = (compText != null && compText.trim() != "") ? compText : (pkgText ?? "");
          }

          var descriptor:Null<ComponentDescriptor> = null;
          if (resolveDiag == null) {
            final pin = (versionText != null && versionText.trim() != "") ? versionText : null;
            switch registry.resolve(componentId, pin) {
              case Ok(found):
                descriptor = found;
              case Err(reason):
                resolveDiag = new ComponentDiagnostic("assembly.missingPackage", alias, reason, Warning, block.start);
            }
          }
          if (resolveDiag != null) {
            diagnostics.push(resolveDiag);
            useErrors.set(alias, resolveDiag);
          }
          final useEntry = new AssemblyUse(alias, componentId, versionText, shaText, descriptor, block.start);
          uses.push(useEntry);
          usesByAlias.set(alias, useEntry);

        case "param":
          final name = block.labels[0];
          if (paramNames.exists(name)) {
            diagnostics.push(new ComponentDiagnostic("assembly.duplicateParam", name,
              'Duplicate param "$name"', Error, block.start));
            continue;
          }
          paramNames.set(name, true);
          final valField = block.field("value");
          final value:Null<Value> = valField == null ? null : switch model.resolve(prefix + ".value") {
            case Ok(v): v;
            case Err(_): null;
          };
          final exported = switch model.resolve(prefix + ".export") {
            case Ok(Boolean(b)): b;
            default: false;
          };
          final formula = valField != null && !isLiteral(valField.expression);
          params.push(new AssemblyParam(name, value, exported, formula, valField?.text(), block.start));

        case "variant":
          final id = block.id ?? ("at_" + block.start);
          if (block.id == null) {
            diagnostics.push(new ComponentDiagnostic("assembly.missingId", id,
              'Variant "${block.labels[0]}" is missing an #id', Error, block.start));
          }
          final alias = resolveOptionalString(model, block, prefix, "of") ?? "";
          final sets = collectAssignments(block, "set", pathFn, model, id, diagnostics);
          final variant = new AssemblyVariant(id, block.labels[0], alias, sets, block.start);
          variants.push(variant);
          variantsById.set(id, variant);

        default:
      }
    }

    // Pass 2: evaluate every `component` occurrence.
    final resolved:Array<ResolvedOccurrence> = [];
    final unresolved:Array<UnresolvedOccurrence> = [];
    final resolvedById = new Map<String, ResolvedOccurrence>();
    final unresolvedById = new Map<String, UnresolvedOccurrence>();

    for (block in root.children) {
      if (block.kind != "component") continue;
      final prefix = pathFn(block);
      final id = block.id ?? ("at_" + block.start);
      if (block.id == null) {
        diagnostics.push(new ComponentDiagnostic("assembly.missingId", id,
          'Component "${block.labels[0]}" is missing an #id', Error, block.start));
      }
      final label = block.labels[0];
      final alias = resolveOptionalString(model, block, prefix, "of") ?? "";
      final rawVariant = resolveOptionalString(model, block, prefix, "variant");
      final variantId = (rawVariant != null && rawVariant.trim() != "") ? rawVariant : null;
      final pose = evaluatePose(model, prefix);
      final authoredInputs = collectAssignments(block, "set", pathFn, model, id, diagnostics);
      final hostInputs = collectAssignments(block, "host", pathFn, model, id, diagnostics);

      final occDiagnostics:Array<ComponentDiagnostic> = [];

      // Validate variant reference if present.
      var linkedVariant:Null<AssemblyVariant> = null;
      if (variantId != null) {
        linkedVariant = variantsById.get(variantId);
        if (linkedVariant == null) {
          final d = new ComponentDiagnostic("assembly.missingVariant", id,
            'Component #$id references missing variant "$variantId"', Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
        } else if (linkedVariant.alias != alias) {
          final d = new ComponentDiagnostic("assembly.variantMismatch", id,
            'Component #$id ("$alias") cannot use variant #$variantId ("${linkedVariant.alias}")', Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
          linkedVariant = null;
        }
      }

      final useEntry = usesByAlias.get(alias);
      if (useEntry == null) {
        final diag = new ComponentDiagnostic("assembly.unknownAlias", id,
          'Component #$id references undeclared use alias "$alias"', Error, block.start);
        diagnostics.push(diag);
        final u = new UnresolvedOccurrence(id, label, alias, null, null, variantId, pose, authoredInputs, hostInputs,
          diag);
        unresolved.push(u);
        unresolvedById.set(id, u);
        continue;
      }

      final descriptor = useEntry.descriptor;
      if (descriptor == null) {
        final cause = useErrors.get(alias);
        final diag = new ComponentDiagnostic(cause?.code ?? "assembly.missingPackage", id,
          cause?.message ?? 'Missing component "${useEntry.componentId}"', cause?.severity ?? Warning, block.start);
        diagnostics.push(diag);
        final u = new UnresolvedOccurrence(id, label, alias, useEntry.componentId, useEntry.version, variantId, pose,
          authoredInputs, hostInputs, diag);
        unresolved.push(u);
        unresolvedById.set(id, u);
        continue;
      }

      // Check for unknown authored inputs on occurrence or variant.
      for (name => assignment in authoredInputs) {
        if (descriptor.input(name) == null) {
          final d = new ComponentDiagnostic("assembly.unknownInput", id,
            'Unknown input "$name" for component "${descriptor.id}" on #$id', Warning, assignment.offset);
          occDiagnostics.push(d);
          diagnostics.push(d);
        }
      }

      // Unified ADR-006 precedence: occurrence `set` > variant `set` > dynamic describe() default > static default.
      final explicitInputs = new Map<String, Value>();
      for (spec in descriptor.inputs) {
        final chosen:Null<Value> = authoredInputs.get(spec.name)?.value
          ?? linkedVariant?.authoredInputs?.get(spec.name)?.value;
        if (chosen != null) explicitInputs.set(spec.name, chosen);
      }

      final resolvedHost = new Map<String, Value>();
      for (name => assignment in hostInputs) resolvedHost.set(name, assignment.value);

      final interfaceState = descriptor.describe(explicitInputs, resolvedHost);
      final resolvedInputs = new Map<String, Value>();
      for (spec in descriptor.inputs) {
        final chosen:Null<Value> = explicitInputs.get(spec.name) ?? interfaceState.controls.get(spec.name)?.defaultValue
          ?? spec.defaultValue;
        if (chosen != null) resolvedInputs.set(spec.name, chosen);
      }
      for (finding in interfaceState.findings) {
        final attributed = new ComponentDiagnostic(finding.code, finding.id == "" ? id : finding.id, finding.message,
          finding.severity, finding.offset ?? block.start);
        occDiagnostics.push(attributed);
        diagnostics.push(attributed);
      }

      var blueprint:Null<Blueprint> = null;
      var hash:Null<String> = null;
      switch descriptor.build(explicitInputs, resolvedHost) {
        case Ok(bp):
          blueprint = bp;
          hash = bp.hash();
          for (finding in bp.findings) {
            final attributed = new ComponentDiagnostic(finding.code, finding.id == "" ? id : finding.id,
              finding.message, finding.severity, finding.offset ?? block.start);
            occDiagnostics.push(attributed);
            diagnostics.push(attributed);
          }
        case Err(reason):
          final code = reason.contains("Circular sub-assembly") ? "assembly.circularReference" : "assembly.buildFailed";
          final d = new ComponentDiagnostic(code, id, reason, Error, block.start);
          occDiagnostics.push(d);
          diagnostics.push(d);
      }

      final occ = new ResolvedOccurrence(id, label, alias, descriptor.id, descriptor.version, descriptor.sourceKind,
        variantId, pose, descriptor, authoredInputs, resolvedInputs, hostInputs, resolvedHost, interfaceState,
        blueprint, hash, occDiagnostics);
      resolved.push(occ);
      resolvedById.set(id, occ);
    }

    // Pass 3: evaluate `mate`, `connection`, `bomItem`, and collect promoted `port` specs.
    final mates:Array<AssemblyMate> = [];
    final connections:Array<AssemblyConnection> = [];
    final bomItems:Array<AssemblyBomItem> = [];
    final pendingPorts:Array<{name:String, target:String, offset:Int}> = [];

    for (block in root.children) {
      final prefix = pathFn(block);
      switch block.kind {
        case "mate":
          final from = resolveOptionalString(model, block, prefix, "from") ?? "";
          final to = resolveOptionalString(model, block, prefix, "to") ?? "";
          final kind = resolveOptionalString(model, block, prefix, "kind") ?? "fixed";
          final mateLabel = block.labels.length > 0 ? block.labels[0] : "";
          final ownerId = block.id ?? (mateLabel.trim() != "" ? mateLabel : to);
          validatePortRef(from, "mate", ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          validatePortRef(to, "mate", ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          final parsedAxis = parseMateAxis(model, block, prefix, ownerId, diagnostics);
          final normKind = kind.trim().toLowerCase();
          final expectedDim:Null<String> = switch normKind {
            case "prismatic": "length";
            case "revolute", "continuous": "angle";
            default: null;
          };
          final minVal = resolveMateNumber(model, block, prefix, "min", expectedDim, ownerId, diagnostics);
          final maxVal = resolveMateNumber(model, block, prefix, "max", expectedDim, ownerId, diagnostics);
          final rawVal = resolveMateNumber(model, block, prefix, "value", expectedDim, ownerId, diagnostics);
          final rawHome = resolveMateNumber(model, block, prefix, "home", expectedDim, ownerId, diagnostics);
          final value = rawVal ?? 0.0;
          final home = rawHome ?? 0.0;

          if (minVal != null && maxVal != null && minVal > maxVal) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidMateLimits", ownerId,
              'Mate "$ownerId" has min ($minVal) > max ($maxVal)', Error, block.start));
          } else {
            if ((minVal != null && value < minVal - 1e-9) || (maxVal != null && value > maxVal + 1e-9)) {
              final loStr = minVal != null ? '$minVal' : "-inf";
              final hiStr = maxVal != null ? '$maxVal' : "+inf";
              diagnostics.push(new ComponentDiagnostic("assembly.mateValueOutOfRange", ownerId,
                'Mate "$ownerId" value ($value) is outside limits [$loStr, $hiStr]', Error, block.start));
            }
            if (rawHome != null
              && ((minVal != null && home < minVal - 1e-9) || (maxVal != null && home > maxVal + 1e-9))) {
              final loStr = minVal != null ? '$minVal' : "-inf";
              final hiStr = maxVal != null ? '$maxVal' : "+inf";
              diagnostics.push(new ComponentDiagnostic("assembly.mateHomeOutOfRange", ownerId,
                'Mate "$ownerId" home ($home) is outside limits [$loStr, $hiStr]', Warning, block.start));
            }
          }
          mates.push(new AssemblyMate(block.id, mateLabel, from, to, kind, block.start, parsedAxis.text,
            parsedAxis.x, parsedAxis.y, parsedAxis.z, minVal, maxVal, value, home));

        case "connection":
          final connLabel = block.labels[0];
          final kind = resolveOptionalString(model, block, prefix, "kind") ?? "";
          final from = resolveOptionalString(model, block, prefix, "from") ?? "";
          final to = resolveOptionalString(model, block, prefix, "to") ?? "";
          final spec = resolveOptionalString(model, block, prefix, "spec");
          final length = resolveOptionalFloat(model, block, prefix, "length");
          final ownerId = block.id ?? connLabel;
          if (kind.trim() == "") {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidConnection", ownerId,
              'Connection "$connLabel" must specify a non-empty service kind', Error, block.start));
          }
          if (length != null && (!Math.isFinite(length) || length <= 0.0)) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidConnection", ownerId,
              'Connection "$connLabel" length must be positive', Error, block.start));
          }
          validateConnectionEndpoint(from, kind, ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          validateConnectionEndpoint(to, kind, ownerId, block.start, resolvedById, unresolvedById, diagnostics);
          connections.push(new AssemblyConnection(block.id, connLabel, kind, from, to, spec, length, block.start));

        case "bomItem":
          final desc = block.labels[0];
          final partNumber = resolveOptionalString(model, block, prefix, "partNumber") ?? "";
          final quantity = resolveFloatWithDefault(model, prefix + ".quantity", 1.0);
          final unit = resolveOptionalString(model, block, prefix, "unit") ?? "ea";
          final category = resolveOptionalString(model, block, prefix, "category") ?? "consumable";
          final manufacturer = resolveOptionalString(model, block, prefix, "manufacturer");
          final rawForOcc = resolveOptionalString(model, block, prefix, "forOccurrence");
          final forOccurrence = (rawForOcc != null && rawForOcc.trim() != "") ? rawForOcc.trim() : null;
          final ownerId = block.id ?? desc;
          if (partNumber.trim() == "") {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidBomItem", ownerId,
              'bomItem "$desc" must specify a non-empty partNumber', Error, block.start));
          }
          if (!Math.isFinite(quantity) || quantity <= 0.0) {
            diagnostics.push(new ComponentDiagnostic("assembly.invalidBomItem", ownerId,
              'bomItem "$desc" quantity must be positive', Error, block.start));
          }
          if (forOccurrence != null && !resolvedById.exists(forOccurrence) && !unresolvedById.exists(forOccurrence)) {
            diagnostics.push(new ComponentDiagnostic("assembly.bomItemMissingOccurrence", ownerId,
              'bomItem "$desc" references unknown occurrence #$forOccurrence', Error, block.start));
          }
          bomItems.push(new AssemblyBomItem(block.id, desc, partNumber, quantity, unit, category, manufacturer,
            forOccurrence, block.start));

        case "port":
          final name = block.labels[0];
          final target = resolveOptionalString(model, block, prefix, "target") ?? "";
          pendingPorts.push({name: name, target: target, offset: block.start});

        default:
      }
    }

    // Pass 4: record authored rest poses, apply non-zero kinematic mates, then resolve promoted ports.
    final restPoses = new Map<String, BlueprintPose>();
    for (occ in resolved) restPoses.set(occ.id, occ.pose);

    var hasActiveKinematic = false;
    for (m in mates) {
      if (m.isKinematic() && m.value != 0.0) {
        hasActiveKinematic = true;
        break;
      }
    }

    final finalResolved:Array<ResolvedOccurrence> = if (!hasActiveKinematic) {
      resolved;
    } else {
      final shiftedPoses = applyKinematicMates(resolved, mates, restPoses);
      final updatedList:Array<ResolvedOccurrence> = [];
      for (occ in resolved) {
        final nextPose = shiftedPoses.get(occ.id) ?? occ.pose;
        final updatedOcc = occ.withPose(nextPose);
        updatedList.push(updatedOcc);
        resolvedById.set(updatedOcc.id, updatedOcc);
      }
      updatedList;
    };

    final ports:Array<AssemblyPromotedPort> = [];
    for (p in pendingPorts) {
      final promoted = resolvePromotedPort(p.name, p.target, p.offset, resolvedById, unresolvedById, diagnostics);
      ports.push(new AssemblyPromotedPort(p.name, p.target, promoted, p.offset));
    }

    return Ok(new EvaluatedAssembly(assemblyName, lengthUnit, source, doc, uses, params, variants, finalResolved,
      unresolved, mates, connections, bomItems, ports, diagnostics, restPoses));
  }

  /**
   * Wrap any `.assembly.hxon` source string as a first-class, pure-data `ComponentDescriptor`
   * (`ComponentSourceKind.Assembly`) evaluated lazily against `registry`.
   *
   * Exported `param` blocks (or all top-level `param` blocks when none set `export = true`) become
   * the descriptor's public `InputSpec`s. `describe()` and `build()` override those parameters,
   * detect recursive cycles cleanly, emit `BlueprintBody.SubAssembly`, transform promoted `port`s
   * into sub-assembly root coordinates, and roll up child purchasing/BOM and connection facets.
   */
  public static function asDescriptor(id:String, version:String, source:String, registry:ComponentRegistry,
      ?label:String):Result<ComponentDescriptor, String> {
    final trimmedId = id.trim();
    if (trimmedId == "") return Err("Sub-assembly component ID must not be empty");
    final trimmedVersion = version.trim();
    if (trimmedVersion == "") return Err('Sub-assembly "$trimmedId" version must not be empty');

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err('Sub-assembly "$trimmedId": expected one assembly root block');
    final root = doc.roots[0];
    final pathFn = blockPaths();
    final model = try parsedSchema.validate(doc, context(), pathFn);

    final allParams:Array<{
      name:String,
      exported:Bool,
      value:Null<Value>,
      hasValueField:Bool
    }> = [];
    final seenNames = new Map<String, Bool>();
    for (block in root.children) {
      if (block.kind != "param" || block.labels.length != 1) continue;
      final name = block.labels[0];
      if (seenNames.exists(name)) return Err('Sub-assembly "$trimmedId" declares duplicate param "$name"');
      seenNames.set(name, true);
      final prefix = pathFn(block);
      final valField = block.field("value");
      final val:Null<Value> = valField == null ? null : switch model.resolve(prefix + ".value") {
        case Ok(v): v;
        case Err(_): null;
      };
      final exported = switch model.resolve(prefix + ".export") {
        case Ok(Boolean(b)): b;
        default: false;
      };
      allParams.push({
        name: name,
        exported: exported,
        value: val,
        hasValueField: valField != null
      });
    }

    final hasExplicitExport = allParams.exists(p -> p.exported);
    final exposed = hasExplicitExport ? [for (p in allParams) if (p.exported) p] : allParams;

    final inputSpecs:Array<InputSpec> = [];
    final dimensionsByParam = new Map<String, String>();
    for (entry in exposed) {
      var inputType = "Any";
      var defaultValue:Null<Value> = null;
      var unit:Null<String> = null;
      if (entry.value != null) {
        switch entry.value {
          case Number(amount, dim) if (dim != ""):
            inputType = "quantity:" + dim;
            defaultValue = Number(amount, dim);
            unit = canonicalUnit(dim);
            dimensionsByParam.set(entry.name, dim);
          case Number(amount, _):
            inputType = "Float";
            defaultValue = Number(amount, "");
          case Text(text):
            inputType = "String";
            defaultValue = Text(text);
          case Boolean(flag):
            inputType = "Bool";
            defaultValue = Boolean(flag);
          case Nil:
            inputType = "Any";
            defaultValue = null;
          case other:
            inputType = "Any";
            defaultValue = other;
        }
      }
      final required = !entry.hasValueField;
      inputSpecs.push(new InputSpec(entry.name, inputType, defaultValue, unit, new ParameterHints(), "", required));
    }

    final displayLabel = (label != null && label.trim() != "")
      ? label.trim()
      : (root.labels.length > 0 && root.labels[0].trim() != "" ? root.labels[0].trim() : trimmedId);
    final stackKey = trimmedId + "@" + trimmedVersion;

    function describeFn(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
      final controls = new Map<String, FieldControl>();
      for (spec in inputSpecs) controls.set(spec.name, new FieldControl(spec.hints, true, true, spec.defaultValue));

      if (activeSubAssemblies.contains(stackKey)) {
        final cyclePath = activeSubAssemblies.concat([stackKey]).join(" -> ");
        return new InterfaceState(controls, [
          new ComponentDiagnostic("assembly.circularReference", trimmedId,
            'Circular sub-assembly reference detected: $cyclePath', Error)
        ]);
      }
      if (activeSubAssemblies.length >= MAX_SUBASSEMBLY_DEPTH) {
        return new InterfaceState(controls, [
          new ComponentDiagnostic("assembly.circularReference", trimmedId,
            'Circular sub-assembly depth limit ($MAX_SUBASSEMBLY_DEPTH) exceeded at $stackKey', Error)
        ]);
      }

      activeSubAssemblies.push(stackKey);
      defer activeSubAssemblies.pop();

      final effectiveSource = switch applyParamsWithDimensions(source, inputs, dimensionsByParam) {
        case Ok(s): s;
        case Err(reason):
          return new InterfaceState(controls, [
            new ComponentDiagnostic("assembly.invalidSubAssemblyParams", trimmedId, reason, Error)
          ]);
      };
      return switch open(effectiveSource, registry) {
        case Ok(evaluated):
          new InterfaceState(controls, [for (d in evaluated.diagnostics) d]);
        case Err(reason):
          new InterfaceState(controls, [
            new ComponentDiagnostic("assembly.subAssemblyEvalFailed", trimmedId, reason, Error)
          ]);
      };
    }

    function buildFn(inputs:Map<String, Value>, _host:Map<String, Value>):Result<Blueprint, String> {
      if (activeSubAssemblies.contains(stackKey)) {
        final cyclePath = activeSubAssemblies.concat([stackKey]).join(" -> ");
        return Err('Circular sub-assembly reference detected: $cyclePath');
      }
      if (activeSubAssemblies.length >= MAX_SUBASSEMBLY_DEPTH) {
        return Err('Circular sub-assembly depth limit ($MAX_SUBASSEMBLY_DEPTH) exceeded at $stackKey');
      }

      activeSubAssemblies.push(stackKey);
      defer activeSubAssemblies.pop();

      final effectiveSource = try applyParamsWithDimensions(source, inputs, dimensionsByParam);
      final evaluated = try open(effectiveSource, registry);
      for (diag in evaluated.diagnostics) {
        if (diag.code == "assembly.circularReference" || diag.message.contains("Circular sub-assembly")) {
          return Err(diag.message);
        }
      }
      return Ok(evaluated.toBlueprint(trimmedId, trimmedVersion));
    }

    return Ok(new ComponentDescriptor(trimmedId, displayLabel, trimmedVersion, ComponentSourceKind.Assembly,
      inputSpecs, [], buildFn, describeFn));
  }

  /** Convenience helper that wraps `.assembly.hxon` via `asDescriptor` and registers it in `registry`. */
  public static function registerSubAssembly(registry:ComponentRegistry, id:String, version:String, source:String,
      ?label:String):Result<ComponentDescriptor, String> {
    final descriptor = try asDescriptor(id, version, source, registry, label);
    _ = try registry.register(descriptor);
    return Ok(descriptor);
  }

  /**
   * Apply parameter overrides to top-level `param` blocks in an `.assembly.hxon` source string,
   * preserving comments, formulas, and layout for non-overridden blocks.
   */
  public static function applyParams(source:String, params:Map<String, Value>):Result<String, String> {
    return applyParamsWithDimensions(source, params, null);
  }

  static function applyParamsWithDimensions(source:String, params:Map<String, Value>,
      dimensionsByParam:Null<Map<String, String>>):Result<String, String> {
    final keys = sortedKeys(params);
    if (keys.length == 0) return Ok(source);
    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");

    for (name in keys) {
      final raw = params.get(name);
      if (raw == null) continue;
      final dim = dimensionsByParam?.get(name);
      final coerced = switch raw {
        case Number(n, "") if (dim != null && dim != ""): Value.Number(n, dim);
        default: raw;
      };
      var target:Null<Block> = null;
      for (child in doc.roots[0].children) {
        if (child.kind == "param" && child.labels.length == 1 && child.labels[0] == name) {
          target = child;
          break;
        }
      }
      if (target == null) continue;
      final encoded = try encodeValue(coerced);
      doc = switch doc.setField(target, "value", encoded) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
    }
    return Ok(doc.source);
  }

  /**
   * Pure forward-kinematics solver over `prismatic`, `revolute`, and `continuous` mates.
   * Preserves exact authored poses for `fixed` mates and for kinematic mates with `value == 0`.
   */
  public static function applyKinematicMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, ?restPoses:Map<String, BlueprintPose>,
      ?jointOverrides:Map<String, Float>):Map<String, BlueprintPose> {
    final poses = new Map<String, BlueprintPose>();
    final occById = new Map<String, ResolvedOccurrence>();
    final occIndex = new Map<String, Int>();
    for (i in 0...resolved.length) {
      final occ = resolved[i];
      occById.set(occ.id, occ);
      occIndex.set(occ.id, i);
      poses.set(occ.id, restPoses?.get(occ.id) ?? occ.pose);
    }

    function effectiveValue(mate:AssemblyMate, toOcc:String):Float {
      if (jointOverrides != null) {
        if (mate.id != null && jointOverrides.exists(mate.id)) return jointOverrides.get(mate.id) ?? mate.value;
        if (jointOverrides.exists(toOcc)) return jointOverrides.get(toOcc) ?? mate.value;
        if (mate.label.trim() != "" && jointOverrides.exists(mate.label))
          return jointOverrides.get(mate.label) ?? mate.value;
      }
      return mate.value;
    }

    // Build directed mate graph (fromOcc -> toOcc) for topological ordering and downstream propagation.
    final childrenByOcc = new Map<String, Array<String>>();
    final inDegree = new Map<String, Int>();
    for (occ in resolved) inDegree.set(occ.id, 0);

    final parsedMates:Array<{
      mate:AssemblyMate,
      index:Int,
      fromOcc:String,
      fromPort:String,
      toOcc:String,
      toPort:String
    }> = [];
    var hasActive = false;
    for (i in 0...mates.length) {
      final m = mates[i];
      final f = splitPortRef(m.from);
      final t = splitPortRef(m.to);
      if (f == null || t == null || f.occId == t.occId) continue;
      if (!occById.exists(f.occId) || !occById.exists(t.occId)) continue;
      parsedMates.push({
        mate: m,
        index: i,
        fromOcc: f.occId,
        fromPort: f.portName,
        toOcc: t.occId,
        toPort: t.portName
      });
      var list = childrenByOcc.get(f.occId);
      if (list == null) {
        list = [];
        childrenByOcc.set(f.occId, list);
      }
      if (!list.contains(t.occId)) {
        list.push(t.occId);
        inDegree.set(t.occId, (inDegree.get(t.occId) ?? 0) + 1);
      }
      if (m.isKinematic() && effectiveValue(m, t.occId) != 0.0) hasActive = true;
    }
    if (!hasActive) return poses;

    // Kahn's topological sort for deterministic parent-before-child evaluation.
    final topoRank = new Map<String, Int>();
    final queue:Array<String> = [];
    for (occ in resolved) if ((inDegree.get(occ.id) ?? 0) == 0) queue.push(occ.id);
    var head = 0;
    var rank = 0;
    while (head < queue.length) {
      final cur = queue[head++];
      topoRank.set(cur, rank++);
      final kids = childrenByOcc.get(cur);
      if (kids == null) continue;
      for (kid in kids) {
        final nextDeg = (inDegree.get(kid) ?? 0) - 1;
        inDegree.set(kid, nextDeg);
        if (nextDeg == 0) queue.push(kid);
      }
    }
    for (occ in resolved) if (!topoRank.exists(occ.id)) topoRank.set(occ.id, rank++);

    parsedMates.sort((a, b) -> {
      final ra = topoRank.get(a.fromOcc) ?? 0;
      final rb = topoRank.get(b.fromOcc) ?? 0;
      if (ra != rb) return ra < rb ? -1 : 1;
      return a.index < b.index ? -1 : (a.index > b.index ? 1 : 0);
    });

    for (entry in parsedMates) {
      final mate = entry.mate;
      if (!mate.isKinematic()) continue;
      final q = effectiveValue(mate, entry.toOcc);
      if (!Math.isFinite(q) || q == 0.0) continue;

      final parentOcc = occById.get(entry.fromOcc);
      final childOcc = occById.get(entry.toOcc);
      final parentPose = poses.get(entry.fromOcc);
      final childPose = poses.get(entry.toOcc);
      if (parentOcc == null || childOcc == null || parentPose == null || childPose == null) continue;

      final jointFrame = resolveJointFrame(parentOcc, entry.fromPort, parentPose, childOcc, entry.toPort, childPose);
      final wx = jointFrame.xx * mate.axisX + jointFrame.yx * mate.axisY + jointFrame.zx * mate.axisZ;
      final wy = jointFrame.xy * mate.axisX + jointFrame.yy * mate.axisY + jointFrame.zy * mate.axisZ;
      final wz = jointFrame.xz * mate.axisX + jointFrame.yz * mate.axisY + jointFrame.zz * mate.axisZ;
      final wLen = Math.sqrt(wx * wx + wy * wy + wz * wz);
      if (wLen <= 1e-9) continue;
      final ux = wx / wLen;
      final uy = wy / wLen;
      final uz = wz / wLen;

      final normKind = mate.kind.trim().toLowerCase();
      final delta:BlueprintPose = if (normKind == "prismatic") {
        BlueprintPose.translate(ux * q, uy * q, uz * q);
      } else {
        rotationAroundAxis(jointFrame.ox, jointFrame.oy, jointFrame.oz, ux, uy, uz, q);
      };

      // Propagate rigid transform to child and all downstream occurrences in its kinematic subtree.
      final subtree = collectDownstream(entry.toOcc, entry.fromOcc, childrenByOcc);
      for (id in subtree) {
        final existing = poses.get(id);
        if (existing != null) poses.set(id, composePose(delta, existing));
      }
    }

    return poses;
  }

  /**
   * Unified insertion path for Code, HxonPart, PinnedAsset and Assembly components.
   * Reuses a matching `use` block if present (or inserts one), then inserts the `component` block losslessly.
   */
  public static function insertComponent(source:String, registry:ComponentRegistry, componentId:String, label:String,
      ?options:InsertComponentOptions):Result<{
        id:String,
        alias:String,
        source:String
      }, String> {
    if (label.trim() == "") return Err("Component label must not be empty");
    final opts = options ?? new InsertComponentOptions();
    final descriptor = try registry.resolve(componentId, opts.version);
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];

    final pinVersion = (opts.version != null && opts.version.trim() != "") ? opts.version : descriptor.version;
    final pinSha = (opts.sha256 != null && opts.sha256.trim() != "") ? opts.sha256 : null;

    // Inspect existing `use` declarations.
    final existingUses = new Map<String, {componentId:String, version:Null<String>}>();
    var reusedAlias:Null<String> = null;
    for (child in root.children) {
      if (child.kind != "use" || child.labels.length != 1) continue;
      final a = child.labels[0];
      final c = literalStringField(child, "component") ?? literalStringField(child, "package") ?? "";
      final v = literalStringField(child, "version");
      existingUses.set(a, {componentId: c, version: v});
      if (reusedAlias == null && c == descriptor.id && (v == null || v == "" || v == pinVersion)) {
        reusedAlias = a;
      }
    }

    var alias:String;
    var needUse = false;
    if (opts.alias != null && opts.alias.trim() != "") {
      alias = opts.alias.trim();
      final existing = existingUses.get(alias);
      if (existing != null) {
        if (existing.componentId != descriptor.id
          || (existing.version != null && existing.version != "" && existing.version != pinVersion))
          return Err('Alias "$alias" is already bound to "${existing.componentId}"');
      } else {
        needUse = true;
      }
    } else if (reusedAlias != null) {
      alias = reusedAlias;
    } else {
      alias = freshAlias(descriptor.id, existingUses);
      needUse = true;
    }

    // Choose or validate occurrence #ID.
    final occId = if (opts.id != null) {
      if (!isValidBlockId(opts.id)) return Err('Invalid component ID "${opts.id}"');
      if (doc.byId(opts.id) != null) return Err('Duplicate block ID #${opts.id}');
      opts.id;
    } else {
      freshId(doc, "c");
    };

    // Validate optional variant link if provided.
    if (opts.variantId != null && opts.variantId.trim() != "") {
      final vBlock = doc.byId(opts.variantId);
      if (vBlock == null || vBlock.kind != "variant")
        return Err('Unknown variant #${opts.variantId}');
      final vAlias = literalStringField(vBlock, "of");
      if (vAlias != alias)
        return Err('Variant #${opts.variantId} is for "$vAlias", not "$alias"');
    }

    final edits:Array<StructureEdit> = [];
    if (needUse) {
      final useBuf = new StringBuilder();
      useBuf.append('use ${Json.print(Text(alias))} {\n');
      useBuf.append('  component = ${Json.print(Text(descriptor.id))}\n');
      useBuf.append('  version = ${Json.print(Text(pinVersion))}\n');
      if (pinSha != null) useBuf.append('  sha256 = ${Json.print(Text(pinSha))}\n');
      useBuf.append('}');
      edits.push(Insert(root, useBuf.toString()));
    }

    final compBuf = new StringBuilder();
    compBuf.append('component ${Json.print(Text(label))} #$occId {\n');
    compBuf.append('  of = ${Json.print(Text(alias))}\n');
    if (opts.variantId != null && opts.variantId.trim() != "")
      compBuf.append('  variant = ${Json.print(Text(opts.variantId))}\n');
    if (opts.x != 0.0) compBuf.append('  x = ${formatNumber(opts.x)}mm\n');
    if (opts.y != 0.0) compBuf.append('  y = ${formatNumber(opts.y)}mm\n');
    if (opts.z != 0.0) compBuf.append('  z = ${formatNumber(opts.z)}mm\n');
    if (opts.yaw != 0.0) compBuf.append('  yaw = ${formatNumber(opts.yaw)}deg\n');
    if (opts.pitch != 0.0) compBuf.append('  pitch = ${formatNumber(opts.pitch)}deg\n');
    if (opts.roll != 0.0) compBuf.append('  roll = ${formatNumber(opts.roll)}deg\n');

    if (opts.inputs != null) {
      final keys = sortedKeys(opts.inputs);
      for (key in keys) {
        final v = opts.inputs.get(key);
        if (v == null) continue;
        final encoded = try encodeValue(v);
        compBuf.append('  set ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    if (opts.host != null) {
      final keys = sortedKeys(opts.host);
      for (key in keys) {
        final v = opts.host.get(key);
        if (v == null) continue;
        final encoded = try encodeValue(v);
        compBuf.append('  host ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    compBuf.append('}');
    edits.push(Insert(root, compBuf.toString()));

    final nextDoc = switch doc.restructure(edits, blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok({id: occId, alias: alias, source: nextDoc.source});
  }

  /**
   * Losslessly add a `component` occurrence referencing an already-declared `use` alias,
   * preserving surrounding formatting and comments.
   */
  public static function addComponent(source:String, id:String, alias:String, ?variantName:String,
      ?inputs:Map<String, Value>, ?label:String, x:Float = 0.0, y:Float = 0.0, z:Float = 0.0, yaw:Float = 0.0,
      pitch:Float = 0.0, roll:Float = 0.0, ?host:Map<String, Value>):Result<String, String> {
    if (!isValidBlockId(id)) return Err('Invalid component ID "$id"');
    final cleanAlias = alias.trim();
    if (cleanAlias == "") return Err("Component alias must not be empty");
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)
      || !Math.isFinite(yaw) || !Math.isFinite(pitch) || !Math.isFinite(roll))
      return Err("Component pose coordinates must be finite numbers");

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];
    if (doc.byId(id) != null) return Err('Duplicate block ID #$id');

    var hasUse = false;
    for (child in root.children) {
      if (child.kind == "use" && child.labels.length == 1 && child.labels[0] == cleanAlias) {
        hasUse = true;
        break;
      }
    }
    if (!hasUse) return Err('Unknown use alias "$cleanAlias"');

    var resolvedVariantId:Null<String> = null;
    if (variantName != null && variantName.trim() != "") {
      final needle = variantName.trim();
      var vBlock = doc.byId(needle);
      if (vBlock == null || vBlock.kind != "variant") {
        vBlock = null;
        for (child in root.children) {
          if (child.kind == "variant" && child.labels.length == 1 && child.labels[0] == needle) {
            vBlock = child;
            break;
          }
        }
      }
      if (vBlock == null || vBlock.kind != "variant" || vBlock.id == null)
        return Err('Unknown variant "$needle"');
      final vAlias = literalStringField(vBlock, "of");
      if (vAlias != cleanAlias)
        return Err('Variant #${vBlock.id} is for "$vAlias", not "$cleanAlias"');
      resolvedVariantId = vBlock.id;
    }

    final displayLabel = (label != null && label.trim() != "") ? label.trim() : id;
    final compBuf = new StringBuilder();
    compBuf.append('component ${Json.print(Text(displayLabel))} #$id {\n');
    compBuf.append('  of = ${Json.print(Text(cleanAlias))}\n');
    if (resolvedVariantId != null)
      compBuf.append('  variant = ${Json.print(Text(resolvedVariantId))}\n');
    if (x != 0.0) compBuf.append('  x = ${formatNumber(x)}mm\n');
    if (y != 0.0) compBuf.append('  y = ${formatNumber(y)}mm\n');
    if (z != 0.0) compBuf.append('  z = ${formatNumber(z)}mm\n');
    if (yaw != 0.0) compBuf.append('  yaw = ${formatNumber(yaw)}deg\n');
    if (pitch != 0.0) compBuf.append('  pitch = ${formatNumber(pitch)}deg\n');
    if (roll != 0.0) compBuf.append('  roll = ${formatNumber(roll)}deg\n');
    if (inputs != null) {
      for (key in sortedKeys(inputs)) {
        final v = inputs.get(key);
        if (v == null) continue;
        final encoded = try encodeValue(v);
        compBuf.append('  set ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    if (host != null) {
      for (key in sortedKeys(host)) {
        final v = host.get(key);
        if (v == null) continue;
        final encoded = try encodeValue(v);
        compBuf.append('  host ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    compBuf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, compBuf.toString())], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /**
   * Losslessly remove component `#id` from `source`.
   * When `pruneReferences` is true (default), also removes any `mate`, `connection`, promoted `port`,
   * and occurrence-scoped `bomItem` blocks that reference `#id` in one atomic transaction so no
   * dangling references remain. Set `pruneReferences = false` to remove only the component block.
   */
  public static function removeComponent(source:String, id:String, pruneReferences:Bool = true):Result<String, String> {
    if (id.trim() == "") return Err("Component ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];
    final target = doc.byId(id);
    if (target == null || target.kind != "component")
      return Err('Unknown component #$id');

    final edits:Array<StructureEdit> = [Delete(target)];
    if (pruneReferences) {
      for (child in root.children) {
        final shouldPrune = switch child.kind {
          case "mate", "connection":
            referencesOccurrence(child, "from", id) || referencesOccurrence(child, "to", id);
          case "bomItem":
            literalStringField(child, "forOccurrence") == id;
          case "port":
            referencesOccurrence(child, "target", id);
          default:
            false;
        };
        if (shouldPrune) edits.push(Delete(child));
      }
    }

    final nextDoc = switch doc.restructure(edits, blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /**
   * Losslessly update the pose fields (`x`, `y`, `z`, and optional `yaw`/`pitch`/`roll`) on component `#occurrenceId`.
   */
  public static function setPose(source:String, occurrenceId:String, x:Float, y:Float, z:Float, ?yaw:Float,
      ?pitch:Float, ?roll:Float):Result<String, String> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z))
      return Err("Component position must be finite numbers");
    if ((yaw != null && !Math.isFinite(yaw)) || (pitch != null && !Math.isFinite(pitch))
      || (roll != null && !Math.isFinite(roll)))
      return Err("Component rotation must be finite numbers");

    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");

    function updateField(fieldName:String, textValue:String):Result<Void, String> {
      final blk = doc.byId(occurrenceId);
      if (blk == null || blk.kind != "component") return Err('Unknown component #$occurrenceId');
      final existing = blk.field(fieldName);
      if (existing != null && !isLiteral(existing.expression))
        return Err('Cannot overwrite formula for "$fieldName" on #$occurrenceId; edit the expression in HXON');
      doc = switch doc.setField(blk, fieldName, textValue) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
      return Ok();
    }

    _ = try updateField("x", '${formatNumber(x)}mm');
    _ = try updateField("y", '${formatNumber(y)}mm');
    _ = try updateField("z", '${formatNumber(z)}mm');
    if (yaw != null) _ = try updateField("yaw", '${formatNumber(yaw)}deg');
    if (pitch != null) _ = try updateField("pitch", '${formatNumber(pitch)}deg');
    if (roll != null) _ = try updateField("roll", '${formatNumber(roll)}deg');

    _ = try parsedSchema.validate(doc, context(), blockPaths());
    return Ok(doc.source);
  }

  /**
   * Losslessly insert a `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort`.
   */
  public static function addMate(source:String, fromInstance:String, fromPort:String, toInstance:String,
      toPort:String, kind:String = "fixed", ?label:String, ?id:String, ?axis:String, ?min:Float, ?max:Float,
      ?value:Float, ?home:Float):Result<{
        id:String,
        source:String
      }, String> {
    final fromRef = try formatPortRef(fromInstance, fromPort, "from");
    final toRef = try formatPortRef(toInstance, toPort, "to");
    final cleanKind = kind.trim();
    if (cleanKind == "") return Err("Mate kind must not be empty");
    if ((min != null && !Math.isFinite(min)) || (max != null && !Math.isFinite(max))
      || (value != null && !Math.isFinite(value)) || (home != null && !Math.isFinite(home)))
      return Err("Mate kinematic bounds and coordinates must be finite numbers");

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];

    final mateId = if (id != null) {
      if (!isValidBlockId(id)) return Err('Invalid mate ID "$id"');
      if (doc.byId(id) != null) return Err('Duplicate block ID #$id');
      id;
    } else {
      freshId(doc, "m");
    };

    final buf = new StringBuilder();
    if (label != null && label.trim() != "") {
      buf.append('mate ${Json.print(Text(label.trim()))} #$mateId {\n');
    } else {
      buf.append('mate #$mateId {\n');
    }
    buf.append('  from = ${Json.print(Text(fromRef))}\n');
    buf.append('  to = ${Json.print(Text(toRef))}\n');
    buf.append('  kind = ${Json.print(Text(cleanKind))}\n');
    if (axis != null && axis.trim() != "") buf.append('  axis = ${Json.print(Text(axis.trim()))}\n');
    if (min != null) buf.append('  min = ${formatNumber(min)}\n');
    if (max != null) buf.append('  max = ${formatNumber(max)}\n');
    if (value != null) buf.append('  value = ${formatNumber(value)}\n');
    if (home != null) buf.append('  home = ${formatNumber(home)}\n');
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok({id: mateId, source: nextDoc.source});
  }

  /** Losslessly remove the `mate` block at 0-based `index` (matching `EvaluatedAssembly.mates[index]`). */
  public static function removeMate(source:String, index:Int):Result<String, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final mates = [for (child in doc.roots[0].children) if (child.kind == "mate") child];
    if (index < 0 || index >= mates.length)
      return Err('Mate index $index out of range (0..${mates.length})');
    final nextDoc = switch doc.restructure([Delete(mates[index])], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /** Losslessly remove the `mate` block with `#id`. */
  public static function removeMateById(source:String, id:String):Result<String, String> {
    if (id.trim() == "") return Err("Mate ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = doc.byId(id);
    if (target == null || target.kind != "mate") return Err('Unknown mate #$id');
    final nextDoc = switch doc.restructure([Delete(target)], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /** Losslessly remove the first `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort`. */
  public static function removeMateByEndpoints(source:String, fromInstance:String, fromPort:String,
      toInstance:String, toPort:String):Result<String, String> {
    final fromRef = try formatPortRef(fromInstance, fromPort, "from");
    final toRef = try formatPortRef(toInstance, toPort, "to");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    var target:Null<Block> = null;
    for (child in doc.roots[0].children) {
      if (child.kind != "mate") continue;
      if (literalStringField(child, "from") == fromRef && literalStringField(child, "to") == toRef) {
        target = child;
        break;
      }
    }
    if (target == null) return Err('No mate found from "$fromRef" to "$toRef"');
    final nextDoc = switch doc.restructure([Delete(target)], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /**
   * Losslessly add a `connection` block by explicit `(id, fromInstance, fromPort, toInstance, toPort, kind, ?length)`.
   * Accepts physical length strings like `"3000mm"`, `"2.5m"`, `"12in"`, or plain numbers in mm.
   */
  public static function addConnectionBetween(source:String, id:String, fromInstance:String, fromPort:String,
      toInstance:String, toPort:String, kind:String, ?length:String, ?spec:String, ?label:String):Result<{
        id:String,
        source:String
      }, String> {
    final fromRef = try formatPortRef(fromInstance, fromPort, "from");
    final toRef = try formatPortRef(toInstance, toPort, "to");
    final parsedLength:Null<Float> = if (length != null && length.trim() != "") {
      try parseLengthMm(length);
    } else null;
    final displayLabel = (label != null && label.trim() != "") ? label.trim() : id;
    return addConnection(source, displayLabel, kind, fromRef, toRef, spec, parsedLength, id);
  }

  /** Losslessly remove a `connection` block by `#id` (or matching label when un-ID'd). */
  public static function removeConnection(source:String, id:String):Result<String, String> {
    if (id.trim() == "") return Err("Connection ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = findTopLevelByIdOrLabel(doc, "connection", id);
    if (target == null) return Err('Unknown connection #$id');
    final nextDoc = switch doc.restructure([Delete(target)], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /** Losslessly remove a `bomItem` block by `#id` (or matching label when un-ID'd). */
  public static function removeBomItem(source:String, id:String):Result<String, String> {
    if (id.trim() == "") return Err("BOM item ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = findTopLevelByIdOrLabel(doc, "bomItem", id);
    if (target == null) return Err('Unknown bomItem #$id');
    final nextDoc = switch doc.restructure([Delete(target)], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /** Parse a positive length quantity string (`"3000mm"`, `"2.5m"`, `"15cm"`, `"12in"`, `"2ft"`, or `"500"`) into mm. */
  public static function parseLengthMm(text:String):Result<Float, String> {
    final trimmed = text.trim();
    if (trimmed == "") return Err("Length must not be empty");
    final bytes = trimmed.utf8Bytes();
    var suffixStart = bytes.length;
    while (suffixStart > 0) {
      final c = bytes.get(suffixStart - 1);
      final isLetter = (c >= "a".code && c <= "z".code) || (c >= "A".code && c <= "Z".code);
      if (!isLetter) break;
      suffixStart--;
    }
    final split = bytes.textIndex(suffixStart);
    final numPart = trimmed.slice(trimmed.startIndex(), split).trim();
    final unitPart = trimmed.slice(split).trim();
    final numeric = switch Float.parse(numPart) {
      case Ok(n) if (Math.isFinite(n)): n;
      default: return Err('Invalid length "$text"');
    };
    final factor = switch unitPart {
      case "", "mm": 1.0;
      case "cm": 10.0;
      case "m": 1000.0;
      case "in": 25.4;
      case "ft": 304.8;
      default: return Err('Unsupported length unit "$unitPart" in "$text"');
    };
    final mm = numeric * factor;
    if (!Math.isFinite(mm) || mm <= 0.0) return Err('Length "$text" must be positive');
    return Ok(mm);
  }

  /**
   * Edit or reset a parameter assignment (`set` block) on a `component` occurrence or `variant`.
   * - Passing `null` removes the local `set` block (resetting to inherited/default).
   * - Passing `Value.Nil` writes an explicit `value = null` pin.
   * - Equal-value pins are always preserved as authored `set` blocks.
   * - Refuses to overwrite or reset an existing formula expression.
   */
  public static function setInput(source:String, targetId:String, paramName:String,
      value:Null<Value>):Result<String, String> {
    return editChildAssignment(source, targetId, "set", paramName, value, true);
  }

  /** Edit or reset a `host` input binding on a `component` occurrence. */
  public static function setHostInput(source:String, occurrenceId:String, hostName:String,
      value:Null<Value>):Result<String, String> {
    return editChildAssignment(source, occurrenceId, "host", hostName, value, false);
  }

  /**
   * Losslessly insert a `connection` block routing a service (hose, cable, air line, signal)
   * between two occurrence ports in `<occurrenceId>.<portName>` form.
   */
  public static function addConnection(source:String, label:String, kind:String, from:String, to:String,
      ?spec:String, ?lengthMm:Float, ?id:String):Result<{
        id:String,
        source:String
      }, String> {
    if (label.trim() == "") return Err("Connection label must not be empty");
    if (kind.trim() == "") return Err("Connection kind must not be empty");
    if (splitPortRef(from) == null) return Err('Invalid connection "from" port reference "$from"');
    if (splitPortRef(to) == null) return Err('Invalid connection "to" port reference "$to"');
    if (lengthMm != null && (!Math.isFinite(lengthMm) || lengthMm <= 0.0))
      return Err("Connection length must be a positive finite number");

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];

    final connId = if (id != null) {
      if (!isValidBlockId(id)) return Err('Invalid connection ID "$id"');
      if (doc.byId(id) != null) return Err('Duplicate block ID #$id');
      id;
    } else {
      freshId(doc, "conn");
    };

    final buf = new StringBuilder();
    buf.append('connection ${Json.print(Text(label))} #$connId {\n');
    buf.append('  kind = ${Json.print(Text(kind))}\n');
    buf.append('  from = ${Json.print(Text(from))}\n');
    buf.append('  to = ${Json.print(Text(to))}\n');
    if (spec != null && spec.trim() != "") buf.append('  spec = ${Json.print(Text(spec))}\n');
    if (lengthMm != null) buf.append('  length = ${formatNumber(lengthMm)}mm\n');
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok({id: connId, source: nextDoc.source});
  }

  /**
   * Losslessly insert a parts-list-only `bomItem` block (consumables, bulk items, spares with no 3D geometry).
   */
  public static function addBomItem(source:String, description:String, partNumber:String, quantity:Float = 1.0,
      unit:String = "ea", category:String = "consumable", ?manufacturer:String, ?forOccurrence:String,
      ?id:String):Result<{
        id:String,
        source:String
      }, String> {
    if (description.trim() == "") return Err("BOM item description must not be empty");
    if (partNumber.trim() == "") return Err("BOM item partNumber must not be empty");
    if (!Math.isFinite(quantity) || quantity <= 0.0) return Err("BOM item quantity must be a positive finite number");
    if (unit.trim() == "") return Err("BOM item unit must not be empty");
    if (category.trim() == "") return Err("BOM item category must not be empty");

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];

    final bomId = if (id != null) {
      if (!isValidBlockId(id)) return Err('Invalid BOM item ID "$id"');
      if (doc.byId(id) != null) return Err('Duplicate block ID #$id');
      id;
    } else {
      freshId(doc, "bom");
    };

    final buf = new StringBuilder();
    buf.append('bomItem ${Json.print(Text(description))} #$bomId {\n');
    buf.append('  partNumber = ${Json.print(Text(partNumber))}\n');
    buf.append('  quantity = ${formatNumber(quantity)}\n');
    buf.append('  unit = ${Json.print(Text(unit))}\n');
    buf.append('  category = ${Json.print(Text(category))}\n');
    if (manufacturer != null && manufacturer.trim() != "")
      buf.append('  manufacturer = ${Json.print(Text(manufacturer))}\n');
    if (forOccurrence != null && forOccurrence.trim() != "")
      buf.append('  forOccurrence = ${Json.print(Text(forOccurrence))}\n');
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok({id: bomId, source: nextDoc.source});
  }

  static function editChildAssignment(source:String, targetId:String, childKind:String, name:String,
      value:Null<Value>, allowVariant:Bool):Result<String, String> {
    if (name.trim() == "") return Err('Parameter name must not be empty');
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = doc.byId(targetId);
    if (target == null || (target.kind != "component" && (!allowVariant || target.kind != "variant")))
      return Err('Unknown ${allowVariant ? "component or variant" : "component"} #$targetId');

    final existing = target.children.find(c -> c.kind == childKind && c.labels.length == 1 && c.labels[0] == name);
    if (existing != null) {
      final valField = existing.field("value");
      if (valField != null && !isLiteral(valField.expression))
        return Err('Cannot overwrite formula for "$name" on #$targetId; edit the expression in HXON');
    }

    final nextDoc = if (value == null) {
      if (existing == null) doc else switch doc.restructure([Delete(existing)], blockPaths()) {
        case Ok(d): d;
        case Err(problem): return Err(problem.describe(source));
      }
    } else {
      final encoded = try encodeValue(value);
      if (existing != null) {
        switch doc.setField(existing, "value", encoded) {
          case Ok(d): d;
          case Err(problem): return Err(problem.describe(source));
        }
      } else {
        final snippet = '$childKind ${Json.print(Text(name))} { value = $encoded }';
        switch doc.restructure([Insert(target, snippet)], blockPaths()) {
          case Ok(d): d;
          case Err(problem): return Err(problem.describe(source));
        }
      }
    };
    _ = try parsedSchema.validate(nextDoc, context(), blockPaths());
    return Ok(nextDoc.source);
  }

  /**
   * Fork a shared `variant` referenced by `occurrenceId` into a new `variant` `#newVariantId`,
   * preserving all variant formulas verbatim and retaining all local overrides, hosts, mates and IDs on the occurrence.
   */
  public static function makeUnique(source:String, occurrenceId:String, newVariantId:String,
      label:String):Result<String, String> {
    if (label.trim() == "") return Err("Variant label must not be empty");
    if (!isValidBlockId(newVariantId)) return Err('Invalid new variant ID "$newVariantId"');
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    if (doc.byId(newVariantId) != null) return Err('Duplicate block ID #$newVariantId');

    final occ = doc.byId(occurrenceId);
    if (occ == null || occ.kind != "component") return Err('Missing component #$occurrenceId');
    final variantField = occ.field("variant");
    final currentVariantId = switch variantField?.expression {
      case Text(id) if (id != ""): id;
      case Reference(id): id;
      default: return Err('Component #$occurrenceId is not linked to a variant');
    };
    final parent = doc.byId(currentVariantId);
    if (parent == null || parent.kind != "variant") return Err('Missing variant #$currentVariantId');

    final ofField = parent.field("of");
    if (ofField == null) return Err('Variant #$currentVariantId is missing its "of" alias');

    final buf = new StringBuilder();
    buf.append('variant ${Json.print(Text(label))} #$newVariantId {\n');
    buf.append('  of = ${ofField.text()}\n');
    for (child in parent.children) {
      if (child.kind != "set" || child.labels.length != 1) continue;
      final valField = child.field("value");
      if (valField == null) continue;
      buf.append('  set ${Json.print(Text(child.labels[0]))} { value = ${valField.text()} }\n');
    }
    buf.append('}');

    final expanded = switch doc.restructure([Insert(doc.roots[0], buf.toString())], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    final updatedOcc = expanded.byId(occurrenceId);
    if (updatedOcc == null) return Err('Missing component #$occurrenceId after variant fork');
    final refText = variantField != null && variantField.expression.match(Reference(_))
      ? '#$newVariantId' : Json.print(Text(newVariantId));
    final linked = switch expanded.setField(updatedOcc, "variant", refText) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(expanded.source));
    };
    _ = try parsedSchema.validate(linked, context(), blockPaths());
    return Ok(linked.source);
  }

  /**
   * Uniform inspector view across all component kinds (`Code`, `HxonPart`, `PinnedAsset`, `Assembly`),
   * unresolved missing-package occurrences, and shared `variant` blocks.
   */
  public static function inspect(assembly:EvaluatedAssembly,
      targetId:String):Result<Array<AssemblyParameterState>, String> {
    final resolved = assembly.occurrence(targetId);
    if (resolved != null) return Ok(inspectResolvedOccurrence(assembly, resolved));

    final unresolved = assembly.unresolvedOccurrence(targetId);
    if (unresolved != null) return Ok(inspectUnresolvedOccurrence(assembly, unresolved));

    final variant = assembly.variant(targetId);
    if (variant != null) return Ok(inspectVariant(assembly, variant));

    return Err('Unknown component or variant #$targetId');
  }

  public static function inspectParam(assembly:EvaluatedAssembly, targetId:String,
      paramName:String):Result<AssemblyParameterState, String> {
    final states = try inspect(assembly, targetId);
    for (state in states) if (state.spec.name == paramName) return Ok(state);
    return Err('Unknown parameter "$paramName" on #$targetId');
  }

  static function inspectResolvedOccurrence(assembly:EvaluatedAssembly,
      occ:ResolvedOccurrence):Array<AssemblyParameterState> {
    final variant = occ.variantId == null ? null : assembly.variant(occ.variantId);
    final result:Array<AssemblyParameterState> = [];
    for (spec in occ.descriptor.inputs) {
      final local = occ.authoredInputs.get(spec.name);
      final inherited = local == null ? variant?.authoredInputs?.get(spec.name) : null;
      final source:ParameterSource = if (local != null) Authored
        else if (inherited != null && occ.variantId != null) Inherited(occ.variantId)
        else SchemaDefault;
      final formula = local?.formula ?? inherited?.formula ?? false;
      final expr:Null<String> = local?.expression ?? inherited?.expression;
      final variantHasFallback = variant != null && variant.authoredInputs.exists(spec.name);
      final resettable = variantHasFallback || spec.defaultValue != null || !spec.required;
      final canReset = local != null && !local.formula && resettable;
      final value = occ.resolvedInputs.get(spec.name) ?? spec.defaultValue ?? Value.Nil;
      final control = occ.interfaceState.controls.get(spec.name)
        ?? new FieldControl(spec.hints, true, true, spec.defaultValue);
      result.push(new AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  static function inspectUnresolvedOccurrence(assembly:EvaluatedAssembly,
      occ:UnresolvedOccurrence):Array<AssemblyParameterState> {
    final variant = occ.variantId == null ? null : assembly.variant(occ.variantId);
    final names = new Map<String, Bool>();
    for (k in occ.authoredInputs.keys()) names.set(k, true);
    if (variant != null) for (k in variant.authoredInputs.keys()) names.set(k, true);
    final sorted = [for (k in names.keys()) k];
    sorted.sort((a, b) -> std.Comparison.compare(a, b));
    final result:Array<AssemblyParameterState> = [];
    for (name in sorted) {
      final local = occ.authoredInputs.get(name);
      final inherited = local == null ? variant?.authoredInputs?.get(name) : null;
      final source:ParameterSource = local != null ? Authored
        : (occ.variantId != null ? Inherited(occ.variantId) : SchemaDefault);
      final value = local?.value ?? inherited?.value ?? Value.Nil;
      final formula = local?.formula ?? inherited?.formula ?? false;
      final expr:Null<String> = local?.expression ?? inherited?.expression;
      final canReset = local != null && !local.formula;
      final spec = new InputSpec(name, "Any");
      final control = new FieldControl(new ParameterHints(), true, true, null);
      result.push(new AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  static function inspectVariant(assembly:EvaluatedAssembly,
      variant:AssemblyVariant):Array<AssemblyParameterState> {
    final useEntry = assembly.useByAlias(variant.alias);
    final descriptor = useEntry?.descriptor;
    if (descriptor == null) {
      final sorted = sortedKeys(variant.authoredInputs);
      final result:Array<AssemblyParameterState> = [];
      for (name in sorted) {
        final local = variant.authoredInputs.get(name);
        if (local == null) continue;
        final spec = new InputSpec(name, "Any");
        final control = new FieldControl(new ParameterHints(), true, true, null);
        result.push(new AssemblyParameterState(spec, local.value, Authored, local.formula, local.expression,
          !local.formula, control));
      }
      return result;
    }

    final resolvedInputs = new Map<String, Value>();
    for (spec in descriptor.inputs) {
      final local = variant.authoredInputs.get(spec.name);
      if (local != null) resolvedInputs.set(spec.name, local.value);
      else if (spec.defaultValue != null) resolvedInputs.set(spec.name, spec.defaultValue);
    }
    final state = descriptor.describe(resolvedInputs, new Map());
    final result:Array<AssemblyParameterState> = [];
    for (spec in descriptor.inputs) {
      final local = variant.authoredInputs.get(spec.name);
      final source:ParameterSource = local != null ? Authored : SchemaDefault;
      final value = resolvedInputs.get(spec.name) ?? spec.defaultValue ?? Value.Nil;
      final formula = local != null && local.formula;
      final expr = local?.expression;
      final resettable = spec.defaultValue != null || !spec.required;
      final canReset = local != null && !local.formula && resettable;
      final control = state.controls.get(spec.name) ?? new FieldControl(spec.hints, true, true, spec.defaultValue);
      result.push(new AssemblyParameterState(spec, value, source, formula, expr, canReset, control));
    }
    return result;
  }

  /** Encode any evaluated HXON Value (scalars, quantities, null, lists, records) as valid HXON source text. */
  public static function encodeValue(value:Value):Result<String, String> {
    return switch value {
      case Text(s): Ok(Json.print(Text(s)));
      case Nil: Ok("null");
      case Boolean(b): Ok(b ? "true" : "false");
      case Number(n, dimension):
        if (!Math.isFinite(n)) return Err("Expected a finite number");
        final suffix = dimension == "" ? "" : canonicalUnit(dimension);
        if (dimension != "" && suffix == null) return Err('Unknown unit dimension "$dimension"');
        Ok(formatNumber(n) + (suffix ?? ""));
      case List(items):
        final encoded:Array<String> = [];
        for (item in items) encoded.push(try encodeValue(item));
        Ok("[" + encoded.join(", ") + "]");
      case Record(fields):
        final keys = sortedKeys(fields);
        final parts:Array<String> = [];
        for (k in keys) {
          final v = fields.get(k);
          if (v != null) parts.push('$k = ${try encodeValue(v)}');
        }
        Ok("{ " + parts.join(", ") + " }");
    };
  }

  /**
   * Hierarchical block path callback compatible with both `Schema.validate` and `Document.restructure`.
   * Both traversals visit the root `assembly` block before its descendants, so seeing `assembly` populates
   * parent-qualified paths (`component.id_c1.set.shaft`, `variant.id_v1.set.power`, `param.span`) for every
   * block in that snapshot without collisions.
   */
  internal static function blockPaths():Block->String {
    final cache = new Map<Block, String>();
    return block -> {
      if (block.kind == "assembly") {
        cache.set(block, "assembly");
        final usedTop = new Map<String, Bool>();
        for (child in block.children) {
          var prefix = topLevelPath(child);
          if (usedTop.exists(prefix)) prefix = prefix + "_dup_" + child.start;
          usedTop.set(prefix, true);
          cache.set(child, prefix);
          final usedGrand = new Map<String, Bool>();
          for (grand in child.children) {
            final seg = grand.labels.length > 0 ? sanitizeIdent(grand.labels[0]) : ("at_" + grand.start);
            var gPath = prefix + "." + grand.kind + "." + seg;
            if (usedGrand.exists(gPath)) gPath = gPath + "_dup_" + grand.start;
            usedGrand.set(gPath, true);
            cache.set(grand, gPath);
          }
        }
        return "assembly";
      }
      return cache.get(block) ?? topLevelPath(block);
    };
  }

  static function topLevelPath(block:Block):String {
    return switch block.kind {
      case "assembly": "assembly";
      case "use", "param", "port":
        final name = block.labels.length > 0 ? sanitizeIdent(block.labels[0]) : ("at_" + block.start);
        block.kind + "." + name;
      case "variant", "component":
        if (block.id != null) block.kind + ".id_" + sanitizeIdent(block.id)
        else block.kind + "." + (block.labels.length > 0 ? sanitizeIdent(block.labels[0]) : ("at_" + block.start));
      case "mate":
        if (block.id != null) "mate.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "mate." + sanitizeIdent(block.labels[0])
        else "mate.at_" + block.start;
      case "connection":
        if (block.id != null) "connection.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "connection." + sanitizeIdent(block.labels[0])
        else "connection.at_" + block.start;
      case "bomItem":
        if (block.id != null) "bomItem.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "bomItem." + sanitizeIdent(block.labels[0])
        else "bomItem.at_" + block.start;
      default:
        block.kind + ".at_" + block.start;
    };
  }

  static function collectAssignments(parent:Block, childKind:String, pathFn:Block->String, model:Evaluator,
      ownerId:String, diagnostics:Array<ComponentDiagnostic>):Map<String, AuthoredAssignment> {
    final map = new Map<String, AuthoredAssignment>();
    for (child in parent.children) {
      if (child.kind != childKind || child.labels.length != 1) continue;
      final name = child.labels[0];
      if (map.exists(name)) {
        diagnostics.push(new ComponentDiagnostic("assembly.duplicate" + (childKind == "set" ? "Set" : "Host"), ownerId,
          'Duplicate $childKind "$name" on #$ownerId', Error, child.start));
        continue;
      }
      final valField = child.field("value");
      if (valField == null) continue;
      final value = switch model.resolve(pathFn(child) + ".value") {
        case Ok(v): v;
        case Err(_): Value.Nil;
      };
      final formula = !isLiteral(valField.expression);
      map.set(name, new AuthoredAssignment(name, value, valField.text(), formula, child.start));
    }
    return map;
  }

  static function evaluatePose(model:Evaluator, prefix:String):BlueprintPose {
    final x = resolveFloat(model, prefix + ".x");
    final y = resolveFloat(model, prefix + ".y");
    final z = resolveFloat(model, prefix + ".z");
    final yaw = resolveFloat(model, prefix + ".yaw");
    final pitch = resolveFloat(model, prefix + ".pitch");
    final roll = resolveFloat(model, prefix + ".roll");
    if (yaw == 0.0 && pitch == 0.0 && roll == 0.0) return BlueprintPose.translate(x, y, z);
    final degToRad = Math.PI / 180.0;
    final cy = Math.cos(yaw * degToRad), sy = Math.sin(yaw * degToRad);
    final cp = Math.cos(pitch * degToRad), sp = Math.sin(pitch * degToRad);
    final cr = Math.cos(roll * degToRad), sr = Math.sin(roll * degToRad);
    return new BlueprintPose(x, y, z,
      cy * cp, sy * cp, -sp,
      cy * sp * sr - sy * cr, sy * sp * sr + cy * cr, cp * sr,
      cy * sp * cr + sy * sr, sy * sp * cr - cy * sr, cp * cr);
  }

  static function validatePortRef(ref:String, ownerKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(new ComponentDiagnostic('assembly.invalid$ownerKind', ownerId,
        'Invalid port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve mates to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.mateMissingOccurrence", ownerId,
        'Port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint != null && occ.blueprint.port(parsed.portName) == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.mateMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
    }
  }

  static function validateConnectionEndpoint(ref:String, connKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.invalidConnection", ownerId,
        'Invalid connection port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve connections to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.connectionMissingOccurrence", ownerId,
        'Connection port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint == null) return;
    final port = occ.blueprint.port(parsed.portName);
    if (port == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.connectionMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
      return;
    }
    if (connKind.trim() == "") return;
    final declaredDomain = portServiceDomain(port);
    if (declaredDomain != null) {
      if (!domainMatches(connKind, declaredDomain)) {
        diagnostics.push(new ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
          'Connection kind "$connKind" is incompatible with port "$ref" service domain "$declaredDomain"', Error,
          offset));
      }
    } else if (port.kind.trim() != "" && !domainMatches(connKind, port.kind)) {
      diagnostics.push(new ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
        'Connection kind "$connKind" is incompatible with port "$ref" kind "${port.kind}"', Error, offset));
    }
  }

  static function portServiceDomain(port:BlueprintPort):Null<String> {
    for (key in ["service", "domain", "serviceDomain", "connectionKind"]) {
      switch port.metadata.get(key) {
        case Text(s) if (s.trim() != ""):
          return s.trim();
        default:
      }
    }
    return null;
  }

  static function domainMatches(connKind:String, candidate:String):Bool {
    final a = connKind.trim().toLowerCase();
    final b = candidate.trim().toLowerCase();
    if (a == "" || b == "") return true;
    if (a == b) return true;
    if (b.endsWith("." + a) || a.endsWith("." + b)) return true;
    if (a.startsWith(b + ".") || b.startsWith(a + ".")) return true;
    final aDot = a.find(".");
    if (aDot != null && !aDot.equals(a.startIndex())) {
      final aRoot = a.slice(a.startIndex(), aDot);
      if (b == aRoot || b.endsWith("." + aRoot)) return true;
    }
    return false;
  }

  static function resolvePromotedPort(name:String, target:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Null<BlueprintPort> {
    final parsed = splitPortRef(target);
    if (parsed == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.invalidPort", name,
        'Invalid promoted port target "$target" (expected "<occurrenceId>.<portName>")', Error, offset));
      return null;
    }
    if (unresolvedById.exists(parsed.occId)) return null;
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.portMissingOccurrence", name,
        'Promoted port "$name" references unknown occurrence #${parsed.occId}', Error, offset));
      return null;
    }
    if (occ.blueprint == null) return null;
    final childPort = occ.blueprint.port(parsed.portName);
    if (childPort == null) {
      diagnostics.push(new ComponentDiagnostic("assembly.portMissingTarget", name,
        'Promoted port "$name": occurrence #${parsed.occId} has no port "${parsed.portName}"', Error, offset));
      return null;
    }
    final anchor:PortAnchor = switch childPort.anchor {
      case DatumFrame(localPose): DatumFrame(composePose(occ.pose, localPose));
      case TopologyAnchor(sel):
        TopologyAnchor(new TopologySelector(occ.id, sel.kind, sel.selector));
    };
    final meta = new Map<String, Value>();
    for (k => v in childPort.metadata) meta.set(k, v);
    meta.set("promotedFrom", Text(target));
    return new BlueprintPort(name, childPort.kind, anchor, meta);
  }

  internal static function resolvePromotedPortFor(name:String, target:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Null<BlueprintPort> {
    return resolvePromotedPort(name, target, offset, resolvedById, unresolvedById, diagnostics);
  }

  internal static function occurrenceIdFromPortRef(ref:String):Null<String> {
    final parsed = splitPortRef(ref);
    return parsed == null ? null : parsed.occId;
  }

  static function parseMateAxis(model:Evaluator, block:Block, prefix:String, ownerId:String,
      diagnostics:Array<ComponentDiagnostic>):{
        text:String,
        x:Float,
        y:Float,
        z:Float
      } {
    final fallback = {text: "z", x: 0.0, y: 0.0, z: 1.0};
    if (block.field("axis") == null && !model.hasBinding(prefix + ".axis")) return fallback;
    return switch model.resolve(prefix + ".axis") {
      case Ok(Text(raw)):
        final norm = raw.trim().toLowerCase();
        switch norm {
          case "x", "+x": {text: "x", x: 1.0, y: 0.0, z: 0.0};
          case "-x": {text: "-x", x: -1.0, y: 0.0, z: 0.0};
          case "y", "+y": {text: "y", x: 0.0, y: 1.0, z: 0.0};
          case "-y": {text: "-y", x: 0.0, y: -1.0, z: 0.0};
          case "z", "+z": {text: "z", x: 0.0, y: 0.0, z: 1.0};
          case "-z": {text: "-z", x: 0.0, y: 0.0, z: -1.0};
          default:
            diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
              'Invalid mate axis "$raw" (expected "x", "y", "z", "-x", "-y", "-z", or 3-vector)', Error, block.start));
            fallback;
        }
      case Ok(List(items)) if (items.length == 3):
        final nums:Array<Float> = [];
        for (item in items) {
          switch item {
            case Number(n, _) if (Math.isFinite(n)): nums.push(n);
            default:
          }
        }
        if (nums.length != 3) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must contain 3 finite numbers', Error, block.start));
          return fallback;
        }
        final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
        if (len <= 1e-9) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
            'Mate "$ownerId" axis 3-vector must be non-zero', Error, block.start));
          return fallback;
        }
        final ux = nums[0] / len;
        final uy = nums[1] / len;
        final uz = nums[2] / len;
        {
          text: '[${formatNumber(ux)}, ${formatNumber(uy)}, ${formatNumber(uz)}]',
          x: ux,
          y: uy,
          z: uz
        };
      default:
        diagnostics.push(new ComponentDiagnostic("assembly.invalidMateAxis", ownerId,
          'Mate "$ownerId" axis must be an axis string ("x".."z") or 3-vector', Error, block.start));
        fallback;
    };
  }

  static function resolveMateNumber(model:Evaluator, block:Block, prefix:String, key:String,
      expectedDim:Null<String>, ownerId:String, diagnostics:Array<ComponentDiagnostic>):Null<Float> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Number(n, dim)):
        if (!Math.isFinite(n)) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateValue", ownerId,
            'Mate "$ownerId" field "$key" must be a finite number', Error, block.start));
          return null;
        }
        if (dim != "" && expectedDim != null && dim != expectedDim) {
          diagnostics.push(new ComponentDiagnostic("assembly.invalidMateUnits", ownerId,
            'Mate "$ownerId" field "$key" has incompatible unit dimension "$dim" (expected "$expectedDim")', Error,
            block.start));
        }
        n;
      case Ok(Nil):
        null;
      default:
        diagnostics.push(new ComponentDiagnostic("assembly.invalidMateValue", ownerId,
          'Mate "$ownerId" field "$key" must be a number', Error, block.start));
        null;
    };
  }

  static function resolveJointFrame(parentOcc:ResolvedOccurrence, fromPortName:String, parentPose:BlueprintPose,
      childOcc:ResolvedOccurrence, toPortName:String, childPose:BlueprintPose):BlueprintPose {
    final fromPort = parentOcc.blueprint?.port(fromPortName);
    if (fromPort != null) if (fromPort.anchor is DatumFrame(localFrom)) return composePose(parentPose, localFrom);
    final toPort = childOcc.blueprint?.port(toPortName);
    if (toPort != null) if (toPort.anchor is DatumFrame(localTo)) return composePose(childPose, localTo);
    return new BlueprintPose(childPose.ox, childPose.oy, childPose.oz,
      parentPose.xx, parentPose.xy, parentPose.xz,
      parentPose.yx, parentPose.yy, parentPose.yz,
      parentPose.zx, parentPose.zy, parentPose.zz);
  }

  static function rotationAroundAxis(px:Float, py:Float, pz:Float, ux:Float, uy:Float, uz:Float,
      angleDeg:Float):BlueprintPose {
    final rad = angleDeg * Math.PI / 180.0;
    final c = Math.cos(rad);
    final s = Math.sin(rad);
    final t = 1.0 - c;

    // Columns of Rodrigues rotation matrix R(u, rad).
    final xx = t * ux * ux + c;
    final xy = t * ux * uy + s * uz;
    final xz = t * ux * uz - s * uy;

    final yx = t * ux * uy - s * uz;
    final yy = t * uy * uy + c;
    final yz = t * uy * uz + s * ux;

    final zx = t * ux * uz + s * uy;
    final zy = t * uy * uz - s * ux;
    final zz = t * uz * uz + c;

    // Origin shift: o = p - R * p so pivot p remains fixed.
    final rpx = xx * px + yx * py + zx * pz;
    final rpy = xy * px + yy * py + zy * pz;
    final rpz = xz * px + yz * py + zz * pz;
    return new BlueprintPose(px - rpx, py - rpy, pz - rpz, xx, xy, xz, yx, yy, yz, zx, zy, zz);
  }

  static function collectDownstream(startOcc:String, parentOcc:String,
      childrenByOcc:Map<String, Array<String>>):Array<String> {
    final visited = new Map<String, Bool>();
    final out:Array<String> = [];
    visited.set(parentOcc, true);
    if (!visited.exists(startOcc)) {
      visited.set(startOcc, true);
      out.push(startOcc);
    }
    var head = 0;
    while (head < out.length) {
      final cur = out[head++];
      final kids = childrenByOcc.get(cur);
      if (kids == null) continue;
      for (kid in kids) {
        if (!visited.exists(kid)) {
          visited.set(kid, true);
          out.push(kid);
        }
      }
    }
    return out;
  }

  static function composePose(parent:BlueprintPose, child:BlueprintPose):BlueprintPose {
    final ox = parent.ox + parent.xx * child.ox + parent.yx * child.oy + parent.zx * child.oz;
    final oy = parent.oy + parent.xy * child.ox + parent.yy * child.oy + parent.zy * child.oz;
    final oz = parent.oz + parent.xz * child.ox + parent.yz * child.oy + parent.zz * child.oz;
    final xx = parent.xx * child.xx + parent.yx * child.xy + parent.zx * child.xz;
    final xy = parent.xy * child.xx + parent.yy * child.xy + parent.zy * child.xz;
    final xz = parent.xz * child.xx + parent.yz * child.xy + parent.zz * child.xz;
    final yx = parent.xx * child.yx + parent.yx * child.yy + parent.zx * child.yz;
    final yy = parent.xy * child.yx + parent.yy * child.yy + parent.zy * child.yz;
    final yz = parent.xz * child.yx + parent.yz * child.yy + parent.zz * child.yz;
    final zx = parent.xx * child.zx + parent.yx * child.zy + parent.zx * child.zz;
    final zy = parent.xy * child.zx + parent.yy * child.zy + parent.zy * child.zz;
    final zz = parent.xz * child.zx + parent.yz * child.zy + parent.zz * child.zz;
    return new BlueprintPose(ox, oy, oz, xx, xy, xz, yx, yy, yz, zx, zy, zz);
  }

  static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final dot = ref.find(".");
    if (dot == null || dot.equals(ref.startIndex())) return null;
    final afterDot = ref.indexAfter(dot);
    if (afterDot.equals(ref.endIndex())) return null;
    final occId = ref.slice(ref.startIndex(), dot).trim();
    final portName = ref.slice(afterDot).trim();
    if (occId == "" || portName == "" || portName.contains(".")) return null;
    return {occId: occId, portName: portName};
  }

  static function formatPortRef(instanceId:String, portName:String, role:String):Result<String, String> {
    final inst = instanceId.trim();
    final port = portName.trim();
    if (inst == "" || inst.contains("."))
      return Err('Invalid $role instance "$instanceId"');
    if (port == "" || port.contains("."))
      return Err('Invalid $role port "$portName"');
    return Ok('$inst.$port');
  }

  static function referencesOccurrence(block:Block, fieldName:String, occurrenceId:String):Bool {
    final raw = literalStringField(block, fieldName);
    if (raw == null) return false;
    final parsed = splitPortRef(raw);
    return parsed != null && parsed.occId == occurrenceId;
  }

  static function findTopLevelByIdOrLabel(doc:Document, kind:String, id:String):Null<Block> {
    final byId = doc.byId(id);
    if (byId != null && byId.kind == kind) return byId;
    if (doc.roots.length != 1) return null;
    for (child in doc.roots[0].children) {
      if (child.kind == kind && child.id == null && child.labels.length == 1 && child.labels[0] == id) return child;
    }
    return null;
  }

  static function resolveOptionalString(model:Evaluator, block:Block, prefix:String, key:String):Null<String> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Text(s)): s;
      default: null;
    };
  }

  static function resolveFloat(model:Evaluator, key:String):Float {
    return switch model.resolve(key) {
      case Ok(Number(n, _)): n;
      default: 0.0;
    };
  }

  static function resolveFloatWithDefault(model:Evaluator, key:String, fallback:Float):Float {
    return switch model.resolve(key) {
      case Ok(Number(n, _)): n;
      default: fallback;
    };
  }

  static function resolveOptionalFloat(model:Evaluator, block:Block, prefix:String, key:String):Null<Float> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Number(n, _)): n;
      default: null;
    };
  }

  static function literalStringField(block:Block, key:String):Null<String> {
    return switch block.field(key)?.expression {
      case Text(s): s;
      case Reference(id): id;
      default: null;
    };
  }

  static function isLiteral(expr:Expression):Bool {
    if (TypeFamily.literal(expr)) return true;
    return switch expr {
      case Items(items): items.all(isLiteral);
      case Record(fields):
        var ok = true;
        for (v in fields) if (!isLiteral(v)) {
          ok = false;
          break;
        }
        ok;
      default: false;
    };
  }

  static function isValidBlockId(id:String):Bool {
    final bytes = id.utf8Bytes();
    if (bytes.length == 0 || bytes.length > 64) return false;
    final first = bytes.get(0);
    final firstOk = (first >= "0".code && first <= "9".code) || (first >= "a".code && first <= "z".code)
      || (first >= "A".code && first <= "Z".code);
    if (!firstOk) return false;
    for (i in 1...bytes.length) {
      final c = bytes.get(i);
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code)
        || (c >= "A".code && c <= "Z".code) || c == "_".code || c == "-".code;
      if (!ok) return false;
    }
    return true;
  }

  static function sanitizeIdent(text:String):String {
    final out = new StringBuilder();
    for (c in text.codePoints()) {
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code)
        || (c >= "A".code && c <= "Z".code) || c == "_".code;
      out.appendChar(ok ? c : "_".code);
    }
    final result = out.toString();
    if (result == "") return "_";
    final first = result.codePointAt(result.startIndex());
    return (first >= "0".code && first <= "9".code) ? ("_" + result) : result;
  }

  static function freshAlias(componentId:String,
      existing:Map<String, {componentId:String, version:Null<String>}>):String {
    final slashParts = componentId.split("/");
    final lastSlash = slashParts[slashParts.length - 1];
    final dotParts = lastSlash.split(".");
    final base = sanitizeIdent(dotParts[dotParts.length - 1]);
    if (!existing.exists(base)) return base;
    var index = 2;
    while (existing.exists(base + "_" + index)) index++;
    return base + "_" + index;
  }

  static function freshId(doc:Document, prefix:String):String {
    var index = 1;
    while (doc.byId(prefix + Format.hex(index, 1).toLowerCase()) != null) index++;
    return prefix + Format.hex(index, 1).toLowerCase();
  }

  static function formatNumber(n:Float):String {
    final clean = n == 0.0 ? 0.0 : n;
    return '${clean}';
  }

  static function sortedKeys<T>(map:Map<String, T>):Array<String> {
    final keys = [for (k in map.keys()) k];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return keys;
  }
}
