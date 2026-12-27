package simkit.blueprint.ui;

import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportSummary;
import simkit.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import app.core.hxon.HxonCodeState;
import app.core.hxon.HxonSourceLinks;
import app.core.hxon.HxonSourceLinks.HxonSourceLocation;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.AssetStore;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import cadkit.parametric.CompiledBlueprintCache;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import std.expression.Value;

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
    if (codeState != null) return HxonSourceLinks.focusLocation(codeState, source, loc);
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
      cache:CompiledBlueprintCache):BlueprintIntegrityOptions {
    if (options == null) return {assetStore: assetStore, cache: cache};
    if ((options.assetStore == null && assetStore != null) || options.cache == null) {
      return {
        contactTolerance: options.contactTolerance,
        overlapLimit: options.overlapLimit,
        meshOverlapLimit: options.meshOverlapLimit,
        floorZ: options.floorZ,
        allowedInterfaces: options.allowedInterfaces,
        assetStore: options.assetStore ?? assetStore,
        maxDepth: options.maxDepth,
        cache: options.cache ?? cache
      };
    }
    return options;
  }

  static function stripBlueprintPrefix(raw:String):String {
    if (raw.startsWith(BlueprintScene.OBJECT_PREFIX)) return raw.removePrefix(BlueprintScene.OBJECT_PREFIX);
    if (raw.startsWith(BlueprintScene.VARIANT_PREFIX)) return raw.removePrefix(BlueprintScene.VARIANT_PREFIX);
    if (raw.startsWith(BlueprintScene.UNRESOLVED_PREFIX)) return raw.removePrefix(BlueprintScene.UNRESOLVED_PREFIX);
    return raw;
  }

  static function findLabeledChild(doc:std.document.Document, kind:String, label:String):Null<std.document.Block> {
    for (root in doc.roots) {
      for (child in root.children) {
        if (child.kind == kind && child.labels.length > 0 && child.labels[0] == label) return child;
      }
    }
    return null;
  }
}
