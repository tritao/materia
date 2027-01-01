package materia.project.authoring;

import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.AssemblyComponentOptions;
import materia.project.authoring.ComponentAssembly.AssemblyPoseRotation;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import std.document.Block;
import std.document.Document;
import std.document.StructureEdit;
import std.expression.Value;
import std.json.Json;
import std.text.StringBuilder;

/** Source-preserving parameter, component, pose, and input edits for `.assembly.hxon`. */
internal class ComponentAssemblyComponentEdits {
  internal static function applyParams(source:String, params:Map<String, Value>):Result<String, String> {
    return applyParamsWithDimensions(source, params, null);
  }

  internal static function applyParamsWithDimensions(source:String, params:Map<String, Value>,
      dimensionsByParam:Null<Map<String, String>>):Result<String, String> {
    final keys = ComponentAssemblyEditHelpers.sortedKeys(params);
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
      final encoded = try ComponentAssemblyEditHelpers.encodeValue(coerced);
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
      final c = ComponentAssemblyEditHelpers.literalStringField(child, "component")
        ?? ComponentAssemblyEditHelpers.literalStringField(child, "package") ?? "";
      final v = ComponentAssemblyEditHelpers.literalStringField(child, "version");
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
      alias = ComponentAssemblyEditHelpers.freshAlias(descriptor.id, existingUses);
      needUse = true;
    }

    // Choose or validate occurrence #ID.
    final occId = if (opts.id != null) {
      if (!ComponentAssemblyEditHelpers.isValidBlockId(opts.id)) return Err('Invalid component ID "${opts.id}"');
      if (doc.byId(opts.id) != null) return Err('Duplicate block ID #${opts.id}');
      opts.id;
    } else {
      ComponentAssemblyEditHelpers.freshId(doc, "c");
    };

    // Validate optional variant link if provided.
    if (opts.variantId != null && opts.variantId.trim() != "") {
      final vBlock = doc.byId(opts.variantId);
      if (vBlock == null || vBlock.kind != "variant")
        return Err('Unknown variant #${opts.variantId}');
      final vAlias = ComponentAssemblyEditHelpers.literalStringField(vBlock, "of");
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
    if (opts.x != 0.0) compBuf.append('  x = ${ComponentAssemblyEditHelpers.formatNumber(opts.x)}mm\n');
    if (opts.y != 0.0) compBuf.append('  y = ${ComponentAssemblyEditHelpers.formatNumber(opts.y)}mm\n');
    if (opts.z != 0.0) compBuf.append('  z = ${ComponentAssemblyEditHelpers.formatNumber(opts.z)}mm\n');
    if (opts.yaw != 0.0) compBuf.append('  yaw = ${ComponentAssemblyEditHelpers.formatNumber(opts.yaw)}deg\n');
    if (opts.pitch != 0.0) compBuf.append('  pitch = ${ComponentAssemblyEditHelpers.formatNumber(opts.pitch)}deg\n');
    if (opts.roll != 0.0) compBuf.append('  roll = ${ComponentAssemblyEditHelpers.formatNumber(opts.roll)}deg\n');

    if (opts.inputs != null) {
      final keys = ComponentAssemblyEditHelpers.sortedKeys(opts.inputs);
      for (key in keys) {
        final v = opts.inputs.get(key);
        if (v == null) continue;
        final encoded = try ComponentAssemblyEditHelpers.encodeValue(v);
        compBuf.append('  set ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    if (opts.host != null) {
      final keys = ComponentAssemblyEditHelpers.sortedKeys(opts.host);
      for (key in keys) {
        final v = opts.host.get(key);
        if (v == null) continue;
        final encoded = try ComponentAssemblyEditHelpers.encodeValue(v);
        compBuf.append('  host ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    compBuf.append('}');
    edits.push(Insert(root, compBuf.toString()));

    final nextDoc = switch doc.restructure(edits, ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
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
    if (!ComponentAssemblyEditHelpers.isValidBlockId(id)) return Err('Invalid component ID "$id"');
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
      final vAlias = ComponentAssemblyEditHelpers.literalStringField(vBlock, "of");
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
    if (x != 0.0) compBuf.append('  x = ${ComponentAssemblyEditHelpers.formatNumber(x)}mm\n');
    if (y != 0.0) compBuf.append('  y = ${ComponentAssemblyEditHelpers.formatNumber(y)}mm\n');
    if (z != 0.0) compBuf.append('  z = ${ComponentAssemblyEditHelpers.formatNumber(z)}mm\n');
    if (yaw != 0.0) compBuf.append('  yaw = ${ComponentAssemblyEditHelpers.formatNumber(yaw)}deg\n');
    if (pitch != 0.0) compBuf.append('  pitch = ${ComponentAssemblyEditHelpers.formatNumber(pitch)}deg\n');
    if (roll != 0.0) compBuf.append('  roll = ${ComponentAssemblyEditHelpers.formatNumber(roll)}deg\n');
    if (inputs != null) {
      for (key in ComponentAssemblyEditHelpers.sortedKeys(inputs)) {
        final v = inputs.get(key);
        if (v == null) continue;
        final encoded = try ComponentAssemblyEditHelpers.encodeValue(v);
        compBuf.append('  set ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    if (host != null) {
      for (key in ComponentAssemblyEditHelpers.sortedKeys(host)) {
        final v = host.get(key);
        if (v == null) continue;
        final encoded = try ComponentAssemblyEditHelpers.encodeValue(v);
        compBuf.append('  host ${Json.print(Text(key))} { value = $encoded }\n');
      }
    }
    compBuf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, compBuf.toString())],
      ComponentAssemblyEditHelpers.blockPaths()) {
        case Ok(d): d;
        case Err(problem): return Err(problem.describe(source));
      };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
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
    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(doc.source);
  }

  internal static function setJointOverrides(source:String, occurrenceId:String,
      overrides:Map<String, Float>):Result<String, String> {
    if (occurrenceId.trim() == "") return Err("Component ID must not be empty");
    final keys = ComponentAssemblyEditHelpers.sortedKeys(overrides);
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
      if (existing != null) doc = try ComponentAssemblyEditHelpers.removeFieldCleanly(doc, existing);
    } else {
      final parts:Array<String> = [];
      for (k in keys) {
        final v = overrides.get(k);
        if (v == null) continue;
        parts.push('$k = ${ComponentAssemblyEditHelpers.formatNumber(v)}');
      }
      doc = switch doc.setField(blk, "joint_overrides", '{ ${parts.join(", ")} }') {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
    }
    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(doc.source);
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
            ComponentAssemblyEditHelpers.referencesOccurrence(child, "from", id)
              || ComponentAssemblyEditHelpers.referencesOccurrence(child, "to", id);
          case "bomItem":
            ComponentAssemblyEditHelpers.literalStringField(child, "forOccurrence") == id;
          case "port":
            ComponentAssemblyEditHelpers.referencesOccurrence(child, "target", id);
          default:
            false;
        };
        if (shouldPrune) edits.push(Delete(child));
      }
    }

    final nextDoc = switch doc.restructure(edits, ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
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
      if (existing != null && !ComponentAssemblyEditHelpers.isLiteral(existing.expression))
        return Err('Cannot overwrite formula for "$fieldName" on #$occurrenceId; edit the expression in HXON');
      doc = switch doc.setField(blk, fieldName, textValue) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
      return Ok();
    }

    _ = try updateField("x", '${ComponentAssemblyEditHelpers.formatNumber(x)}mm');
    _ = try updateField("y", '${ComponentAssemblyEditHelpers.formatNumber(y)}mm');
    _ = try updateField("z", '${ComponentAssemblyEditHelpers.formatNumber(z)}mm');
    if (yaw != null) _ = try updateField("yaw", '${ComponentAssemblyEditHelpers.formatNumber(yaw)}deg');
    if (pitch != null) _ = try updateField("pitch", '${ComponentAssemblyEditHelpers.formatNumber(pitch)}deg');
    if (roll != null) _ = try updateField("roll", '${ComponentAssemblyEditHelpers.formatNumber(roll)}deg');

    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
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
    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(doc.source);
  }

  internal static function clearPose(source:String, occurrenceId:String):Result<String, String> {
    if (occurrenceId.trim() == "") return Err("Component ID must not be empty");
    var doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final initial = doc.byId(occurrenceId);
    if (initial == null || initial.kind != "component") return Err('Unknown component #$occurrenceId');

    var changed = false;
    for (fieldName in ComponentAssemblyEditHelpers.POSE_FIELDS) {
      final blk = doc.byId(occurrenceId);
      if (blk == null || blk.kind != "component") return Err('Unknown component #$occurrenceId');
      final existing = blk.field(fieldName);
      if (existing == null) continue;
      doc = try ComponentAssemblyEditHelpers.removeFieldCleanly(doc, existing);
      changed = true;
    }
    if (!changed) return Ok(source);

    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(doc.source);
  }

  internal static function setInput(source:String, targetId:String, paramName:String,
      value:Null<Value>):Result<String, String> {
    return editChildAssignment(source, targetId, "set", paramName, value, true);
  }

  internal static function setHostInput(source:String, occurrenceId:String, hostName:String,
      value:Null<Value>):Result<String, String> {
    return editChildAssignment(source, occurrenceId, "host", hostName, value, false);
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
      if (valField != null && !ComponentAssemblyEditHelpers.isLiteral(valField.expression))
        return Err('Cannot overwrite formula for "$name" on #$targetId; edit the expression in HXON');
    }

    final nextDoc = if (value == null) {
      if (existing == null)
        doc else switch doc.restructure([Delete(existing)], ComponentAssemblyEditHelpers.blockPaths()) {
          case Ok(d): d;
          case Err(problem): return Err(problem.describe(source));
        }
    } else {
      final encoded = try ComponentAssemblyEditHelpers.encodeValue(value);
      if (existing != null) {
        switch doc.setField(existing, "value", encoded) {
          case Ok(d): d;
          case Err(problem): return Err(problem.describe(source));
        }
      } else {
        final snippet = '$childKind ${Json.print(Text(name))} { value = $encoded }';
        switch doc.restructure([Insert(target, snippet)], ComponentAssemblyEditHelpers.blockPaths()) {
          case Ok(d): d;
          case Err(problem): return Err(problem.describe(source));
        }
      }
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function makeUnique(source:String, occurrenceId:String, newVariantId:String,
      label:String):Result<String, String> {
    if (label.trim() == "") return Err("Variant label must not be empty");
    if (!ComponentAssemblyEditHelpers.isValidBlockId(newVariantId))
      return Err('Invalid new variant ID "$newVariantId"');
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

    final expanded = switch doc.restructure([Insert(doc.roots[0], buf.toString())],
      ComponentAssemblyEditHelpers.blockPaths()) {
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
    _ = try ComponentAssembly.schema().validate(linked, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(linked.source);
  }
}
