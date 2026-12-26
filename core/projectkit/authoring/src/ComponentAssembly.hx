package projectkit.authoring;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentContract.ParameterSource;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.expression.Value;
import std.schema.Schema;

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
  public final hasExplicitPose:Bool;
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
      blueprint:Null<Blueprint>, hash:Null<String>, diagnostics:Array<ComponentDiagnostic>,
      hasExplicitPose:Bool = true) {
    this.id = id;
    this.label = label;
    this.alias = alias;
    this.componentId = componentId;
    this.version = version;
    this.sourceKind = sourceKind;
    this.variantId = variantId;
    this.pose = pose;
    this.hasExplicitPose = hasExplicitPose;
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
      [for (d in diagnostics) d], hasExplicitPose);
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
  internal final unresolvedById:Map<String, UnresolvedOccurrence>;
  internal final restPosesById:Map<String, BlueprintPose>;
  internal final rigidChildrenById:Map<String, Array<String>>;

  internal function new(name:String, lengthUnit:String, source:String, document:Document, uses:Array<AssemblyUse>,
      params:Array<AssemblyParam>, variants:Array<AssemblyVariant>, resolved:Array<ResolvedOccurrence>,
      unresolved:Array<UnresolvedOccurrence>, mates:Array<AssemblyMate>, connections:Array<AssemblyConnection>,
      bomItems:Array<AssemblyBomItem>, ports:Array<AssemblyPromotedPort>, diagnostics:Array<ComponentDiagnostic>,
      ?restPoses:Map<String, BlueprintPose>, ?rigidChildren:Map<String, Array<String>>) {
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
    rigidChildrenById = new Map();
    if (rigidChildren != null) {
      for (k => kids in rigidChildren) rigidChildrenById.set(k, kids.copy());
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
    return ComponentAssemblyEval.withJointValues(this, overrides, registry);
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

  /** Losslessly remove authored pose fields (`x`/`y`/`z`/`yaw`/`pitch`/`roll`) on `#occurrenceId` for auto-solving. */
  public function clearPose(occurrenceId:String):Result<String, String> {
    return ComponentAssembly.clearPose(source, occurrenceId);
  }

  /**
   * Atomically add a `fixed` mate `fromInstance.fromPort -> toInstance.toPort` and clear manual pose fields
   * on `#toInstance` (when `autoClearPose` is true and `#toInstance` is not otherwise constrained) so rigid
   * mate solving immediately snaps `#toInstance` flush onto `fromInstance.fromPort`.
   */
  public function snapMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      ?label:String, ?id:String, autoClearPose:Bool = true):Result<String, String> {
    return ComponentAssembly.snapMate(source, fromInstance, fromPort, toInstance, toPort, label, id, autoClearPose)
      .map(result -> result.source);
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
  static final parsedSchema = switch Schema.parse(Embed.text("../assembly.schema.hxon")) {
    case Ok(s): s;
    case Err(error): throw new Exception('Invalid assembly.schema.hxon: $error');
  };

  public static function schema():Schema return parsedSchema;

  /** Standard physical units supported in assembly expressions (canonical base units: mm, deg, W, Nm, kPa, rpm, ...). */
  public static function context():Context {
    final ctx = new Context();
    // Length (canonical: mm)
    ctx.units.set("mm", {factor: 1.0, dimension: "length"});
    ctx.units.set("um", {factor: 0.001, dimension: "length"});
    ctx.units.set("cm", {factor: 10.0, dimension: "length"});
    ctx.units.set("m", {factor: 1000.0, dimension: "length"});
    ctx.units.set("in", {factor: 25.4, dimension: "length"});
    ctx.units.set("ft", {factor: 304.8, dimension: "length"});
    // Area (canonical: mm2)
    ctx.units.set("mm2", {factor: 1.0, dimension: "area"});
    ctx.units.set("cm2", {factor: 100.0, dimension: "area"});
    ctx.units.set("m2", {factor: 1e6, dimension: "area"});
    // Volume (canonical: mm3)
    ctx.units.set("mm3", {factor: 1.0, dimension: "volume"});
    ctx.units.set("cm3", {factor: 1000.0, dimension: "volume"});
    ctx.units.set("L", {factor: 1e6, dimension: "volume"});
    ctx.units.set("m3", {factor: 1e9, dimension: "volume"});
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
    ctx.units.set("mN", {factor: 0.001, dimension: "force"});
    ctx.units.set("kN", {factor: 1000.0, dimension: "force"});
    // Pressure (canonical: kPa)
    ctx.units.set("kPa", {factor: 1.0, dimension: "pressure"});
    ctx.units.set("Pa", {factor: 0.001, dimension: "pressure"});
    ctx.units.set("MPa", {factor: 1000.0, dimension: "pressure"});
    ctx.units.set("bar", {factor: 100.0, dimension: "pressure"});
    // Mass (canonical: kg)
    ctx.units.set("kg", {factor: 1.0, dimension: "mass"});
    ctx.units.set("g", {factor: 0.001, dimension: "mass"});
    ctx.units.set("mg", {factor: 1e-6, dimension: "mass"});
    ctx.units.set("t", {factor: 1000.0, dimension: "mass"});
    // Time (canonical: s)
    ctx.units.set("s", {factor: 1.0, dimension: "time"});
    ctx.units.set("ms", {factor: 0.001, dimension: "time"});
    ctx.units.set("min", {factor: 60.0, dimension: "time"});
    // Electrical / rotational / velocity / energy
    ctx.units.set("V", {factor: 1.0, dimension: "voltage"});
    ctx.units.set("mV", {factor: 0.001, dimension: "voltage"});
    ctx.units.set("kV", {factor: 1000.0, dimension: "voltage"});
    ctx.units.set("A", {factor: 1.0, dimension: "current"});
    ctx.units.set("mA", {factor: 0.001, dimension: "current"});
    ctx.units.set("uA", {factor: 1e-6, dimension: "current"});
    ctx.units.set("Hz", {factor: 1.0, dimension: "frequency"});
    ctx.units.set("kHz", {factor: 1000.0, dimension: "frequency"});
    ctx.units.set("MHz", {factor: 1e6, dimension: "frequency"});
    ctx.units.set("rpm", {factor: 1.0, dimension: "angular_velocity"});
    ctx.units.set("rad_s", {factor: 30.0 / Math.PI, dimension: "angular_velocity"});
    ctx.units.set("deg_s", {factor: 1.0 / 6.0, dimension: "angular_velocity"});
    ctx.units.set("m_s", {factor: 1.0, dimension: "linear_velocity"});
    ctx.units.set("mm_s", {factor: 0.001, dimension: "linear_velocity"});
    ctx.units.set("J", {factor: 1.0, dimension: "energy"});
    ctx.units.set("kJ", {factor: 1000.0, dimension: "energy"});
    ctx.units.set("Wh", {factor: 3600.0, dimension: "energy"});
    ctx.units.set("kWh", {factor: 3.6e6, dimension: "energy"});
    return ctx;
  }

  /** Canonical suffix (factor = 1.0) for encoding a quantity dimension back to HXON source. */
  public static function canonicalUnit(dimension:String):Null<String> {
    return switch dimension {
      case "length": "mm";
      case "area": "mm2";
      case "volume": "mm3";
      case "angle": "deg";
      case "power": "W";
      case "torque": "Nm";
      case "force": "N";
      case "pressure": "kPa";
      case "mass": "kg";
      case "time": "s";
      case "voltage": "V";
      case "current": "A";
      case "frequency": "Hz";
      case "angular_velocity": "rpm";
      case "linear_velocity": "m_s";
      case "energy": "J";
      default: null;
    };
  }

  /**
   * Parse, schema-validate and evaluate a fixed-grammar assembly against a scoped ComponentRegistry.
   * Missing packages and duplicate `use` aliases produce structured diagnostics rather than failing open().
   */
  public static function open(source:String, registry:ComponentRegistry):Result<EvaluatedAssembly, String> {
    return ComponentAssemblyEval.open(source, registry);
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
    return ComponentAssemblyEval.asDescriptor(id, version, source, registry, label);
  }

  /** Convenience helper that wraps `.assembly.hxon` via `asDescriptor` and registers it in `registry`. */
  public static function registerSubAssembly(registry:ComponentRegistry, id:String, version:String, source:String,
      ?label:String):Result<ComponentDescriptor, String> {
    return ComponentAssemblyEval.registerSubAssembly(registry, id, version, source, label);
  }

  /**
   * Apply parameter overrides to top-level `param` blocks in an `.assembly.hxon` source string,
   * preserving comments, formulas, and layout for non-overridden blocks.
   */
  public static function applyParams(source:String, params:Map<String, Value>):Result<String, String> {
    return ComponentAssemblyEdits.applyParams(source, params);
  }

  /**
   * Pure forward-kinematics solver over `prismatic`, `revolute`, and `continuous` mates.
   * Preserves exact authored poses for `fixed` mates and for kinematic mates with `value == 0`.
   */
  public static function applyKinematicMates(resolved:ReadonlyArray<ResolvedOccurrence>,
      mates:ReadonlyArray<AssemblyMate>, ?restPoses:Map<String, BlueprintPose>,
      ?jointOverrides:Map<String, Float>, ?rigidChildren:Map<String, Array<String>>):Map<String, BlueprintPose> {
    return ComponentAssemblyEval.applyKinematicMates(resolved, mates, restPoses, jointOverrides, rigidChildren);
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
    return ComponentAssemblyEdits.insertComponent(source, registry, componentId, label, options);
  }

  /**
   * Losslessly add a `component` occurrence referencing an already-declared `use` alias,
   * preserving surrounding formatting and comments.
   */
  public static function addComponent(source:String, id:String, alias:String, ?variantName:String,
      ?inputs:Map<String, Value>, ?label:String, x:Float = 0.0, y:Float = 0.0, z:Float = 0.0, yaw:Float = 0.0,
      pitch:Float = 0.0, roll:Float = 0.0, ?host:Map<String, Value>):Result<String, String> {
    return ComponentAssemblyEdits.addComponent(source, id, alias, variantName, inputs, label, x, y, z, yaw, pitch,
      roll, host);
  }

  /**
   * Losslessly remove component `#id` from `source`.
   * When `pruneReferences` is true (default), also removes any `mate`, `connection`, promoted `port`,
   * and occurrence-scoped `bomItem` blocks that reference `#id` in one atomic transaction so no
   * dangling references remain. Set `pruneReferences = false` to remove only the component block.
   */
  public static function removeComponent(source:String, id:String, pruneReferences:Bool = true):Result<String, String> {
    return ComponentAssemblyEdits.removeComponent(source, id, pruneReferences);
  }

  /**
   * Losslessly update the pose fields (`x`, `y`, `z`, and optional `yaw`/`pitch`/`roll`) on component `#occurrenceId`.
   */
  public static function setPose(source:String, occurrenceId:String, x:Float, y:Float, z:Float, ?yaw:Float,
      ?pitch:Float, ?roll:Float):Result<String, String> {
    return ComponentAssemblyEdits.setPose(source, occurrenceId, x, y, z, yaw, pitch, roll);
  }

  /**
   * Losslessly remove authored `x`/`y`/`z`/`yaw`/`pitch`/`roll` fields from component `#occurrenceId`
   * so the rigid port-to-port mate solver (`solveRigidMates`) owns its placement.
   */
  public static function clearPose(source:String, occurrenceId:String):Result<String, String> {
    return ComponentAssemblyEdits.clearPose(source, occurrenceId);
  }

  /**
   * Atomically insert a `fixed` mate `fromInstance.fromPort -> toInstance.toPort` and clear manual pose fields
   * on `#toInstance` (when `autoClearPose` is true and `#toInstance` is not already constrained by another mate),
   * so `solveRigidMates` immediately snaps `#toInstance` flush onto `fromInstance.fromPort` with 0.000mm gap.
   */
  public static function snapMate(source:String, fromInstance:String, fromPort:String, toInstance:String,
      toPort:String, ?label:String, ?id:String, autoClearPose:Bool = true):Result<{
        id:String,
        source:String,
        poseCleared:Bool
      }, String> {
    return ComponentAssemblyEdits.snapMate(source, fromInstance, fromPort, toInstance, toPort, label, id,
      autoClearPose);
  }

  /**
   * Losslessly persist kinematic joint `value` overrides (keyed by mate `#id`, target occurrence, or label)
   * into the `.assembly.hxon` source with canonical units (`mm` for prismatic, `deg` for revolute/continuous).
   */
  public static function setMateValues(source:String, overrides:Map<String, Float>):Result<String, String> {
    return ComponentAssemblyEdits.setMateValues(source, overrides);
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
    return ComponentAssemblyEdits.addMate(source, fromInstance, fromPort, toInstance, toPort, kind, label, id, axis,
      min, max, value, home);
  }

  /** Losslessly remove the `mate` block at 0-based `index` (matching `EvaluatedAssembly.mates[index]`). */
  public static function removeMate(source:String, index:Int):Result<String, String> {
    return ComponentAssemblyEdits.removeMate(source, index);
  }

  /** Losslessly remove the `mate` block with `#id`. */
  public static function removeMateById(source:String, id:String):Result<String, String> {
    return ComponentAssemblyEdits.removeMateById(source, id);
  }

  /** Losslessly remove the first `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort`. */
  public static function removeMateByEndpoints(source:String, fromInstance:String, fromPort:String,
      toInstance:String, toPort:String):Result<String, String> {
    return ComponentAssemblyEdits.removeMateByEndpoints(source, fromInstance, fromPort, toInstance, toPort);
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
    return ComponentAssemblyEdits.addConnectionBetween(source, id, fromInstance, fromPort, toInstance, toPort, kind,
      length, spec, label);
  }

  /** Losslessly remove a `connection` block by `#id` (or matching label when un-ID'd). */
  public static function removeConnection(source:String, id:String):Result<String, String> {
    return ComponentAssemblyEdits.removeConnection(source, id);
  }

  /** Losslessly remove a `bomItem` block by `#id` (or matching label when un-ID'd). */
  public static function removeBomItem(source:String, id:String):Result<String, String> {
    return ComponentAssemblyEdits.removeBomItem(source, id);
  }

  /** Parse a positive length quantity string (`"3000mm"`, `"2.5m"`, `"15cm"`, `"12in"`, `"2ft"`, or `"500"`) into mm. */
  public static function parseLengthMm(text:String):Result<Float, String> {
    return ComponentAssemblyEdits.parseLengthMm(text);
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
    return ComponentAssemblyEdits.setInput(source, targetId, paramName, value);
  }

  /** Edit or reset a `host` input binding on a `component` occurrence. */
  public static function setHostInput(source:String, occurrenceId:String, hostName:String,
      value:Null<Value>):Result<String, String> {
    return ComponentAssemblyEdits.setHostInput(source, occurrenceId, hostName, value);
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
    return ComponentAssemblyEdits.addConnection(source, label, kind, from, to, spec, lengthMm, id);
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
    return ComponentAssemblyEdits.addBomItem(source, description, partNumber, quantity, unit, category, manufacturer,
      forOccurrence, id);
  }

  /**
   * Fork a shared `variant` referenced by `occurrenceId` into a new `variant` `#newVariantId`,
   * preserving all variant formulas verbatim and retaining all local overrides, hosts, mates and IDs on the occurrence.
   */
  public static function makeUnique(source:String, occurrenceId:String, newVariantId:String,
      label:String):Result<String, String> {
    return ComponentAssemblyEdits.makeUnique(source, occurrenceId, newVariantId, label);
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
      final sorted = ComponentAssemblyEdits.sortedKeys(variant.authoredInputs);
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
    return ComponentAssemblyEdits.encodeValue(value);
  }

  /**
   * Hierarchical block path callback compatible with both `Schema.validate` and `Document.restructure`.
   */
  internal static function blockPaths():Block->String {
    return ComponentAssemblyEdits.blockPaths();
  }
}
