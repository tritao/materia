package materia.project.authoring;

import materia.project.authoring.ComponentAssembly.AssemblyBomItemOptions;
import materia.project.authoring.ComponentAssembly.AssemblyConnectionEndpoints;
import materia.project.authoring.ComponentAssembly.AssemblyConnectionOptions;
import materia.project.authoring.ComponentAssembly.AssemblyMateOptions;
import materia.project.authoring.ComponentAssembly.AssemblyPatternOptions;
import materia.project.authoring.ComponentAssembly.AssemblySnapMateOptions;
import std.document.Block;
import std.document.Document;
import std.json.Json;
import std.text.StringBuilder;

/** Source-preserving pattern, mate, connection, and BOM item edits for `.assembly.hxon`. */
internal class ComponentAssemblyMateEdits {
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
      if (!ComponentAssemblyEditHelpers.isValidBlockId(optId)) return Err('Invalid pattern ID "$optId"');
      if (doc.byId(optId) != null) return Err('Duplicate block ID #$optId');
      optId;
    } else {
      ComponentAssemblyEditHelpers.freshId(doc, "pat");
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
      buf.append('  spacing = ${ComponentAssemblyEditHelpers.formatNumber(sp)}mm\n');
      final ax = options?.axis;
      if (ax != null && ax.length == 3) {
        buf.append('  axis = [${ComponentAssemblyEditHelpers.formatNumber(ax[0])}, ${ComponentAssemblyEditHelpers.formatNumber(ax[1])}, ${ComponentAssemblyEditHelpers.formatNumber(ax[2])}]\n');
      }
      final count2 = options?.count2 ?? 1;
      if (count2 > 1) {
        final sp2 = options?.spacing2Mm ?? 0.0;
        buf.append('  count2 = $count2\n');
        buf.append('  spacing2 = ${ComponentAssemblyEditHelpers.formatNumber(sp2)}mm\n');
        final ax2 = options?.axis2;
        if (ax2 != null && ax2.length == 3) {
          buf.append('  axis2 = [${ComponentAssemblyEditHelpers.formatNumber(ax2[0])}, ${ComponentAssemblyEditHelpers.formatNumber(ax2[1])}, ${ComponentAssemblyEditHelpers.formatNumber(ax2[2])}]\n');
        }
      }
    } else if (normKind == "circular") {
      final ctr = options?.centerMm;
      if (ctr != null && ctr.length == 3) {
        buf.append('  center = [${ComponentAssemblyEditHelpers.formatNumber(ctr[0])}mm, ${ComponentAssemblyEditHelpers.formatNumber(ctr[1])}mm, ${ComponentAssemblyEditHelpers.formatNumber(ctr[2])}mm]\n');
      }
      final ax = options?.axis;
      if (ax != null && ax.length == 3) {
        buf.append('  axis = [${ComponentAssemblyEditHelpers.formatNumber(ax[0])}, ${ComponentAssemblyEditHelpers.formatNumber(ax[1])}, ${ComponentAssemblyEditHelpers.formatNumber(ax[2])}]\n');
      }
      final stepDeg = options?.angleStepDeg;
      if (stepDeg != null) {
        buf.append('  angle_step = ${ComponentAssemblyEditHelpers.formatNumber(stepDeg)}deg\n');
      } else {
        final totDeg = options?.totalAngleDeg ?? 360.0;
        buf.append('  total_angle = ${ComponentAssemblyEditHelpers.formatNumber(totDeg)}deg\n');
      }
      final rotInst = options?.rotateInstances ?? true;
      if (!rotInst) buf.append('  rotate_instances = false\n');
    } else {
      final po = options?.planeOriginMm ?? [0.0, 0.0, 0.0];
      final pn = options?.planeNormal ?? [1.0, 0.0, 0.0];
      buf.append('  plane_origin = [${ComponentAssemblyEditHelpers.formatNumber(po[0])}mm, ${ComponentAssemblyEditHelpers.formatNumber(po[1])}mm, ${ComponentAssemblyEditHelpers.formatNumber(po[2])}mm]\n');
      buf.append('  plane_normal = [${ComponentAssemblyEditHelpers.formatNumber(pn[0])}, ${ComponentAssemblyEditHelpers.formatNumber(pn[1])}, ${ComponentAssemblyEditHelpers.formatNumber(pn[2])}]\n');
    }
    final skip = options?.skip;
    if (skip != null && skip.length > 0) {
      buf.append('  skip = [${[for (s in skip) '$s'].join(", ")}]\n');
    }
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok({id: patId, source: nextDoc.source});
  }

  internal static function removePattern(source:String, id:String):Result<String, String> {
    if (id.trim() == "") return Err("Pattern ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = ComponentAssemblyEditHelpers.findTopLevelByIdOrLabel(doc, "pattern", id);
    if (target == null) return Err('Unknown pattern #$id');
    final nextDoc = switch doc.restructure([Delete(target)], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(nextDoc.source);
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
    _ = try ComponentAssemblyEditHelpers.formatPortRef(fromOcc, fromPort, "from");
    _ = try ComponentAssemblyEditHelpers.formatPortRef(toOcc, toPort, "to");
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
      final existingTo = ComponentAssemblyEditHelpers.literalStringField(child, "to");
      final existingFrom = ComponentAssemblyEditHelpers.literalStringField(child, "from");
      final toRef = existingTo == null ? null : ComponentAssemblyEval.splitPortRef(existingTo);
      final fromRef = existingFrom == null ? null : ComponentAssemblyEval.splitPortRef(existingFrom);
      if (toRef != null && toRef.occId == toOcc) alreadyConstrainedTo = true;
      if (fromRef != null && toRef != null && fromRef.occId == toOcc && toRef.occId == fromOcc)
        hasOppositeMate = true;
    }

    var toHasPose = false;
    for (fieldName in ComponentAssemblyEditHelpers.POSE_FIELDS) {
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

    final cleared = try ComponentAssemblyComponentEdits.clearPose(added.source, toOcc);
    return Ok({id: added.id, source: cleared, poseCleared: true});
  }

  internal static function setMateValues(source:String, overrides:Map<String, Float>):Result<String, String> {
    final keys = ComponentAssemblyEditHelpers.sortedKeys(overrides);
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
      final rawKind = (ComponentAssemblyEditHelpers.literalStringField(blk, "kind") ?? "fixed").trim().toLowerCase();
      final isKin = rawKind == "prismatic" || rawKind == "revolute" || rawKind == "continuous";
      final rawTo = ComponentAssemblyEditHelpers.literalStringField(blk, "to") ?? "";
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
      if (existing != null && !ComponentAssemblyEditHelpers.isLiteral(existing.expression))
        return Err('Cannot overwrite formula for "value" on mate "$usedKey"; edit the expression in HXON');

      final suffix = rawKind == "prismatic" ? "mm" : "deg";
      final encoded = ComponentAssemblyEditHelpers.formatNumber(nextVal) + suffix;
      doc = switch doc.setField(blk, "value", encoded) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
    }

    for (k in keys) {
      if (!matched.exists(k)) return Err('Unknown kinematic mate "$k"');
    }

    _ = try ComponentAssembly.schema().validate(doc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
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
    final fromRef = try ComponentAssemblyEditHelpers.formatPortRef(fromInstance, fromPort, "from");
    final toRef = try ComponentAssemblyEditHelpers.formatPortRef(toInstance, toPort, "to");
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
      if (!ComponentAssemblyEditHelpers.isValidBlockId(id)) return Err('Invalid mate ID "$id"');
      if (doc.byId(id) != null) return Err('Duplicate block ID #$id');
      id;
    } else {
      ComponentAssemblyEditHelpers.freshId(doc, "m");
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
    if (min != null) buf.append('  min = ${ComponentAssemblyEditHelpers.formatNumber(min)}\n');
    if (max != null) buf.append('  max = ${ComponentAssemblyEditHelpers.formatNumber(max)}\n');
    if (value != null) buf.append('  value = ${ComponentAssemblyEditHelpers.formatNumber(value)}\n');
    if (home != null) buf.append('  home = ${ComponentAssemblyEditHelpers.formatNumber(home)}\n');
    if (normAlign != null && normAlign != "coincident") buf.append('  align = ${Json.print(Text(normAlign))}\n');
    if (roll != null && Math.abs(roll) > 1e-9)
      buf.append('  roll = ${ComponentAssemblyEditHelpers.formatNumber(roll)}deg\n');
    if (offset != null && (Math.abs(offset[0]) > 1e-9 || Math.abs(offset[1]) > 1e-9 || Math.abs(offset[2]) > 1e-9)) {
      buf.append('  offset = [${ComponentAssemblyEditHelpers.formatNumber(offset[0])}mm, ${ComponentAssemblyEditHelpers.formatNumber(offset[1])}mm, ${ComponentAssemblyEditHelpers.formatNumber(offset[2])}mm]\n');
    }
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok({id: mateId, source: nextDoc.source});
  }

  internal static function removeMate(source:String, index:Int):Result<String, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final mates = [for (child in doc.roots[0].children) if (child.kind == "mate") child];
    if (index < 0 || index >= mates.length)
      return Err('Mate index $index out of range (0..${mates.length})');
    final nextDoc = switch doc.restructure([Delete(mates[index])], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function removeMateById(source:String, id:String):Result<String, String> {
    if (id.trim() == "") return Err("Mate ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = doc.byId(id);
    if (target == null || target.kind != "mate") return Err('Unknown mate #$id');
    final nextDoc = switch doc.restructure([Delete(target)], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function removeMateByEndpoints(source:String, fromInstance:String, fromPort:String,
      toInstance:String, toPort:String):Result<String, String> {
    final fromRef = try ComponentAssemblyEditHelpers.formatPortRef(fromInstance, fromPort, "from");
    final toRef = try ComponentAssemblyEditHelpers.formatPortRef(toInstance, toPort, "to");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    var target:Null<Block> = null;
    for (child in doc.roots[0].children) {
      if (child.kind != "mate") continue;
      if (ComponentAssemblyEditHelpers.literalStringField(child,
        "from") == fromRef && ComponentAssemblyEditHelpers.literalStringField(child, "to") == toRef) {
        target = child;
        break;
      }
    }
    if (target == null) return Err('No mate found from "$fromRef" to "$toRef"');
    final nextDoc = switch doc.restructure([Delete(target)], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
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
    final fromRef = try ComponentAssemblyEditHelpers.formatPortRef(endpoints.fromInstance, endpoints.fromPort, "from");
    final toRef = try ComponentAssemblyEditHelpers.formatPortRef(endpoints.toInstance, endpoints.toPort, "to");
    final parsedLength:Null<Float> = if (length != null && length.trim() != "") {
      try ComponentAssemblyEditHelpers.parseLengthMm(length);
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
    final target = ComponentAssemblyEditHelpers.findTopLevelByIdOrLabel(doc, "connection", id);
    if (target == null) return Err('Unknown connection #$id');
    final nextDoc = switch doc.restructure([Delete(target)], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(nextDoc.source);
  }

  internal static function removeBomItem(source:String, id:String):Result<String, String> {
    if (id.trim() == "") return Err("BOM item ID must not be empty");
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");
    final target = ComponentAssemblyEditHelpers.findTopLevelByIdOrLabel(doc, "bomItem", id);
    if (target == null) return Err('Unknown bomItem #$id');
    final nextDoc = switch doc.restructure([Delete(target)], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok(nextDoc.source);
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
      if (!ComponentAssemblyEditHelpers.isValidBlockId(id)) return Err('Invalid connection ID "$id"');
      if (doc.byId(id) != null) return Err('Duplicate block ID #$id');
      id;
    } else {
      ComponentAssemblyEditHelpers.freshId(doc, "conn");
    };

    final buf = StringBuilder();
    buf.append('connection ${Json.print(Text(label))} #$connId {\n');
    buf.append('  kind = ${Json.print(Text(kind))}\n');
    buf.append('  from = ${Json.print(Text(from))}\n');
    buf.append('  to = ${Json.print(Text(to))}\n');
    if (spec != null && spec.trim() != "") buf.append('  spec = ${Json.print(Text(spec))}\n');
    if (lengthMm != null) buf.append('  length = ${ComponentAssemblyEditHelpers.formatNumber(lengthMm)}mm\n');
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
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
      if (!ComponentAssemblyEditHelpers.isValidBlockId(id)) return Err('Invalid BOM item ID "$id"');
      if (doc.byId(id) != null) return Err('Duplicate block ID #$id');
      id;
    } else {
      ComponentAssemblyEditHelpers.freshId(doc, "bom");
    };

    final buf = StringBuilder();
    buf.append('bomItem ${Json.print(Text(description))} #$bomId {\n');
    buf.append('  partNumber = ${Json.print(Text(partNumber))}\n');
    buf.append('  quantity = ${ComponentAssemblyEditHelpers.formatNumber(quantity)}\n');
    buf.append('  unit = ${Json.print(Text(unit))}\n');
    buf.append('  category = ${Json.print(Text(category))}\n');
    if (manufacturer != null && manufacturer.trim() != "")
      buf.append('  manufacturer = ${Json.print(Text(manufacturer))}\n');
    if (forOccurrence != null && forOccurrence.trim() != "")
      buf.append('  forOccurrence = ${Json.print(Text(forOccurrence))}\n');
    buf.append('}');

    final nextDoc = switch doc.restructure([Insert(root, buf.toString())], ComponentAssemblyEditHelpers.blockPaths()) {
      case Ok(d): d;
      case Err(problem): return Err(problem.describe(source));
    };
    _ = try ComponentAssembly.schema().validate(nextDoc, ComponentAssembly.context(),
      ComponentAssemblyEditHelpers.blockPaths());
    return Ok({id: bomId, source: nextDoc.source});
  }
}
