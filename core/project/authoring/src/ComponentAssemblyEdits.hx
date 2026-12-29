package materia.project.authoring;

import materia.component.ComponentRegistry;
import materia.component.TypeFamily;
import materia.project.authoring.ComponentAssembly.AssemblyBomItemOptions;
import materia.project.authoring.ComponentAssembly.AssemblyComponentOptions;
import materia.project.authoring.ComponentAssembly.AssemblyConnectionEndpoints;
import materia.project.authoring.ComponentAssembly.AssemblyConnectionOptions;
import materia.project.authoring.ComponentAssembly.AssemblyMateOptions;
import materia.project.authoring.ComponentAssembly.AssemblyPatternOptions;
import materia.project.authoring.ComponentAssembly.AssemblyPoseRotation;
import materia.project.authoring.ComponentAssembly.AssemblySnapMateOptions;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.document.StructureEdit;
import std.expression.Expression;
import std.expression.Value;
import std.json.Json;
import std.text.Format;
import std.text.StringBuilder;

/**
 * Source-preserving HXON document mutations, value encoding, and block-path helpers
 * for `ComponentAssembly`.
 */
internal class ComponentAssemblyEdits {
  internal static function applyParams(source:String, params:Map<String, Value>):Result<String, String> {
    return applyParamsWithDimensions(source, params, null);
  }

  internal static function applyParamsWithDimensions(source:String, params:Map<String, Value>,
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

  internal static function insertComponent(source:String, registry:ComponentRegistry, componentId:String, label:String,
      ?options:InsertComponentOptions):Result<{
        id:String,
        alias:String,
        source:String
      }, String> {
    if (label.trim() == "") return Err("Component label must not be empty");
    final opts = options ?? InsertComponentOptions();
    final descriptor = try registry.resolve(componentId, opts.version);
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];

    final pinVersion = (opts.version != null && opts.version.trim() != "") ? opts.version : descriptor.version;
    final pinSha = (opts.sha256 != null && opts.sha256.trim() != "") ? opts.sha256 : null;

    // Inspect existing `use` declarations.
    final existingUses = Map<String, {componentId:String, version:Null<String>}>();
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
          || (existing.version != null && existing.version != "" && existing.version != pinVersion)) {
          return Err('Alias "$alias" is already bound to "${existing.componentId}"');
        }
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
      final useBuf = StringBuilder();
      useBuf.append('use ${Json.print(Text(alias))} {\n');
      useBuf.append('  component = ${Json.print(Text(descriptor.id))}\n');
      useBuf.append('  version = ${Json.print(Text(pinVersion))}\n');
      if (pinSha != null) useBuf.append('  sha256 = ${Json.print(Text(pinSha))}\n');
      useBuf.append('}');
      edits.push(Insert(root, useBuf.toString()));
    }

    final compBuf = StringBuilder();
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok({id: occId, alias: alias, source: nextDoc.source});
  }

  internal static function addComponent(source:String, id:String, alias:String,
      ?options:AssemblyComponentOptions):Result<String, String> {
    final variantName = options?.variantName;
    final inputs = options?.inputs;
    final label = options?.label;
    final x = options?.x ?? 0.0;
    final y = options?.y ?? 0.0;
    final z = options?.z ?? 0.0;
    final yaw = options?.yaw ?? 0.0;
    final pitch = options?.pitch ?? 0.0;
    final roll = options?.roll ?? 0.0;
    final host = options?.host;
    if (!isValidBlockId(id)) return Err('Invalid component ID "$id"');
    final cleanAlias = alias.trim();
    if (cleanAlias == "") return Err("Component alias must not be empty");
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)
      || !Math.isFinite(yaw) || !Math.isFinite(pitch) || !Math.isFinite(roll)) {
      return Err("Component pose coordinates must be finite numbers");
    }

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
    final compBuf = StringBuilder();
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function setFlexible(source:String, occurrenceId:String, flexible:Bool):Result<String, String> {
    if (occurrenceId.trim() == "") return Err("Component ID must not be empty");
    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final blk = doc.byId(occurrenceId);
    if (blk == null || blk.kind != "component") return Err('Unknown component #$occurrenceId');
    doc = switch doc.setField(blk, "flexible", flexible ? "true" : "false") {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(doc.source));
    };
    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), blockPaths());
    return Ok(doc.source);
  }

  internal static function setJointOverrides(source:String, occurrenceId:String,
      overrides:Map<String, Float>):Result<String, String> {
    if (occurrenceId.trim() == "") return Err("Component ID must not be empty");
    final keys = sortedKeys(overrides);
    for (k in keys) {
      final v = overrides.get(k);
      if (v == null || !Math.isFinite(v)) return Err('Joint override "$k" must be a finite number');
    }
    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    var blk = doc.byId(occurrenceId);
    if (blk == null || blk.kind != "component") return Err('Unknown component #$occurrenceId');
    doc = switch doc.setField(blk, "flexible", "true") {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(doc.source));
    };
    blk = doc.byId(occurrenceId);
    if (blk == null) return Err('Unknown component #$occurrenceId');
    if (keys.length == 0) {
      final existing = blk.field("joint_overrides");
      if (existing != null) doc = try removeFieldCleanly(doc, existing);
    } else {
      final parts:Array<String> = [];
      for (k in keys) {
        final v = overrides.get(k);
        if (v == null) continue;
        parts.push('$k = ${formatNumber(v)}');
      }
      doc = switch doc.setField(blk, "joint_overrides", '{ ${parts.join(", ")} }') {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
    }
    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), blockPaths());
    return Ok(doc.source);
  }

  internal static function addPattern(source:String, kind:String, sourceOccId:String,
      ?options:AssemblyPatternOptions):Result<{
        id:String,
        source:String
      }, String> {
    final normKind = kind.trim().toLowerCase();
    if (normKind != "linear" && normKind != "circular" && normKind != "mirror")
      return Err('Invalid pattern kind "$kind" (expected "linear", "circular", or "mirror")');
    final cleanSource = sourceOccId.trim();
    if (cleanSource == "") return Err("Pattern source occurrence ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final root = doc.roots[0];
    final sourceBlk = doc.byId(cleanSource);
    if (sourceBlk == null || sourceBlk.kind != "component")
      return Err('Unknown source component #$cleanSource');

    final optId = options?.id;
    final patId = if (optId != null) {
      if (!isValidBlockId(optId)) return Err('Invalid pattern ID "$optId"');
      if (doc.byId(optId) != null) return Err('Duplicate block ID #$optId');
      optId;
    } else {
      freshId(doc, "pat");
    };
    final optLabel = options?.label;
    final patLabel = (optLabel != null && optLabel.trim() != "") ? optLabel.trim() : patId;

    final buf = StringBuilder();
    buf.append('pattern ${Json.print(Text(patLabel))} #$patId {\n');
    buf.append('  kind = ${Json.print(Text(normKind))}\n');
    buf.append('  source = ${Json.print(Text(cleanSource))}\n');
    if (normKind == "linear" || normKind == "circular") {
      final count = options?.count ?? 2;
      if (count < 1) return Err("Pattern count must be >= 1");
      buf.append('  count = $count\n');
    }
    if (normKind == "linear") {
      final sp = options?.spacingMm ?? 0.0;
      if (!Math.isFinite(sp)) return Err("Pattern spacing must be finite");
      buf.append('  spacing = ${formatNumber(sp)}mm\n');
      final ax = options?.axis;
      if (ax != null && ax.length == 3) {
        buf.append('  axis = [${formatNumber(ax[0])}, ${formatNumber(ax[1])}, ${formatNumber(ax[2])}]\n');
      }
      final count2 = options?.count2 ?? 1;
      if (count2 > 1) {
        final sp2 = options?.spacing2Mm ?? 0.0;
        buf.append('  count2 = $count2\n');
        buf.append('  spacing2 = ${formatNumber(sp2)}mm\n');
        final ax2 = options?.axis2;
        if (ax2 != null && ax2.length == 3) {
          buf.append('  axis2 = [${formatNumber(ax2[0])}, ${formatNumber(ax2[1])}, ${formatNumber(ax2[2])}]\n');
        }
      }
    } else if (normKind == "circular") {
      final ctr = options?.centerMm;
      if (ctr != null && ctr.length == 3) {
        buf.append('  center = [${formatNumber(ctr[0])}mm, ${formatNumber(ctr[1])}mm, ${formatNumber(ctr[2])}mm]\n');
      }
      final ax = options?.axis;
      if (ax != null && ax.length == 3) {
        buf.append('  axis = [${formatNumber(ax[0])}, ${formatNumber(ax[1])}, ${formatNumber(ax[2])}]\n');
      }
      final stepDeg = options?.angleStepDeg;
      if (stepDeg != null) {
        buf.append('  angle_step = ${formatNumber(stepDeg)}deg\n');
      } else {
        final totDeg = options?.totalAngleDeg ?? 360.0;
        buf.append('  total_angle = ${formatNumber(totDeg)}deg\n');
      }
      final rotInst = options?.rotateInstances ?? true;
      if (!rotInst) buf.append('  rotate_instances = false\n');
    } else {
      final po = options?.planeOriginMm ?? [0.0, 0.0, 0.0];
      final pn = options?.planeNormal ?? [1.0, 0.0, 0.0];
      buf.append('  plane_origin = [${formatNumber(po[0])}mm, ${formatNumber(po[1])}mm, ${formatNumber(po[2])}mm]\n');
      buf.append('  plane_normal = [${formatNumber(pn[0])}, ${formatNumber(pn[1])}, ${formatNumber(pn[2])}]\n');
    }
    final skip = options?.skip;
    if (skip != null && skip.length > 0) {
      buf.append('  skip = [${[for (s in skip) '$s'].join(", ")}]\n');
    }
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok({id: patId, source: nextDoc.source});
  }

  internal static function removePattern(source:String, id:String):Result<String, String> {
    if (id.trim() == "") return Err("Pattern ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = findTopLevelByIdOrLabel(doc, "pattern", id);
    if (target == null) return Err('Unknown pattern #$id');
    final nextDoc = switch doc.restructure([Delete(target)], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function removeComponent(source:String, id:String,
      pruneReferences:Bool = true):Result<String, String> {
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function setPose(source:String, occurrenceId:String, x:Float, y:Float, z:Float,
      ?rotation:AssemblyPoseRotation):Result<String, String> {
    final yaw = rotation?.yaw;
    final pitch = rotation?.pitch;
    final roll = rotation?.roll;
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z))
      return Err("Component position must be finite numbers");
    if ((yaw != null && !Math.isFinite(yaw)) || (pitch != null && !Math.isFinite(pitch))
      || (roll != null && !Math.isFinite(roll))) {
      return Err("Component rotation must be finite numbers");
    }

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

    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), blockPaths());
    return Ok(doc.source);
  }

  internal static function setGrounded(source:String, occurrenceId:String, grounded:Bool):Result<String, String> {
    if (occurrenceId.trim() == "") return Err("Component ID must not be empty");
    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final blk = doc.byId(occurrenceId);
    if (blk == null || blk.kind != "component") return Err('Unknown component #$occurrenceId');
    doc = switch doc.setField(blk, "grounded", grounded ? "true" : "false") {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(doc.source));
    };
    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), blockPaths());
    return Ok(doc.source);
  }

  static final POSE_FIELDS:ReadonlyArray<String> = ["x", "y", "z", "yaw", "pitch", "roll"];

  internal static function clearPose(source:String, occurrenceId:String):Result<String, String> {
    if (occurrenceId.trim() == "") return Err("Component ID must not be empty");
    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final initial = doc.byId(occurrenceId);
    if (initial == null || initial.kind != "component") return Err('Unknown component #$occurrenceId');

    var changed = false;
    for (fieldName in POSE_FIELDS) {
      final blk = doc.byId(occurrenceId);
      if (blk == null || blk.kind != "component") return Err('Unknown component #$occurrenceId');
      final existing = blk.field(fieldName);
      if (existing == null) continue;
      doc = try removeFieldCleanly(doc, existing);
      changed = true;
    }
    if (!changed) return Ok(source);

    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), blockPaths());
    return Ok(doc.source);
  }

  static function removeFieldCleanly(doc:Document, field:std.document.Field):Result<Document, String> {
    final text = doc.source;
    final bytes = text.utf8Bytes();
    final len = bytes.length;

    // Scan backward to start of line over spaces/tabs only.
    var lineStart = field.keyStart;
    while (lineStart > 0 && (bytes.get(lineStart - 1) == 32 || bytes.get(lineStart - 1) == 9)) lineStart--;
    final atLineStart = lineStart == 0 || bytes.get(lineStart - 1) == 10 || bytes.get(lineStart - 1) == 13;

    // Scan forward to end of line over spaces/tabs only.
    var lineEnd = field.end;
    while (lineEnd < len && (bytes.get(lineEnd) == 32 || bytes.get(lineEnd) == 9)) lineEnd++;
    var atLineEnd = false;
    if (lineEnd == len) {
      atLineEnd = true;
    } else if (bytes.get(lineEnd) == 10) {
      lineEnd++;
      atLineEnd = true;
    } else if (bytes.get(lineEnd) == 13) {
      lineEnd++;
      if (lineEnd < len && bytes.get(lineEnd) == 10) lineEnd++;
      atLineEnd = true;
    }

    if (atLineStart && atLineEnd) {
      final before = text.slice(text.startIndex(), bytes.textIndex(lineStart));
      final after = text.slice(bytes.textIndex(lineEnd));
      return switch doc.withSource(before + after) {
        case Ok(next): Ok(next);
        case Err(problem): Err(problem.describe(doc.source));
      };
    }

    return switch doc.removeField(field) {
      case Ok(next): Ok(next);
      case Err(problem): Err(problem.describe(doc.source));
    };
  }

  internal static function snapMate(source:String, fromInstance:String, fromPort:String, toInstance:String,
      toPort:String, ?options:AssemblySnapMateOptions):Result<{
        id:String,
        source:String,
        poseCleared:Bool
      }, String> {
    final label = options?.label;
    final id = options?.id;
    final autoClearPose = options?.autoClearPose ?? true;
    final align = options?.align;
    final roll = options?.roll;
    final offset = options?.offset;
    final fromOcc = fromInstance.trim();
    final toOcc = toInstance.trim();
    _ = try formatPortRef(fromOcc, fromPort, "from");
    _ = try formatPortRef(toOcc, toPort, "to");
    if (fromOcc == toOcc) return Err('Cannot snap mate occurrence #$fromOcc to itself');

    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final fromBlk = doc.byId(fromOcc);
    if (fromBlk == null || fromBlk.kind != "component") return Err('Unknown component #$fromOcc');
    final toBlk = doc.byId(toOcc);
    if (toBlk == null || toBlk.kind != "component") return Err('Unknown component #$toOcc');

    var alreadyConstrainedTo = false;
    var hasOppositeMate = false;
    for (child in doc.roots[0].children) {
      if (child.kind != "mate") continue;
      final existingTo = literalStringField(child, "to");
      final existingFrom = literalStringField(child, "from");
      final toRef = existingTo == null ? null : ComponentAssemblyEval.splitPortRef(existingTo);
      final fromRef = existingFrom == null ? null : ComponentAssemblyEval.splitPortRef(existingFrom);
      if (toRef != null && toRef.occId == toOcc) alreadyConstrainedTo = true;
      if (fromRef != null && toRef != null && fromRef.occId == toOcc && toRef.occId == fromOcc)
        hasOppositeMate = true;
    }

    var toHasPose = false;
    for (fieldName in POSE_FIELDS) {
      if (toBlk.field(fieldName) != null) {
        toHasPose = true;
        break;
      }
    }

    final added = try addMate(source, fromOcc, fromPort, toOcc, toPort, {
      kind: "fixed",
      label: label,
      id: id,
      align: align,
      roll: roll,
      offset: offset
    });
    final shouldClear = autoClearPose && toHasPose && !alreadyConstrainedTo && !hasOppositeMate;
    if (!shouldClear) return Ok({id: added.id, source: added.source, poseCleared: false});

    final cleared = try clearPose(added.source, toOcc);
    return Ok({id: added.id, source: cleared, poseCleared: true});
  }

  internal static function setMateValues(source:String, overrides:Map<String, Float>):Result<String, String> {
    final keys = sortedKeys(overrides);
    if (keys.length == 0) return Ok(source);
    for (k in keys) {
      final v = overrides.get(k);
      if (v == null || !Math.isFinite(v)) return Err('Joint value for "$k" must be a finite number');
    }

    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");

    final matched = Map<String, Bool>();
    final mateCount = [for (c in doc.roots[0].children) if (c.kind == "mate") c].length;
    for (mateIdx in 0...mateCount) {
      final mates = [for (c in doc.roots[0].children) if (c.kind == "mate") c];
      if (mateIdx >= mates.length) break;
      final blk = mates[mateIdx];
      final rawKind = (literalStringField(blk, "kind") ?? "fixed").trim().toLowerCase();
      final isKin = rawKind == "prismatic" || rawKind == "revolute" || rawKind == "continuous";
      final rawTo = literalStringField(blk, "to") ?? "";
      final toOcc = ComponentAssemblyEval.occurrenceIdFromPortRef(rawTo);
      final mateLabel = blk.labels.length > 0 ? blk.labels[0] : "";

      var usedKey:Null<String> = null;
      var nextVal:Null<Float> = null;
      if (blk.id != null && overrides.exists(blk.id)) {
        usedKey = blk.id;
        nextVal = overrides.get(blk.id);
      } else if (toOcc != null && overrides.exists(toOcc)) {
        usedKey = toOcc;
        nextVal = overrides.get(toOcc);
      } else if (mateLabel.trim() != "" && overrides.exists(mateLabel)) {
        usedKey = mateLabel;
        nextVal = overrides.get(mateLabel);
      }
      if (usedKey == null || nextVal == null) continue;
      if (!isKin) return Err('Mate "$usedKey" is not kinematic (kind="$rawKind")');
      matched.set(usedKey, true);

      final existing = blk.field("value");
      if (existing != null && !isLiteral(existing.expression))
        return Err('Cannot overwrite formula for "value" on mate "$usedKey"; edit the expression in HXON');

      final suffix = rawKind == "prismatic" ? "mm" : "deg";
      final encoded = formatNumber(nextVal) + suffix;
      doc = switch doc.setField(blk, "value", encoded) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
    }

    for (k in keys) {
      if (!matched.exists(k)) return Err('Unknown kinematic mate "$k"');
    }

    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(), blockPaths());
    return Ok(doc.source);
  }

  internal static function addMate(source:String, fromInstance:String, fromPort:String, toInstance:String,
      toPort:String, ?options:AssemblyMateOptions):Result<{
        id:String,
        source:String
      }, String> {
    final kind = options?.kind ?? "fixed";
    final label = options?.label;
    final id = options?.id;
    final axis = options?.axis;
    final min = options?.min;
    final max = options?.max;
    final value = options?.value;
    final home = options?.home;
    final align = options?.align;
    final roll = options?.roll;
    final offset = options?.offset;
    final fromRef = try formatPortRef(fromInstance, fromPort, "from");
    final toRef = try formatPortRef(toInstance, toPort, "to");
    final cleanKind = kind.trim();
    if (cleanKind == "") return Err("Mate kind must not be empty");
    if ((min != null && !Math.isFinite(min)) || (max != null && !Math.isFinite(max))
      || (value != null && !Math.isFinite(value)) || (home != null && !Math.isFinite(home))) {
      return Err("Mate kinematic bounds and coordinates must be finite numbers");
    }
    var normAlign:Null<String> = null;
    if (align != null && align.trim() != "") {
      final candidate = align.trim().toLowerCase();
      if (candidate != "coincident" && candidate != "face_to_face")
        return Err('Invalid mate align "$align" (expected "coincident" or "face_to_face")');
      normAlign = candidate;
    }
    if (roll != null && !Math.isFinite(roll)) return Err("Mate roll must be a finite number");
    if (offset != null) {
      if (offset.length != 3 || !Math.isFinite(offset[0]) || !Math.isFinite(offset[1]) || !Math.isFinite(offset[2]))
        return Err("Mate offset must be a 3-element vector of finite lengths");
    }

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

    final buf = StringBuilder();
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
    if (normAlign != null && normAlign != "coincident") buf.append('  align = ${Json.print(Text(normAlign))}\n');
    if (roll != null && Math.abs(roll) > 1e-9) buf.append('  roll = ${formatNumber(roll)}deg\n');
    if (offset != null && (Math.abs(offset[0]) > 1e-9 || Math.abs(offset[1]) > 1e-9 || Math.abs(offset[2]) > 1e-9)) {
      buf.append('  offset = [${formatNumber(offset[0])}mm, ${formatNumber(offset[1])}mm, ${formatNumber(offset[2])}mm]\n');
    }
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok({id: mateId, source: nextDoc.source});
  }

  internal static function removeMate(source:String, index:Int):Result<String, String> {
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function removeMateById(source:String, id:String):Result<String, String> {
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function removeMateByEndpoints(source:String, fromInstance:String, fromPort:String,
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function addConnectionBetween(source:String, id:String, endpoints:AssemblyConnectionEndpoints,
      kind:String, ?options:AssemblyConnectionOptions):Result<{
        id:String,
        source:String
      }, String> {
    final length = options?.length;
    final spec = options?.spec;
    final label = options?.label;
    final fromRef = try formatPortRef(endpoints.fromInstance, endpoints.fromPort, "from");
    final toRef = try formatPortRef(endpoints.toInstance, endpoints.toPort, "to");
    final parsedLength:Null<Float> = if (length != null && length.trim() != "") {
      try parseLengthMm(length);
    } else {
      null;
    }
    final displayLabel = (label != null && label.trim() != "") ? label.trim() : id;
    return addConnection(source, displayLabel, kind, fromRef, toRef, {
      spec: spec,
      lengthMm: parsedLength,
      id: id
    });
  }

  internal static function removeConnection(source:String, id:String):Result<String, String> {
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function removeBomItem(source:String, id:String):Result<String, String> {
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function parseLengthMm(text:String):Result<Float, String> {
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

  internal static function setInput(source:String, targetId:String, paramName:String,
      value:Null<Value>):Result<String, String> {
    return editChildAssignment(source, targetId, "set", paramName, value, true);
  }

  internal static function setHostInput(source:String, occurrenceId:String, hostName:String,
      value:Null<Value>):Result<String, String> {
    return editChildAssignment(source, occurrenceId, "host", hostName, value, false);
  }

  internal static function addConnection(source:String, label:String, kind:String, from:String, to:String,
      ?options:AssemblyConnectionOptions):Result<{
        id:String,
        source:String
      }, String> {
    final spec = options?.spec;
    final lengthMm = options?.lengthMm;
    final id = options?.id;
    if (label.trim() == "") return Err("Connection label must not be empty");
    if (kind.trim() == "") return Err("Connection kind must not be empty");
    if (ComponentAssemblyEval.splitPortRef(from) == null)
      return Err('Invalid connection "from" port reference "$from"');
    if (ComponentAssemblyEval.splitPortRef(to) == null) return Err('Invalid connection "to" port reference "$to"');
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

    final buf = StringBuilder();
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok({id: connId, source: nextDoc.source});
  }

  internal static function addBomItem(source:String, description:String, partNumber:String, quantity:Float = 1.0,
      ?options:AssemblyBomItemOptions):Result<{
        id:String,
        source:String
      }, String> {
    final unit = options?.unit ?? "ea";
    final category = options?.category ?? "consumable";
    final manufacturer = options?.manufacturer;
    final forOccurrence = options?.forOccurrence;
    final id = options?.id;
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

    final buf = StringBuilder();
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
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
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(), blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function makeUnique(source:String, occurrenceId:String, newVariantId:String,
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

    final buf = StringBuilder();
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
    _ = try ComponentAssembly.schema().validate(linked, ComponentAssembly.context(), blockPaths());
    return Ok(linked.source);
  }

  internal static function encodeValue(value:Value):Result<String, String> {
    return switch value {
      case Text(s): Ok(Json.print(Text(s)));
      case Nil: Ok("null");
      case Boolean(b): Ok(b ? "true" : "false");
      case Number(n, dimension):
        if (!Math.isFinite(n)) return Err("Expected a finite number");
        final suffix = dimension == "" ? "" : ComponentAssembly.canonicalUnit(dimension);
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
  internal static function blockPaths():(Block) -> String {
    final cache = Map<Block, String>();
    return block -> {
      if (block.kind == "assembly") {
        cache.set(block, "assembly");
        final usedTop = Map<String, Bool>();
        for (child in block.children) {
          var prefix = topLevelPath(child);
          if (usedTop.exists(prefix)) prefix = prefix + "_dup_" + child.start;
          usedTop.set(prefix, true);
          cache.set(child, prefix);
          final usedGrand = Map<String, Bool>();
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
      case "couple":
        if (block.id != null) "couple.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "couple." + sanitizeIdent(block.labels[0])
        else "couple.at_" + block.start;
      case "connection":
        if (block.id != null) "connection.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "connection." + sanitizeIdent(block.labels[0])
        else "connection.at_" + block.start;
      case "bomItem":
        if (block.id != null) "bomItem.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "bomItem." + sanitizeIdent(block.labels[0])
        else "bomItem.at_" + block.start;
      case "pattern":
        if (block.id != null) "pattern.id_" + sanitizeIdent(block.id)
        else if (block.labels.length > 0) "pattern." + sanitizeIdent(block.labels[0])
        else "pattern.at_" + block.start;
      default:
        block.kind + ".at_" + block.start;
    };
  }

  static function formatPortRef(instanceId:String, portName:String, role:String):Result<String, String> {
    final inst = instanceId.trim();
    final port = portName.trim();
    if (inst == "" || inst.contains("."))
      return Err('Invalid $role instance "$instanceId"');
    if (port == "" || (port.contains(".") && !AssemblyPortReferences.isFacePort(port)))
      return Err('Invalid $role port "$portName"');
    return Ok('$inst.$port');
  }

  static function referencesOccurrence(block:Block, fieldName:String, occurrenceId:String):Bool {
    final raw = literalStringField(block, fieldName);
    if (raw == null) return false;
    final parsed = ComponentAssemblyEval.splitPortRef(raw);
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

  static function literalStringField(block:Block, key:String):Null<String> {
    return switch block.field(key)?.expression {
      case Text(s): s;
      case Reference(id): id;
      default: null;
    };
  }

  internal static function isLiteral(expr:Expression):Bool {
    if (TypeFamily.literal(expr)) return true;
    return switch expr {
      case Items(items): items.all(isLiteral);
      case Record(fields):
        var ok = true;
        for (v in fields) {
          if (!isLiteral(v)) {
            ok = false;
            break;
          }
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

  internal static function sanitizeIdent(text:String):String {
    final out = StringBuilder();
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

  internal static function formatNumber(n:Float):String {
    final clean = n == 0.0 ? 0.0 : n;
    return '${clean}';
  }

  internal static function sortedKeys<T>(map:Map<String, T>):Array<String> {
    final keys = [for (k in map.keys()) k];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return keys;
  }
}
