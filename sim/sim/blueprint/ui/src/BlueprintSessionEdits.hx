package materia.sim.blueprint.ui;

import haxeon.ui.hxon.HxonCodeState;
import std.schema.HxonSourceLinks;
import std.schema.HxonSourceLinks.HxonSourceLocation;
import materia.cad.Shape;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.AssemblyPatternOptions;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.cad.authoring.PurePartComponent;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportSummary;
import materia.sim.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import std.document.Block;
import std.document.Document;
import std.document.StructureEdit;
import std.expression.Expression;
import std.expression.Value;
import std.json.Json;
import std.text.StringBuilder;

/** Optional variant, parameter overrides, label, pose, and host inputs when adding a component occurrence. */
typedef AddComponentOptions = {
  ?variantName:String,
  ?inputs:Map<String, Value>,
  ?label:String,
  ?x:Float,
  ?y:Float,
  ?z:Float,
  ?yaw:Float,
  ?pitch:Float,
  ?roll:Float,
  ?host:Map<String, Value>
}

/** Optional metadata and alignment settings when snapping a fixed mate between two occurrence ports. */
typedef SnapMateOptions = {
  ?label:String,
  ?id:String,
  ?autoClearPose:Bool,
  ?align:String,
  ?roll:Float,
  ?offset:Array<Float>
}

/** Optional length, specification, and label metadata for an assembly service connection. */
typedef AddConnectionOptions = {
  ?length:String,
  ?spec:String,
  ?label:String
}

/** Optional unit, description, category, manufacturer, and target occurrence for a BOM item. */
typedef AddBomItemOptions = {
  ?unit:String,
  ?description:String,
  ?category:String,
  ?manufacturer:String,
  ?forOccurrence:String
}

/** An element picked on `shape`, the compiled solid of `blueprint`; an `Axis` pick indexes its axial face. */
typedef TopologyPick = {
  blueprint:Blueprint,
  shape:Shape,
  kind:TopologyKind,
  index:Int
}

/** Structured options for inserting a geometric or kinematic mate into `.assembly.hxon`. */
typedef AssemblyMateEditSpec = {
  final fromOccurrence:String;
  final fromPort:String;
  final toOccurrence:String;
  final toPort:String;
  final kind:String;
  ?label:String,
  ?id:String,
  ?align:String,
  ?explicitAlign:Bool,
  ?roll:Float,
  ?offset:Array<Float>,
  ?distance:Float,
  ?angle:Float,
  ?axis:String,
  ?min:Float,
  ?max:Float,
  ?value:Float,
  ?home:Float,
  ?autoClearPose:Bool
}

/**
 * Pure HXON source-navigation, unit-aware parameter parsing, port/pose queries, and structural
 * edit candidate helpers extracted from `BlueprintAssemblySession`.
 */
class BlueprintSessionEdits {
  /** Default host context values for inserting a blueprint that declares required host inputs. */
  public static function defaultHostInputs(descriptor:ComponentDescriptor):Null<Map<String, Value>> {
    var host:Null<Map<String, Value>> = null;
    for (spec in descriptor.hostInputs) {
      if (!spec.required) continue;
      final value:Null<Value> = switch spec.name {
        case "wallDepth": Value.Number(200.0, "length");
        default: spec.type.startsWith("quantity:")
          ? Value.Number(200.0, spec.type.removePrefix("quantity:")) : null;
      };
      if (value != null) {
        if (host == null) host = Map();
        host.set(spec.name, value);
      }
    }
    return host;
  }

  /**
   * Resolve exact HXON source location (`file`, `line`, `column`, `blockId`) for any assembly
   * `component`/`part`/`occurrence`/`mate`/`param`/`variant`/`use` `#id`, scene key, or parameter name.
   */
  public static function sourceLocation(current:EvaluatedAssembly, path:Null<String>,
      id:String):Null<HxonSourceLocation> {
    final clean = stripBlueprintPrefix(HxonSourceLinks.normalizeId(id));
    if (clean == "") return null;
    final doc = current.document;
    final direct = HxonSourceLinks.sourceLocation(doc, clean, path);
    if (direct != null) return direct;
    final param = current.param(clean);
    if (param != null) {
      if (param.id != null) {
        final byParamId = HxonSourceLinks.sourceLocation(doc, param.id, path);
        if (byParamId != null) return byParamId;
      }
      final paramBlock = findLabeledChild(doc, "param", param.name);
      if (paramBlock != null) return HxonSourceLinks.locationOfBlock(doc, paramBlock, path, param.name);
    }
    final useEntry = current.useByAlias(clean);
    if (useEntry != null) {
      final useBlock = findLabeledChild(doc, "use", useEntry.alias);
      if (useBlock != null) return HxonSourceLinks.locationOfBlock(doc, useBlock, path, useEntry.alias);
    }
    final dot = clean.splitOnce(".");
    if (dot != null && dot.before != "") return HxonSourceLinks.sourceLocation(doc, dot.before, path);
    return null;
  }

  /** Reverse lookup: authored HXON block `#id` (without `#`) covering 1-based `line`, or null. */
  public static function blockIdAtLine(current:EvaluatedAssembly, line:Int):Null<String> {
    return HxonSourceLinks.blockIdAtLine(current.document, line);
  }

  /** Focus an authored assembly `#id` in `codeState` against `source` without modifying the document. */
  public static function focusBlock(current:EvaluatedAssembly, path:Null<String>, source:String, id:String,
      codeState:Null<HxonCodeState>):Bool {
    final loc = sourceLocation(current, path, id);
    if (loc == null) return false;
    if (codeState != null) return codeState.focusLocation(source, loc);
    return true;
  }

  /** Parse raw inspector text for a component/variant parameter using `displayUnitSystem`. */
  public static function parseParameterText(current:EvaluatedAssembly, targetId:String, paramName:String,
      rawText:String, displayUnitSystem:DisplayUnitSystem):Result<Value, String> {
    final param = try ComponentAssembly.inspectParam(current, targetId, paramName);
    return BlueprintQuantityInput.parseParameterText(rawText, param, displayUnitSystem);
  }

  /** Parse raw inspector text for an occurrence host input using `displayUnitSystem`. */
  public static function parseHostParameterText(current:EvaluatedAssembly, occurrenceId:String, hostName:String,
      rawText:String, displayUnitSystem:DisplayUnitSystem):Result<Value, String> {
    final occ = current.occurrence(occurrenceId);
    if (occ == null) return Err('Unknown component #$occurrenceId');
    var hostType = "Any";
    for (spec in occ.descriptor.hostInputs) {
      if (spec.name == hostName) {
        hostType = spec.type;
        break;
      }
    }
    final currentVal = occ.resolvedHost.get(hostName);
    return BlueprintQuantityInput.parseTypedText(rawText, hostType, currentVal, displayUnitSystem);
  }

  /** Canonical map key for inline parameter validation errors. */
  public static function paramErrorKey(targetId:String, paramName:String):String {
    return '$targetId:$paramName';
  }

  /** Format a generic export outcome status line for `BlueprintAssemblySession.recordExportOutcome`. */
  public static function formatExportOutcome(summary:BlueprintExportSummary):String {
    return 'Exported ${summary.format.toUpperCase()} (${summary.bomLineCount} BOM lines, ${summary.byteSize} B) -> ${summary.outputPath}';
  }

  /** True when `errors` contains at least one stored parameter validation error. */
  public static function hasAnyParameterErrors(errors:Map<String, String>):Bool {
    for (_ in errors.keys()) return true;
    return false;
  }

  /** Build candidate `.assembly.hxon` pinning `#occurrenceId` at its current solved `BlueprintPose`. */
  public static function pinPoseCandidate(source:String, current:EvaluatedAssembly,
      occurrenceId:String):Result<String, String> {
    final occ = current.occurrence(occurrenceId);
    if (occ == null) return Err('Unknown component #$occurrenceId');
    final euler = occ.pose.toEulerDeg();
    final hasRot = Math.abs(euler.yaw) > 1e-6 || Math.abs(euler.pitch) > 1e-6 || Math.abs(euler.roll) > 1e-6;
    return hasRot
      ? ComponentAssembly.setPose(source, occurrenceId, occ.pose.ox, occ.pose.oy, occ.pose.oz, {
        yaw: euler.yaw,
        pitch: euler.pitch,
        roll: euler.roll
      })
      : ComponentAssembly.setPose(source, occurrenceId, occ.pose.ox, occ.pose.oy, occ.pose.oz);
  }

  /** Whether `#occurrenceId` is currently auto-positioned by mates rather than explicitly pinned. */
  public static function isAutoPosed(current:EvaluatedAssembly, occurrenceId:String):Bool {
    final occ = current.occurrence(occurrenceId);
    if (occ == null || occ.hasExplicitPose) return false;
    for (mate in current.mates) {
      final fromOcc = BlueprintJointPreview.splitPortRef(mate.from)?.occId;
      final toOcc = BlueprintJointPreview.splitPortRef(mate.to)?.occId;
      if (fromOcc == occurrenceId || toOcc == occurrenceId) return true;
    }
    return false;
  }

  /** All sorted `"occurrenceId.portName"` port references available on resolved occurrences. */
  public static function availablePortRefs(current:EvaluatedAssembly):Array<String> {
    final refs:Array<String> = [];
    for (occ in current.resolved) {
      final bp = occ.blueprint;
      if (bp == null) continue;
      for (port in bp.ports) {
        final ref = '${occ.id}.${port.name}';
        if (!refs.contains(ref)) refs.push(ref);
      }
    }
    refs.sort((a, b) -> std.Comparison.compare(a, b));
    return refs;
  }

  /** Resolve an occurrence's local port pose (`DatumFrame` first, falling back to compiled `TopologyAnchor`). */
  public static function resolvePortLocalPose(occ:ResolvedOccurrence, portName:String,
      compiled:Null<CompiledBlueprint>):Null<BlueprintPose> {
    final port = occ.blueprint?.port(portName);
    if (port != null) {
      if (port.anchor is DatumFrame(pose)) return pose;
    }
    return compiled?.port(portName)?.pose;
  }

  /** Resolve an occurrence's world-space port pose (`occ.pose * localPose`), or null if unresolved. */
  public static function resolvePortWorldPose(occ:ResolvedOccurrence, portName:String,
      compiled:Null<CompiledBlueprint>):Null<BlueprintPose> {
    final local = resolvePortLocalPose(occ, portName, compiled);
    return local == null ? null : occ.pose.compose(local);
  }

  /** Collect all resolved local port poses for `occ` (compiled `TopologyAnchor` overlaid with `DatumFrame`). */
  public static function resolvePortPosesForOccurrence(occ:ResolvedOccurrence,
      compiled:Null<CompiledBlueprint>):Map<String, BlueprintPose> {
    final out = Map<String, BlueprintPose>();
    if (compiled != null) {
      for (portName => resolvedPort in compiled.ports) {
        out.set(portName, resolvedPort.pose);
      }
    }
    final bp = occ.blueprint;
    if (bp != null) {
      for (bpPort in bp.ports) {
        if (bpPort.anchor is DatumFrame(pose)) {
          out.set(bpPort.name, pose);
        }
      }
    }
    return out;
  }

  /** Fill in session defaults (`assetStore`, `cache`) for `BlueprintIntegrityOptions`. */
  public static function resolveIntegrityOptions(options:Null<BlueprintIntegrityOptions>,
      assetStore:Null<AssetStore>,
      cache:CompiledBlueprintCache,
      externalFeature:Null<ExternalFeatureProvider>):BlueprintIntegrityOptions {
    if (options == null) return {assetStore: assetStore, cache: cache, externalFeature: externalFeature};
    if ((options.assetStore == null && assetStore != null) || options.cache == null
      || (options.externalFeature == null && externalFeature != null)) {
      return {
        contactTolerance: options.contactTolerance,
        overlapLimit: options.overlapLimit,
        meshOverlapLimit: options.meshOverlapLimit,
        floorZ: options.floorZ,
        allowedInterfaces: options.allowedInterfaces,
        assetStore: options.assetStore ?? assetStore,
        maxDepth: options.maxDepth,
        cache: options.cache ?? cache,
        externalFeature: options.externalFeature ?? externalFeature
      };
    }
    return options;
  }

  /** Add a declarative `block "pattern"` (`"linear"`, `"circular"`, or `"mirror"`) via canonical AST editing. */
  public static function addPattern(source:String, kind:String, sourceOccId:String,
      ?options:AssemblyPatternOptions):Result<{
        id:String,
        source:String
      }, String> {
    return ComponentAssembly.addPattern(source, kind, sourceOccId, options);
  }

  /** Remove a declarative `block "pattern"` by its `#id` (or matching label). */
  public static function removePattern(source:String, patternId:String):Result<String, String> {
    return ComponentAssembly.removePattern(source, patternId);
  }

  /**
   * Insert a geometric or kinematic `mate` block into `.assembly.hxon` via canonical AST editing,
   * preserving formatting and optionally writing `distance`, `angle`, explicit `align`, and
   * clearing the target occurrence's manual pose when ungrounded and not yet constrained.
   */
  public static function addAssemblyMate(source:String, spec:AssemblyMateEditSpec):Result<{
    id:String,
    source:String,
    poseCleared:Bool
  }, String> {
    final fromOcc = spec.fromOccurrence.trim();
    final toOcc = spec.toOccurrence.trim();
    if (fromOcc == "" || toOcc == "") return Err("Mate endpoints must specify occurrence IDs");
    if (fromOcc == toOcc) return Err('Cannot mate occurrence #$fromOcc to itself');

    final docBefore = try Document.parse(source).mapErr(e -> e.describe(source));
    if (docBefore.roots.length != 1 || docBefore.roots[0].kind != "assembly") {
      return Err("Expected one assembly root block");
    }
    final toBlk = docBefore.byId(toOcc);
    if (toBlk == null || toBlk.kind != "component") return Err('Unknown component #$toOcc');

    var alreadyConstrainedTo = false;
    var hasOppositeMate = false;
    for (child in docBefore.roots[0].children) {
      if (child.kind != "mate") continue;
      final existingTo = literalStringField(child, "to");
      final existingFrom = literalStringField(child, "from");
      final toRef = existingTo == null ? null : BlueprintJointPreview.splitPortRef(existingTo);
      final fromRef = existingFrom == null ? null : BlueprintJointPreview.splitPortRef(existingFrom);
      if (toRef != null && toRef.occId == toOcc) alreadyConstrainedTo = true;
      if (fromRef != null && toRef != null && fromRef.occId == toOcc && toRef.occId == fromOcc) {
        hasOppositeMate = true;
      }
    }

    final explicitlyGrounded = literalBoolField(toBlk, "grounded") == true;
    var toHasPose = false;
    for (fieldName in ["x", "y", "z", "yaw", "pitch", "roll"]) {
      if (toBlk.field(fieldName) != null) {
        toHasPose = true;
        break;
      }
    }

    final normKind = spec.kind.trim().toLowerCase();
    final added = try ComponentAssembly.addMate(source, fromOcc, spec.fromPort, toOcc, spec.toPort, {
      kind: normKind,
      label: spec.label,
      id: spec.id,
      axis: spec.axis,
      min: spec.min,
      max: spec.max,
      value: spec.value,
      home: spec.home,
      align: spec.align,
      roll: spec.roll,
      offset: spec.offset
    });

    var doc = try Document.parse(added.source).mapErr(e -> e.describe(added.source));
    var mutatedFields = false;
    final normAlign = spec.align?.trim()?.toLowerCase();
    if (spec.explicitAlign == true && normAlign == "coincident") {
      final mateBlk = doc.byId(added.id);
      if (mateBlk != null) {
        doc = switch doc.setField(mateBlk, "align", '"coincident"') {
          case Ok(next): next;
          case Err(problem): return Err(problem.describe(doc.source));
        };
        mutatedFields = true;
      }
    }
    final rawDistance = spec.distance;
    if (rawDistance != null && Math.isFinite(rawDistance) && (normKind == "distance" || normKind == "planar")) {
      final mateBlk = doc.byId(added.id);
      if (mateBlk != null) {
        final distVal = normKind == "distance" ? Math.abs(rawDistance) : rawDistance;
        doc = switch doc.setField(mateBlk, "distance", formatNumber(distVal) + "mm") {
          case Ok(next): next;
          case Err(problem): return Err(problem.describe(doc.source));
        };
        mutatedFields = true;
      }
    }
    final rawAngle = spec.angle;
    if (rawAngle != null && Math.isFinite(rawAngle) && normKind == "angle") {
      final mateBlk = doc.byId(added.id);
      if (mateBlk != null) {
        doc = switch doc.setField(mateBlk, "angle", formatNumber(rawAngle) + "deg") {
          case Ok(next): next;
          case Err(problem): return Err(problem.describe(doc.source));
        };
        mutatedFields = true;
      }
    }
    if (mutatedFields) {
      _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), assemblyBlockPaths());
    }

    final autoClear = spec.autoClearPose ?? true;
    final shouldClear = autoClear && !explicitlyGrounded && toHasPose && !alreadyConstrainedTo && !hasOppositeMate;
    if (!shouldClear) {
      return Ok({id: added.id, source: doc.source, poseCleared: false});
    }
    final cleared = try ComponentAssembly.clearPose(doc.source, toOcc);
    return Ok({id: added.id, source: cleared, poseCleared: true});
  }

  /**
   * Synthesize a clean `TopologyAnchor` `port` block inside a `.part.hxon` document via AST editing
   * (`std.document.Document.restructure`) and validate it with `PurePartComponent.describe`. The port selects the
   * picked element by its persistent name with geometric hints, or by index when it has no strong name of its own.
   */
  public static function synthesizeTopologyPortInPartAst(partSource:String, componentId:String, version:String,
      portName:String, pick:TopologyPick):Result<{
        source:String,
        descriptor:ComponentDescriptor
      }, String> {
    final cleanName = portName.trim();
    if (cleanName == "") return Err("Synthesized port name must not be empty");

    final doc = try Document.parse(partSource).mapErr(e -> e.describe(partSource));
    if (doc.roots.length != 1 || doc.roots[0].kind != "part") {
      return Err('Part "$componentId" expected one part root block');
    }
    final root = doc.roots[0];
    for (child in root.children) {
      if (child.kind == "port" && child.labels.length > 0 && child.labels[0] == cleanName) {
        final existingDesc = try PurePartComponent.describe(componentId, partSource, version);
        return Ok({source: partSource, descriptor: existingDesc});
      }
    }

    var hasIndexPorts = false;
    for (child in root.children) {
      if (child.kind == "port" && (literalStringField(child, "selector") ?? "").trim().startsWith("index:"))
        hasIndexPorts = true;
    }
    final selector = BlueprintCompiler.captureTopologySelector(pick.blueprint, pick.shape, pick.kind, pick.index,
      hasIndexPorts);
    final anchorName = switch pick.kind {
      case Axis: "axis";
      case Edge: "edge";
      case Face | Vertex | Point: "face";
    };
    final buf = StringBuilder();
    buf.append('port ${Json.print(Text(cleanName))} {\n');
    buf.append('  kind = "cadkit.frame"\n');
    buf.append('  anchor = ${Json.print(Text(anchorName))}\n');
    buf.append('  selector = ${Json.print(Text(selector))}\n');
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], partBlockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(partSource));
    };
    final descriptor = try PurePartComponent.describe(componentId, nextDoc.source, version);
    return Ok({source: nextDoc.source, descriptor: descriptor});
  }

  /**
   * Wrap a non-HXON (`Code` / `Features`) `ComponentDescriptor` so its built `Blueprint` includes
   * a synthesized `TopologyAnchor` port (without mutating the original descriptor).
   */
  public static function wrapDescriptorWithTopologyPort(base:ComponentDescriptor,
      port:BlueprintPort):ComponentDescriptor {
    final inputs = [for (spec in base.inputs) spec];
    final hostInputs = [for (spec in base.hostInputs) spec];
    return ComponentDescriptor({
      id: base.id,
      label: base.label,
      version: base.version,
      sourceKind: base.sourceKind
    }, inputs, hostInputs, (authored, host) -> {
      final bp = try base.build(authored, host);
      for (existing in bp.ports) {
        if (existing.name == port.name) return Ok(bp);
      }
      final nextPorts = [for (p in bp.ports) p];
      nextPorts.push(port);
      return Ok(Blueprint(bp.componentId, bp.version, bp.body, nextPorts, bp.facets, bp.findings, bp.assets));
    }, (authored, host) -> base.describe(authored, host));
  }

  /** Build a fresh scoped `ComponentRegistry` replacing the descriptor matching `(replacement.id, replacement.version)`. */
  public static function replaceComponentInRegistry(registry:ComponentRegistry,
      replacement:ComponentDescriptor):Result<ComponentRegistry, String> {
    final next = ComponentRegistry(registry.partFormat);
    var replaced = false;
    for (desc in registry.list()) {
      if (desc.id == replacement.id && desc.version == replacement.version) {
        _ = try next.register(replacement);
        replaced = true;
      } else {
        _ = try next.register(desc);
      }
    }
    if (!replaced) _ = try next.register(replacement);
    return Ok(next);
  }

  static function assemblyBlockPaths():(Block) -> String {
    return block -> block.id ?? '${block.kind}_at_${block.start}';
  }

  static function partBlockPaths():(Block) -> String {
    return block -> block.id ?? '${block.kind}_at_${block.start}';
  }

  static function literalStringField(block:Block, name:String):Null<String> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Text(s): s;
      case Reference(id): id;
      default: null;
    };
  }

  static function literalBoolField(block:Block, name:String):Null<Bool> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Boolean(b): b;
      default: null;
    };
  }

  static function formatNumber(n:Float):String {
    return BlueprintQuantityInput.formatNumber(n, 6);
  }

  static function stripBlueprintPrefix(raw:String):String {
    if (raw.startsWith(BlueprintScene.OBJECT_PREFIX)) return raw.removePrefix(BlueprintScene.OBJECT_PREFIX);
    if (raw.startsWith(BlueprintScene.VARIANT_PREFIX)) return raw.removePrefix(BlueprintScene.VARIANT_PREFIX);
    if (raw.startsWith(BlueprintScene.UNRESOLVED_PREFIX)) return raw.removePrefix(BlueprintScene.UNRESOLVED_PREFIX);
    return raw;
  }

  static function findLabeledChild(doc:Document, kind:String, label:String):Null<Block> {
    for (root in doc.roots) {
      for (child in root.children) {
        if (child.kind == kind && child.labels.length > 0 && child.labels[0] == label) return child;
      }
    }
    return null;
  }
}
