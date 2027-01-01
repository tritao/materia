package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPattern;
import materia.component.Blueprint.BlueprintPatternKind;
import materia.component.ComponentDiagnostic;
import materia.project.authoring.ComponentAssemblyInputs.AssemblyPatternInput;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentAssembly.UnresolvedOccurrence;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Value;
import std.json.JsonValue;

/** Reads `pattern` blocks and expands them into derived occurrences. */
internal class AssemblyPatternExpander {
  public static function parsePatterns(inputs:Array<AssemblyPatternInput>, blocks:Array<Block>,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Array<BlueprintPattern> {
    final out:Array<BlueprintPattern> = [];
    final seenIds = Map<String, Bool>();
    for (i in 0...inputs.length) {
      final input = inputs[i];
      final block = blocks[i];
      final label = input.header.labels[0];
      final patId = input.header.id ?? (if (label.trim() != "") label.trim() else 'pattern_$i');
      if (seenIds.exists(patId)) {
        diagnostics.push(ComponentDiagnostic("assembly.duplicatePattern", patId,
          'Duplicate pattern ID "$patId"', Error, block.start));
        continue;
      }
      seenIds.set(patId, true);

      final normKind = input.kind.trim().toLowerCase();
      final kind:BlueprintPatternKind = switch normKind {
        case "linear": Linear;
        case "circular": Circular;
        case "mirror": Mirror;
        default:
          diagnostics.push(ComponentDiagnostic("assembly.invalidPatternKind", patId,
            'Invalid pattern kind "${input.kind}" (expected "linear", "circular", or "mirror")', Error,
            block.start));
          continue;
      };

      final srcId = input.source.trim();
      if (srcId == "" || (!resolvedById.exists(srcId) && !unresolvedById.exists(srcId))) {
        diagnostics.push(ComponentDiagnostic("assembly.patternMissingSource", patId,
          'Pattern "$patId" references unknown source occurrence "$srcId"', Error, block.start));
        continue;
      }
      if (!resolvedById.exists(srcId)) continue;

      final count = input.count;
      final count2 = input.count2;
      if ((kind == Linear || kind == Circular) && count < 1) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternCount", patId,
          'Pattern "$patId" count must be >= 1', Error, block.start));
        continue;
      }
      if (kind == Linear && count2 < 1) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternCount", patId,
          'Pattern "$patId" count2 must be >= 1', Error, block.start));
        continue;
      }

      final spacing = resolvePatternNumber(input.spacing, "spacing", "length", patId, block.start, diagnostics) ?? 0.0;
      final axis = parsePatternVec3(input.axis, "axis", {x: 1.0, y: 0.0, z: 0.0}, true, patId, block.start,
        diagnostics);
      final spacing2 = resolvePatternNumber(input.spacing2, "spacing2", "length", patId, block.start, diagnostics)
        ?? 0.0;
      final axis2 = parsePatternVec3(input.axis2, "axis2", {x: 0.0, y: 1.0, z: 0.0}, true, patId, block.start,
        diagnostics);
      final center = parsePatternVec3(input.center, "center", {x: 0.0, y: 0.0, z: 0.0}, false, patId, block.start,
        diagnostics);
      final rawStep = resolvePatternNumber(input.angle_step, "angle_step", "angle", patId, block.start, diagnostics);
      final totalAngle = resolvePatternNumber(input.total_angle, "total_angle", "angle", patId, block.start,
        diagnostics) ?? 360.0;
      final planeOrigin = parsePatternVec3(input.plane_origin, "plane_origin", {x: 0.0, y: 0.0, z: 0.0}, false, patId,
        block.start, diagnostics);
      final planeNormal = parsePatternVec3(input.plane_normal, "plane_normal", {x: 1.0, y: 0.0, z: 0.0}, true, patId,
        block.start, diagnostics);
      final skip = parseSkipIndices(input.skip, patId, block.start, diagnostics);

      out.push(BlueprintPattern(patId, kind, srcId, label, count, spacing, axis.x, axis.y, axis.z, count2, spacing2,
        axis2.x, axis2.y, axis2.z, center.x, center.y, center.z, rawStep ?? 0.0, totalAngle, rawStep != null,
        input.rotate_instances, planeOrigin.x, planeOrigin.y, planeOrigin.z, planeNormal.x, planeNormal.y,
        planeNormal.z, skip));
    }
    return out;
  }

  static function resolvePatternNumber(raw:Null<JsonValue>, key:String, expectedDim:Null<String>, ownerId:String,
      offset:Int, diagnostics:Array<ComponentDiagnostic>):Null<Float> {
    if (raw == null || raw.match(JsonValue.Null)) return null;
    final num = AssemblyMateReader.jsonNumber(raw);
    if (num == null || !Math.isFinite(num.amount)) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPatternValue", ownerId,
        'Pattern "$ownerId" field "$key" must be a finite number', Error, offset));
      return null;
    }
    if (num.dim != "" && expectedDim != null && num.dim != expectedDim) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPatternUnits", ownerId,
        'Pattern "$ownerId" field "$key" has incompatible unit dimension "${num.dim}" (expected "$expectedDim")',
        Error, offset));
    }
    return num.amount;
  }

  static function parsePatternVec3(raw:Null<JsonValue>, key:String, fallback:{x:Float, y:Float, z:Float},
      normalize:Bool, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):{
        x:Float,
        y:Float,
        z:Float
      } {
    if (raw == null || raw.match(JsonValue.Null)) return fallback;
    final parsed = switch raw {
      case Text(text):
        switch text.trim().toLowerCase() {
          case "x", "+x": {x: 1.0, y: 0.0, z: 0.0};
          case "-x": {x: -1.0, y: 0.0, z: 0.0};
          case "y", "+y": {x: 0.0, y: 1.0, z: 0.0};
          case "-y": {x: 0.0, y: -1.0, z: 0.0};
          case "z", "+z": {x: 0.0, y: 0.0, z: 1.0};
          case "-z": {x: 0.0, y: 0.0, z: -1.0};
          default:
            diagnostics.push(ComponentDiagnostic("assembly.invalidPatternAxis", ownerId,
              'Pattern "$ownerId" field "$key" invalid axis "$text"', Error, offset));
            return fallback;
        }
      case List(items) if (items.length == 3):
        final nums:Array<Float> = [];
        for (item in items) {
          final n = AssemblyMateReader.jsonNumber(item);
          if (n != null && Math.isFinite(n.amount)) nums.push(n.amount);
        }
        if (nums.length != 3) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidPatternValue", ownerId,
            'Pattern "$ownerId" field "$key" must contain 3 finite numbers', Error, offset));
          return fallback;
        }
        {x: nums[0], y: nums[1], z: nums[2]};
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternValue", ownerId,
          'Pattern "$ownerId" field "$key" must be a 3-vector', Error, offset));
        return fallback;
    };
    if (!normalize) return parsed;
    final len = Math.sqrt(parsed.x * parsed.x + parsed.y * parsed.y + parsed.z * parsed.z);
    if (len <= 1e-12) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPatternAxis", ownerId,
        'Pattern "$ownerId" field "$key" must be non-zero', Error, offset));
      return fallback;
    }
    return {x: parsed.x / len, y: parsed.y / len, z: parsed.z / len};
  }

  static function parseSkipIndices(raw:Null<JsonValue>, ownerId:String, offset:Int,
      diagnostics:Array<ComponentDiagnostic>):Array<Int> {
    final out:Array<Int> = [];
    if (raw == null || raw.match(JsonValue.Null)) return out;
    switch raw {
      case List(items):
        for (item in items) {
          final num = AssemblyMateReader.jsonNumber(item);
          if (num == null || !Math.isFinite(num.amount)) {
            diagnostics.push(ComponentDiagnostic("assembly.invalidPatternSkip", ownerId,
              'Pattern "$ownerId" skip entries must be integer indices', Error, offset));
            continue;
          }
          final idx = Math.round(num.amount);
          if (idx >= 0 && !out.contains(idx)) out.push(idx);
        }
      default:
        diagnostics.push(ComponentDiagnostic("assembly.invalidPatternSkip", ownerId,
          'Pattern "$ownerId" skip must be a list of integer indices', Error, offset));
    }
    return out;
  }

  public static function expandPatterns(baseResolved:ReadonlyArray<ResolvedOccurrence>,
      patterns:ReadonlyArray<BlueprintPattern>, diagnostics:Array<ComponentDiagnostic>):{
        resolved:Array<ResolvedOccurrence>,
        byId:Map<String, ResolvedOccurrence>
      } {
    final out:Array<ResolvedOccurrence> = [for (occ in baseResolved) occ];
    final byId = Map<String, ResolvedOccurrence>();
    for (occ in out) byId.set(occ.id, occ);

    function allocInstanceId(preferred:String, fallback:String):String {
      if (!byId.exists(preferred)) return preferred;
      if (!byId.exists(fallback)) return fallback;
      var k = 2;
      while (byId.exists('${fallback}_$k')) k++;
      return '${fallback}_$k';
    }

    for (pat in patterns) {
      final srcOcc = byId.get(pat.source);
      if (srcOcc == null) continue;
      final skipSet = Map<Int, Bool>();
      for (idx in pat.skip) skipSet.set(idx, true);
      final baseLabel = pat.label.trim() != "" ? pat.label.trim() : srcOcc.label;

      switch pat.kind {
        case Linear:
          final n1 = pat.count;
          final n2 = pat.count2 > 0 ? pat.count2 : 1;
          for (j in 0...n2) {
            for (i in 0...n1) {
              final flatIdx = j * n1 + i;
              if (flatIdx == 0) continue;
              if (skipSet.exists(flatIdx)) continue;
              final dx = pat.axisX * pat.spacing * i + pat.axis2X * pat.spacing2 * j;
              final dy = pat.axisY * pat.spacing * i + pat.axis2Y * pat.spacing2 * j;
              final dz = pat.axisZ * pat.spacing * i + pat.axis2Z * pat.spacing2 * j;
              final shifted = BlueprintPose.translate(dx, dy, dz).compose(srcOcc.pose);
              final instId = allocInstanceId('${pat.source}#$flatIdx', '${pat.id}#$flatIdx');
              final derived = srcOcc.withDerivedPattern(instId, '$baseLabel #$flatIdx', shifted, pat.id, pat.source);
              out.push(derived);
              byId.set(instId, derived);
            }
          }
        case Circular:
          final n = pat.count;
          final stepDeg = if (pat.hasAngleStep) {
            pat.angleStepDeg;
          } else if (Math.abs(Math.abs(pat.totalAngleDeg) - 360.0) < 1e-6) {
            pat.totalAngleDeg / n;
          } else if (n > 1) {
            pat.totalAngleDeg / (n - 1);
          } else {
            0.0;
          };
          for (i in 1...n) {
            if (skipSet.exists(i)) continue;
            final angle = stepDeg * i;
            final rot = BlueprintPose.rotationAroundAxisDeg(pat.centerX, pat.centerY, pat.centerZ, pat.axisX,
              pat.axisY, pat.axisZ, angle);
            final instPose = if (pat.rotateInstances) {
              rot.compose(srcOcc.pose);
            } else {
              final rp = rot.transformPoint(srcOcc.pose.ox, srcOcc.pose.oy, srcOcc.pose.oz);
              final sp = srcOcc.pose;
              BlueprintPose(rp.x, rp.y, rp.z, sp.xx, sp.xy, sp.xz, sp.yx, sp.yy, sp.yz, sp.zx, sp.zy, sp.zz);
            };
            final instId = allocInstanceId('${pat.source}#$i', '${pat.id}#$i');
            final derived = srcOcc.withDerivedPattern(instId, '$baseLabel #$i', instPose, pat.id, pat.source);
            out.push(derived);
            byId.set(instId, derived);
          }
        case Mirror:
          if (skipSet.exists(1)) continue;
          final nx = pat.planeNormalX;
          final ny = pat.planeNormalY;
          final nz = pat.planeNormalZ;
          final ox = pat.planeOriginX;
          final oy = pat.planeOriginY;
          final oz = pat.planeOriginZ;
          final sp = srcOcc.pose;
          final d = (sp.ox - ox) * nx + (sp.oy - oy) * ny + (sp.oz - oz) * nz;
          final rx = sp.ox - 2.0 * d * nx;
          final ry = sp.oy - 2.0 * d * ny;
          final rz = sp.oz - 2.0 * d * nz;
          function reflectVec(vx:Float, vy:Float, vz:Float):{x:Float, y:Float, z:Float} {
            final dot = vx * nx + vy * ny + vz * nz;
            return {x: vx - 2.0 * dot * nx, y: vy - 2.0 * dot * ny, z: vz - 2.0 * dot * nz};
          }
          final bx = reflectVec(sp.xx, sp.xy, sp.xz);
          final by = reflectVec(sp.yx, sp.yy, sp.yz);
          final bz = reflectVec(sp.zx, sp.zy, sp.zz);
          final mirroredPose = BlueprintPose(rx, ry, rz, bx.x, bx.y, bx.z, by.x, by.y, by.z, bz.x, bz.y, bz.z);
          final instId = allocInstanceId('${pat.source}#mirror', '${pat.id}#mirror');
          final derived = srcOcc.withDerivedPattern(instId, '$baseLabel Mirror', mirroredPose, pat.id, pat.source);
          out.push(derived);
          byId.set(instId, derived);
      }
    }
    _ = diagnostics;
    return {resolved: out, byId: byId};
  }
}
