package machines.web;

import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.ir.FeatureGraphProgram.FeatureGraphOpCode;
import cadkit.ir.FeatureGraphProgram.FeatureGraphOpData;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import componentkit.Blueprint;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

private class BoundsAccum {
  public var initialized:Bool = false;
  public var minX:Float = 0.0;
  public var minY:Float = 0.0;
  public var minZ:Float = 0.0;
  public var maxX:Float = 0.0;
  public var maxY:Float = 0.0;
  public var maxZ:Float = 0.0;

  public function new() {}
}

private typedef Vec3 = {
  final x:Float;
  final y:Float;
  final z:Float;
}

private typedef SceneAccum = {
  final registry:ComponentRegistry;
  final primitives:Array<JsonValue>;
  final occurrences:Array<JsonValue>;
  final parts:Array<JsonValue>;
  final bounds:BoundsAccum;
  final importedMeshesBySha:Null<Map<String, FeatureGraphImportedMesh>>;
}

private typedef OccurrenceTarget = {
  final pathId:String;
  final label:String;
  final componentId:String;
  final worldPose:BlueprintPose;
}

private typedef PrimitiveStyle = {
  final occPath:String;
  final color:String;
  final opacity:Float;
  final primitives:Array<JsonValue>;
}

private typedef ProgramEmitContext = {
  final style:PrimitiveStyle;
  final program:FeatureGraphProgramData;
  final loopOffsets:Array<Int>;
}

private typedef CylinderGeom = {
  final radius:Float;
  final length:Float;
  final origin:Vec3;
  final axis:Vec3;
}

/**
 * Pure-data 3D preview scene builder for the Wasm-GC web configurator.
 *
 * Lowers every resolved occurrence (including recursively expanded `SubAssembly` children,
 * `FeatureGraph` blueprints, and `.part.hxon` documents) ONCE into Layer-1
 * `cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData` via `FeatureGraphProgramEncoder`, then derives BOTH:
 * 1. Exact local-space `FeatureGraph` op programs + 2D profile tables (`parts`) for real
 *    Manifold-WASM watertight CSG triangle meshes rendered in WebGL, and
 * 2. Tight world-space `bounds` and lightweight Canvas-2D `primitives` fallback directly from
 *    that program IR.
 */
class PreviewSceneBuilder {
  static inline final MAX_SUBASSEMBLY_DEPTH = 8;
  static inline final MAX_OP_DEPTH = 32;

  public static function build(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>):JsonValue {
    final primitives:Array<JsonValue> = [];
    final occurrences:Array<JsonValue> = [];
    final parts:Array<JsonValue> = [];
    final bounds = BoundsAccum();
    final scene:SceneAccum = {
      registry: registry,
      primitives: primitives,
      occurrences: occurrences,
      parts: parts,
      bounds: bounds,
      importedMeshesBySha: importedMeshesBySha
    };

    for (occ in assembly.resolved) {
      occurrences.push(occurrenceJson(occ.id, occ.label, occ.componentId, occ.pose, null));
      if (occ.blueprint != null) {
        emitBlueprint({
          pathId: occ.id,
          label: occ.label,
          componentId: occ.componentId,
          worldPose: occ.pose
        }, occ.blueprint, 0, scene);
      }
    }

    if (!bounds.initialized) {
      bounds.minX = -250.0;
      bounds.minY = -250.0;
      bounds.minZ = 0.0;
      bounds.maxX = 250.0;
      bounds.maxY = 250.0;
      bounds.maxZ = 500.0;
    }

    return Object(JsonObject.of([
      JsonField("bounds", Object(JsonObject.of([
        JsonField("min", List([num(bounds.minX), num(bounds.minY), num(bounds.minZ)])),
        JsonField("max", List([num(bounds.maxX), num(bounds.maxY), num(bounds.maxZ)]))
      ]))),
      JsonField("occurrences", List(occurrences)),
      JsonField("primitives", List(primitives)),
      JsonField("parts", List(parts))
    ]));
  }

  static function emitBlueprint(target:OccurrenceTarget, blueprint:Blueprint, depth:Int, scene:SceneAccum):Void {
    final pathId = target.pathId;
    final label = target.label;
    final componentId = target.componentId;
    final worldPose = target.worldPose;
    final color = colorForComponent(componentId);
    final opacity = opacityForComponent(componentId);

    final program:FeatureGraphProgramData = switch blueprint.body {
      case FeatureGraph(features):
        FeatureGraphProgramEncoder.encodeFeatures(features) ?? fallbackProgram(blueprint);

      case HxonPart(_, source, params):
        FeatureGraphProgramEncoder.lowerHxonPart(source, params, scene.importedMeshesBySha)
          ?? fallbackProgram(blueprint);

      case SubAssembly(children):
        if (depth >= MAX_SUBASSEMBLY_DEPTH) return;
        for (child in children) {
          final childPose = worldPose.compose(child.pose);
          final childPath = '$pathId/${child.id}';
          scene.occurrences.push(occurrenceJson(childPath, child.id, child.componentId, childPose, pathId));
          if (scene.registry.resolve(child.componentId, child.version) is Ok(desc)) {
            if (desc.build(child.inputs) is Ok(childBp)) {
              emitBlueprint({
                pathId: childPath,
                label: child.id,
                componentId: child.componentId,
                worldPose: childPose
              }, childBp, depth + 1, scene);
            }
          }
        }
        return;
    };

    scene.parts.push(partProgramJson(pathId, label, componentId, worldPose, color, opacity, program));

    final localBounds = FeatureGraphProgram.estimateBounds(program);
    if (localBounds != null) {
      expandTransformedBounds(scene.bounds,
        {x: localBounds.minX, y: localBounds.minY, z: localBounds.minZ},
        {x: localBounds.maxX, y: localBounds.maxY, z: localBounds.maxZ},
        worldPose);
    }

    final style:PrimitiveStyle = {
      occPath: pathId,
      color: color,
      opacity: opacity,
      primitives: scene.primitives
    };
    final emitted = emitProgramPrimitives(style, program, worldPose);
    if (emitted == 0 && localBounds != null) {
      final sx = Math.max(1.0, localBounds.maxX - localBounds.minX);
      final sy = Math.max(1.0, localBounds.maxY - localBounds.minY);
      final sz = Math.max(1.0, localBounds.maxZ - localBounds.minZ);
      emitBox(style, "bounds", {x: sx, y: sy, z: sz}, {
        x: (localBounds.minX + localBounds.maxX) * 0.5,
        y: (localBounds.minY + localBounds.maxY) * 0.5,
        z: (localBounds.minZ + localBounds.maxZ) * 0.5
      }, worldPose);
    }
  }

  static function fallbackProgram(blueprint:Blueprint):FeatureGraphProgramData {
    var hasPort = false;
    var minX = 0.0;
    var minY = 0.0;
    var minZ = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;
    var maxZ = 0.0;
    for (port in blueprint.ports) {
      if (port.anchor is DatumFrame(p)) {
        if (!hasPort) {
          minX = p.ox;
          minY = p.oy;
          minZ = p.oz;
          maxX = p.ox;
          maxY = p.oy;
          maxZ = p.oz;
          hasPort = true;
        } else {
          if (p.ox < minX) minX = p.ox;
          if (p.oy < minY) minY = p.oy;
          if (p.oz < minZ) minZ = p.oz;
          if (p.ox > maxX) maxX = p.ox;
          if (p.oy > maxY) maxY = p.oy;
          if (p.oz > maxZ) maxZ = p.oz;
        }
      }
    }
    final sx = hasPort ? Math.max(40.0, maxX - minX) : 80.0;
    final sy = hasPort ? Math.max(40.0, maxY - minY) : 80.0;
    final sz = hasPort ? Math.max(40.0, maxZ - minZ) : 80.0;
    final cx = hasPort ? (minX + maxX) * 0.5 : 0.0;
    final cy = hasPort ? (minY + maxY) * 0.5 : 0.0;
    final cz = hasPort ? (minZ + maxZ) * 0.5 : sz * 0.5;
    return FeatureGraphProgramEncoder.encodeFallbackBox(sx, sy, sz, cx, cy, cz);
  }

  static function emitProgramPrimitives(style:PrimitiveStyle, program:FeatureGraphProgramData,
      worldPose:BlueprintPose):Int {
    final opCount = program.ops.length;
    if (opCount == 0) return 0;

    final loopOffsets:Array<Int> = [];
    var cursor = 0;
    for (count in program.profileLoopCounts) {
      loopOffsets.push(cursor);
      cursor += count;
    }

    final ctx:ProgramEmitContext = {
      style: style,
      program: program,
      loopOffsets: loopOffsets
    };

    if (program.outputOpIndex >= 0 && program.outputOpIndex < opCount) {
      return emitProgramOp(ctx, program.outputOpIndex, worldPose, 0);
    }

    var emitted = 0;
    for (i in 0...opCount) {
      if (!program.consumed.exists(i)) {
        emitted += emitProgramOp(ctx, i, worldPose, 0);
      }
    }
    return emitted;
  }

  static function emitProgramOp(ctx:ProgramEmitContext, opIdx:Int, pose:BlueprintPose, depth:Int):Int {
    if (depth > MAX_OP_DEPTH || opIdx < 0 || opIdx >= ctx.program.ops.length) return 0;
    final op = ctx.program.ops[opIdx];
    final featureId = op.tag != "" ? op.tag : 'op_$opIdx';

    return switch op.opcode {
      case FeatureGraphOpCode.BOX:
        if (op.bx > 0.0 && op.by > 0.0 && op.bz > 0.0) {
          emitBox(ctx.style, featureId, {x: op.bx, y: op.by, z: op.bz}, {
            x: op.ax + op.bx * 0.5,
            y: op.ay + op.by * 0.5,
            z: op.az + op.bz * 0.5
          }, pose);
          1;
        } else {
          0;
        }

      case FeatureGraphOpCode.CYLINDER:
        final radius = op.p2;
        final len = Math.abs(op.p1 - op.p0);
        if (radius > 0.0 && len > 1e-6) {
          final axis = norm3(op.bx, op.by, op.bz);
          final start = Math.min(op.p0, op.p1);
          emitCylinder(ctx.style, featureId, {
            radius: radius,
            length: len,
            origin: {x: op.ax + axis.x * start, y: op.ay + axis.y * start, z: op.az + axis.z * start},
            axis: axis
          }, pose);
          1;
        } else {
          0;
        }

      case FeatureGraphOpCode.SPHERE:
        if (op.p0 > 0.0) {
          final d = op.p0 * 2.0;
          emitBox(ctx.style, featureId, {x: d, y: d, z: d}, {x: op.ax, y: op.ay, z: op.az}, pose);
          1;
        } else {
          0;
        }

      case FeatureGraphOpCode.IMPORT_MESH:
        final meshIdx = Math.round(op.p0);
        final scale = op.p1;
        if (meshIdx >= 0 && meshIdx < ctx.program.importedMeshes.length && Math.isFinite(scale) && scale > 1e-12) {
          final mesh = ctx.program.importedMeshes[meshIdx];
          final vertCount = Math.floor(mesh.xyz.length / 3);
          if (vertCount >= 4) {
            var minX = mesh.xyz[0] * scale;
            var maxX = minX;
            var minY = mesh.xyz[1] * scale;
            var maxY = minY;
            var minZ = mesh.xyz[2] * scale;
            var maxZ = minZ;
            for (v in 1...vertCount) {
              final vx = mesh.xyz[v * 3] * scale;
              final vy = mesh.xyz[v * 3 + 1] * scale;
              final vz = mesh.xyz[v * 3 + 2] * scale;
              if (vx < minX) minX = vx;
              if (vx > maxX) maxX = vx;
              if (vy < minY) minY = vy;
              if (vy > maxY) maxY = vy;
              if (vz < minZ) minZ = vz;
              if (vz > maxZ) maxZ = vz;
            }
            final hasFrame = (op.bx * op.bx + op.by * op.by + op.bz * op.bz > 1e-24)
              || (op.cx * op.cx + op.cy * op.cy + op.cz * op.cz > 1e-24);
            final localXf = hasFrame ? opFramePose(op) : BlueprintPose.translate(op.ax, op.ay, op.az);
            emitBox(ctx.style, featureId, {
              x: Math.max(1e-3, maxX - minX),
              y: Math.max(1e-3, maxY - minY),
              z: Math.max(1e-3, maxZ - minZ)
            }, {
              x: (minX + maxX) * 0.5,
              y: (minY + maxY) * 0.5,
              z: (minZ + maxZ) * 0.5
            }, pose.compose(localXf));
            1;
          } else {
            0;
          }
        } else {
          0;
        }

      case FeatureGraphOpCode.FUSE:
        final left = emitProgramOp(ctx, op.target, pose, depth + 1);
        final right = emitProgramOp(ctx, op.tool, pose, depth + 1);
        left + right;

      case FeatureGraphOpCode.CUT, FeatureGraphOpCode.HOLE, FeatureGraphOpCode.COMMON,
        FeatureGraphOpCode.FILLET, FeatureGraphOpCode.CHAMFER, FeatureGraphOpCode.SHELL, FeatureGraphOpCode.DRAFT,
        FeatureGraphOpCode.SPLIT:
        emitProgramOp(ctx, op.target, pose, depth + 1);

      case FeatureGraphOpCode.MIRROR:
        final n = norm3(op.bx, op.by, op.bz);
        final d = op.ax * n.x + op.ay * n.y + op.az * n.z;
        final mirrorXf = BlueprintPose(2.0 * d * n.x, 2.0 * d * n.y, 2.0 * d * n.z,
          1.0 - 2.0 * n.x * n.x, -2.0 * n.y * n.x, -2.0 * n.z * n.x,
          -2.0 * n.x * n.y, 1.0 - 2.0 * n.y * n.y, -2.0 * n.z * n.y,
          -2.0 * n.x * n.z, -2.0 * n.y * n.z, 1.0 - 2.0 * n.z * n.z);
        var count = 0;
        if ((op.flags & FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL) != 0) {
          count += emitProgramOp(ctx, op.target, pose, depth + 1);
        }
        count += emitProgramOp(ctx, op.target, pose.compose(mirrorXf), depth + 1);
        count;

      case FeatureGraphOpCode.TRANSLATE:
        final nextPose = pose.compose(BlueprintPose.translate(op.ax, op.ay, op.az));
        emitProgramOp(ctx, op.target, nextPose, depth + 1);

      case FeatureGraphOpCode.TRANSFORM:
        final localXf = opFramePose(op);
        emitProgramOp(ctx, op.target, pose.compose(localXf), depth + 1);

      case FeatureGraphOpCode.EXTRUDE:
        emitExtrudeOp(ctx, featureId, op, pose);

      case FeatureGraphOpCode.REVOLVE:
        emitRevolveOp(ctx, featureId, op, pose);

      case FeatureGraphOpCode.LOFT:
        emitLoftOp(ctx, featureId, op, pose);

      case FeatureGraphOpCode.SWEEP:
        emitSweepOp(ctx, featureId, op, pose);

      case FeatureGraphOpCode.RIB:
        var ribCount = 0;
        if (op.target >= 0) {
          ribCount += emitProgramOp(ctx, op.target, pose, depth + 1);
        }
        ribCount += emitRibOp(ctx, featureId, op, pose);
        ribCount;

      case FeatureGraphOpCode.LINEAR_PATTERN:
        final r1 = Math.round(op.p0);
        final r2 = Math.round(op.p1);
        final c1 = r1 > 1 ? r1 : 1;
        final c2 = r2 > 1 ? r2 : 1;
        var count = 0;
        for (i in 0...c1) {
          for (j in 0...c2) {
            final dx = op.cx + op.ax * i + op.bx * j;
            final dy = op.cy + op.ay * i + op.by * j;
            final dz = op.cz + op.az * i + op.bz * j;
            count += emitProgramOp(ctx, op.target, pose.compose(BlueprintPose.translate(dx, dy, dz)), depth + 1);
          }
        }
        count;

      case FeatureGraphOpCode.CIRCULAR_PATTERN:
        final rc = Math.round(op.p0);
        final instCount = rc > 1 ? rc : 1;
        final unitAxis = norm3(op.bx, op.by, op.bz);
        final unitRadial = resolvePatternRadial(unitAxis, op.cx, op.cy, op.cz);
        final fullCircle = Math.abs(op.p1 - 360.0) <= 1e-9 || op.p1 >= 360.0;
        final stepDeg = if (instCount <= 1) 0.0 else if (fullCircle) 360.0 / instCount else op.p1 / (instCount - 1);
        final orient = (op.flags & FeatureGraphOpCode.FLAG_CIRCULAR_NO_ORIENT) == 0;
        var count = 0;
        for (k in 0...instCount) {
          final angDeg = op.p2 + stepDeg * k;
          final rot = BlueprintPose.rotationAroundAxisDeg(op.ax, op.ay, op.az, unitAxis.x, unitAxis.y, unitAxis.z,
            angDeg);
          final orb = op.p3 > 0.0
            ? rot.transformVector(unitRadial.x * op.p3, unitRadial.y * op.p3, unitRadial.z * op.p3)
            : {x: 0.0, y: 0.0, z: 0.0};
          final instXf = orient
            ? BlueprintPose(rot.ox + orb.x, rot.oy + orb.y, rot.oz + orb.z, rot.xx, rot.xy, rot.xz, rot.yx,
            rot.yy, rot.yz, rot.zx, rot.zy, rot.zz)
            : BlueprintPose.translate(orb.x, orb.y, orb.z);
          count += emitProgramOp(ctx, op.target, pose.compose(instXf), depth + 1);
        }
        count;

      default:
        0;
    };
  }

  static function emitExtrudeOp(ctx:ProgramEmitContext, featureId:String, op:FeatureGraphOpData,
      pose:BlueprintPose):Int {
    final program = ctx.program;
    if (op.profileLoopCount <= 0 || op.profileLoopOffset < 0
      || op.profileLoopOffset >= program.profileLoopCounts.length) {
      return 0;
    }
    final vertCount = program.profileLoopCounts[op.profileLoopOffset];
    final baseVert = ctx.loopOffsets[op.profileLoopOffset];
    if (vertCount < 3 || (baseVert + vertCount) * 2 > program.profileXy.length) return 0;

    var minU = program.profileXy[baseVert * 2];
    var maxU = minU;
    var minW = program.profileXy[baseVert * 2 + 1];
    var maxW = minW;
    for (v in 1...vertCount) {
      final u = program.profileXy[(baseVert + v) * 2];
      final w = program.profileXy[(baseVert + v) * 2 + 1];
      if (u < minU) minU = u;
      if (u > maxU) maxU = u;
      if (w < minW) minW = w;
      if (w > maxW) maxW = w;
    }
    final sx = maxU - minU;
    final sy = maxW - minW;
    final sz = Math.abs(op.p0);
    if (sx <= 1e-6 || sy <= 1e-6 || sz <= 1e-6) return 0;

    final localXf = opFramePose(op);
    emitBox(ctx.style, featureId, {x: sx, y: sy, z: sz}, {
      x: (minU + maxU) * 0.5,
      y: (minW + maxW) * 0.5,
      z: op.p0 * 0.5
    }, pose.compose(localXf));
    return 1;
  }

  static function emitRevolveOp(ctx:ProgramEmitContext, featureId:String, op:FeatureGraphOpData,
      pose:BlueprintPose):Int {
    final program = ctx.program;
    if (op.profileLoopCount <= 0 || op.profileLoopOffset < 0
      || op.profileLoopOffset >= program.profileLoopCounts.length) {
      return 0;
    }
    final vertCount = program.profileLoopCounts[op.profileLoopOffset];
    final baseVert = ctx.loopOffsets[op.profileLoopOffset];
    if (vertCount < 3 || (baseVert + vertCount) * 2 > program.profileXy.length) return 0;

    var maxR = 0.0;
    var minZ = program.profileXy[baseVert * 2 + 1];
    var maxZ = minZ;
    for (v in 0...vertCount) {
      final r = program.profileXy[(baseVert + v) * 2];
      final z = program.profileXy[(baseVert + v) * 2 + 1];
      if (r > maxR) maxR = r;
      if (z < minZ) minZ = z;
      if (z > maxZ) maxZ = z;
    }
    final len = maxZ - minZ;
    if (maxR <= 1e-6 || len <= 1e-6) return 0;

    final axis = norm3(op.bx, op.by, op.bz);
    emitCylinder(ctx.style, featureId, {
      radius: maxR,
      length: len,
      origin: {x: op.ax + axis.x * minZ, y: op.ay + axis.y * minZ, z: op.az + axis.z * minZ},
      axis: axis
    }, pose);
    return 1;
  }

  static function emitLoftOp(ctx:ProgramEmitContext, featureId:String, op:FeatureGraphOpData,
      pose:BlueprintPose):Int {
    final program = ctx.program;
    if (op.profileLoopCount < 2 || op.profileLoopOffset < 0
      || op.profileLoopOffset + op.profileLoopCount > program.profileLoopCounts.length
      || op.profileLoopOffset + op.profileLoopCount > program.profileLoopZ.length) {
      return 0;
    }

    var initialized = false;
    var minU = 0.0;
    var maxU = 0.0;
    var minW = 0.0;
    var maxW = 0.0;
    var minZ = 0.0;
    var maxZ = 0.0;
    for (l in 0...op.profileLoopCount) {
      final loopIdx = op.profileLoopOffset + l;
      final vertCount = program.profileLoopCounts[loopIdx];
      final baseVert = ctx.loopOffsets[loopIdx];
      final z = program.profileLoopZ[loopIdx];
      if (vertCount < 3 || (baseVert + vertCount) * 2 > program.profileXy.length || !Math.isFinite(z)) continue;
      for (v in 0...vertCount) {
        final u = program.profileXy[(baseVert + v) * 2];
        final w = program.profileXy[(baseVert + v) * 2 + 1];
        if (!initialized) {
          minU = u;
          maxU = u;
          minW = w;
          maxW = w;
          minZ = z;
          maxZ = z;
          initialized = true;
        } else {
          if (u < minU) minU = u;
          if (u > maxU) maxU = u;
          if (w < minW) minW = w;
          if (w > maxW) maxW = w;
          if (z < minZ) minZ = z;
          if (z > maxZ) maxZ = z;
        }
      }
    }
    if (!initialized) return 0;
    final sx = maxU - minU;
    final sy = maxW - minW;
    final sz = maxZ - minZ;
    if (sx <= 1e-6 || sy <= 1e-6 || sz <= 1e-6) return 0;

    final localXf = opFramePose(op);
    emitBox(ctx.style, featureId, {x: sx, y: sy, z: sz}, {
      x: (minU + maxU) * 0.5,
      y: (minW + maxW) * 0.5,
      z: (minZ + maxZ) * 0.5
    }, pose.compose(localXf));
    return 1;
  }

  static function emitSweepOp(ctx:ProgramEmitContext, featureId:String, op:FeatureGraphOpData,
      pose:BlueprintPose):Int {
    final program = ctx.program;
    if (op.profileLoopCount <= 0 || op.profileLoopOffset < 0
      || op.profileLoopOffset >= program.profileLoopCounts.length) {
      return 0;
    }
    final vertCount = program.profileLoopCounts[op.profileLoopOffset];
    final baseVert = ctx.loopOffsets[op.profileLoopOffset];
    final pathOff = Math.round(op.p0);
    final pathCnt = Math.round(op.p1);
    final closed = (op.flags & FeatureGraphOpCode.FLAG_SWEEP_CLOSED) != 0;
    if (vertCount < 3 || (baseVert + vertCount) * 2 > program.profileXy.length || pathOff < 0
      || pathCnt < (closed ? 3 : 2) || (pathOff + pathCnt) * 3 > program.pathXyz.length) {
      return 0;
    }

    var maxR = 0.0;
    for (v in 0...vertCount) {
      final u = program.profileXy[(baseVert + v) * 2];
      final w = program.profileXy[(baseVert + v) * 2 + 1];
      final r = Math.sqrt(u * u + w * w);
      if (r > maxR) maxR = r;
    }
    if (maxR <= 1e-6) return 0;

    final segCount = closed ? pathCnt : (pathCnt - 1);
    final step = segCount > 32 ? Math.ceil(segCount / 32.0) : 1;
    var emitted = 0;
    var k = 0;
    while (k < segCount) {
      final kEnd = k + step < segCount ? k + step : segCount;
      final i0 = (pathOff + (k % pathCnt)) * 3;
      final i1 = (pathOff + (kEnd % pathCnt)) * 3;
      final x0 = program.pathXyz[i0];
      final y0 = program.pathXyz[i0 + 1];
      final z0 = program.pathXyz[i0 + 2];
      final dx = program.pathXyz[i1] - x0;
      final dy = program.pathXyz[i1 + 1] - y0;
      final dz = program.pathXyz[i1 + 2] - z0;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (len > 1e-6) {
        emitCylinder(ctx.style, '$featureId#$emitted', {
          radius: maxR,
          length: len,
          origin: {x: x0, y: y0, z: z0},
          axis: {x: dx / len, y: dy / len, z: dz / len}
        }, pose);
        emitted++;
      }
      k = kEnd;
    }
    return emitted;
  }

  static function emitRibOp(ctx:ProgramEmitContext, featureId:String, op:FeatureGraphOpData,
      pose:BlueprintPose):Int {
    final program = ctx.program;
    if (op.profileLoopCount <= 0 || op.profileLoopOffset < 0
      || op.profileLoopOffset >= program.profileLoopCounts.length) {
      return 0;
    }
    final vertCount = program.profileLoopCounts[op.profileLoopOffset];
    final baseVert = ctx.loopOffsets[op.profileLoopOffset];
    final openWeb = (op.flags & FeatureGraphOpCode.RIB_FLAG_OPEN_WEB) != 0;
    final sidePos = (op.flags & FeatureGraphOpCode.RIB_FLAG_SIDE_POSITIVE) != 0;
    final sideNeg = (op.flags & FeatureGraphOpCode.RIB_FLAG_SIDE_NEGATIVE) != 0;
    if (vertCount < (openWeb ? 2 : 3) || (baseVert + vertCount) * 2 > program.profileXy.length) return 0;

    final rawPts:Array<{x:Float, y:Float}> = [];
    for (v in 0...vertCount) {
      rawPts.push({
        x: program.profileXy[(baseVert + v) * 2],
        y: program.profileXy[(baseVert + v) * 2 + 1]
      });
    }
    final loopPts = if (openWeb) {
      final leftOff = if (sidePos) op.p0 else if (sideNeg) 0.0 else op.p0 * 0.5;
      final rightOff = if (sideNeg) op.p0 else if (sidePos) 0.0 else op.p0 * 0.5;
      FeatureGraphProgram.thickenOpenPolyline2D(rawPts, leftOff, rightOff) ?? rawPts;
    } else {
      rawPts;
    };
    if (loopPts.length < 2) return 0;

    var minU = loopPts[0].x;
    var maxU = minU;
    var minW = loopPts[0].y;
    var maxW = minW;
    for (i in 1...loopPts.length) {
      final u = loopPts[i].x;
      final w = loopPts[i].y;
      if (u < minU) minU = u;
      if (u > maxU) maxU = u;
      if (w < minW) minW = w;
      if (w > maxW) maxW = w;
    }
    final sx = maxU - minU;
    final sy = maxW - minW;
    final zStart = if (openWeb) {
      0.0;
    } else if (sidePos) {
      0.0;
    } else if (sideNeg) {
      -op.p0;
    } else {
      -op.p0 * 0.5;
    };
    final height = openWeb ? op.p1 : op.p0;
    final sz = Math.abs(height);
    if (sx <= 1e-6 || sy <= 1e-6 || sz <= 1e-6) return 0;

    final localXf = opFramePose(op);
    final zMid = openWeb ? (height * 0.5) : (zStart + op.p0 * 0.5);
    emitBox(ctx.style, featureId, {x: sx, y: sy, z: sz}, {
      x: (minU + maxU) * 0.5,
      y: (minW + maxW) * 0.5,
      z: zMid
    }, pose.compose(localXf));
    return 1;
  }

  static function partProgramJson(occId:String, partName:String, componentId:String, worldPose:BlueprintPose,
      color:String, opacity:Float, program:FeatureGraphProgramData):JsonValue {
    final fields:Array<JsonField> = [
      JsonField("occurrenceId", Text(occId)),
      JsonField("partName", Text(partName)),
      JsonField("componentId", Text(componentId)),
      JsonField("color", Text(color)),
      JsonField("opacity", num(opacity)),
      JsonField("pose", poseJson(worldPose))
    ];
    for (f in FeatureGraphProgramEncoder.programJsonFields(program)) fields.push(f);
    return Object(JsonObject.of(fields));
  }

  static function emitBox(style:PrimitiveStyle, featureId:String, size:Vec3, localCenter:Vec3,
      worldPose:BlueprintPose):Void {
    final center = worldPose.transformPoint(localCenter.x, localCenter.y, localCenter.z);
    style.primitives.push(Object(JsonObject.of([
      JsonField("kind", Text("box")),
      JsonField("occurrenceId", Text(style.occPath)),
      JsonField("featureId", Text(featureId)),
      JsonField("center", List([num(center.x), num(center.y), num(center.z)])),
      JsonField("size", List([num(size.x), num(size.y), num(size.z)])),
      JsonField("basis", List([
        num(worldPose.xx),
        num(worldPose.xy),
        num(worldPose.xz),
        num(worldPose.yx),
        num(worldPose.yy),
        num(worldPose.yz),
        num(worldPose.zx),
        num(worldPose.zy),
        num(worldPose.zz)
      ])),
      JsonField("color", Text(style.color)),
      JsonField("opacity", num(style.opacity))
    ])));
  }

  static function emitCylinder(style:PrimitiveStyle, featureId:String, cyl:CylinderGeom,
      worldPose:BlueprintPose):Void {
    final p0 = worldPose.transformPoint(cyl.origin.x, cyl.origin.y, cyl.origin.z);
    final p1 = worldPose.transformPoint(cyl.origin.x + cyl.axis.x * cyl.length,
      cyl.origin.y + cyl.axis.y * cyl.length, cyl.origin.z + cyl.axis.z * cyl.length);
    final dir = worldPose.transformVector(cyl.axis.x, cyl.axis.y, cyl.axis.z);

    style.primitives.push(Object(JsonObject.of([
      JsonField("kind", Text("cylinder")),
      JsonField("occurrenceId", Text(style.occPath)),
      JsonField("featureId", Text(featureId)),
      JsonField("start", List([num(p0.x), num(p0.y), num(p0.z)])),
      JsonField("end", List([num(p1.x), num(p1.y), num(p1.z)])),
      JsonField("axis", List([num(dir.x), num(dir.y), num(dir.z)])),
      JsonField("radius", num(cyl.radius)),
      JsonField("length", num(cyl.length)),
      JsonField("color", Text(style.color)),
      JsonField("opacity", num(style.opacity))
    ])));
  }

  static function occurrenceJson(id:String, label:String, componentId:String, pose:BlueprintPose,
      parentId:Null<String>):JsonValue {
    return Object(JsonObject.of([
      JsonField("id", Text(id)),
      JsonField("label", Text(label)),
      JsonField("componentId", Text(componentId)),
      JsonField("parentId", parentId == null ? Null : Text(parentId)),
      JsonField("pose", poseJson(pose))
    ]));
  }

  public static function poseJson(pose:BlueprintPose):JsonValue {
    return Object(JsonObject.of([
      JsonField("ox", num(pose.ox)),
      JsonField("oy", num(pose.oy)),
      JsonField("oz", num(pose.oz)),
      JsonField("xx", num(pose.xx)),
      JsonField("xy", num(pose.xy)),
      JsonField("xz", num(pose.xz)),
      JsonField("yx", num(pose.yx)),
      JsonField("yy", num(pose.yy)),
      JsonField("yz", num(pose.yz)),
      JsonField("zx", num(pose.zx)),
      JsonField("zy", num(pose.zy)),
      JsonField("zz", num(pose.zz))
    ]));
  }

  static function opFramePose(op:FeatureGraphOpData):BlueprintPose {
    final dz = norm3(op.cx, op.cy, op.cz);
    final rawX:Vec3 = (op.bx * op.bx + op.by * op.by + op.bz * op.bz > 1e-24)
      ? norm3(op.bx, op.by, op.bz)
      : canonicalPerp(dz);
    final dy = norm3(dz.y * rawX.z - dz.z * rawX.y, dz.z * rawX.x - dz.x * rawX.z, dz.x * rawX.y - dz.y * rawX.x);
    final dx = norm3(dy.y * dz.z - dy.z * dz.y, dy.z * dz.x - dy.x * dz.z, dy.x * dz.y - dy.y * dz.x);
    return BlueprintPose(op.ax, op.ay, op.az, dx.x, dx.y, dx.z, dy.x, dy.y, dy.z, dz.x, dz.y, dz.z);
  }

  static function resolvePatternRadial(unitAxis:Vec3, rx:Float, ry:Float, rz:Float):Vec3 {
    final hasRadial = rx * rx + ry * ry + rz * rz > 1e-24;
    final rawX = if (hasRadial) rx else if (Math.abs(unitAxis.x) > 0.999) 0.0 else 1.0;
    final rawY = if (hasRadial) ry else if (Math.abs(unitAxis.x) > 0.999) 1.0 else 0.0;
    final rawZ = hasRadial ? rz : 0.0;
    final d = rawX * unitAxis.x + rawY * unitAxis.y + rawZ * unitAxis.z;
    return norm3(rawX - unitAxis.x * d, rawY - unitAxis.y * d, rawZ - unitAxis.z * d);
  }

  static function canonicalPerp(zDir:Vec3):Vec3 {
    final hx = Math.abs(zDir.z) < 0.9 ? 0.0 : 1.0;
    final hz = Math.abs(zDir.z) < 0.9 ? 1.0 : 0.0;
    final d = hx * zDir.x + hz * zDir.z;
    return norm3(hx - zDir.x * d, -zDir.y * d, hz - zDir.z * d);
  }

  static function norm3(x:Float, y:Float, z:Float):Vec3 {
    final len = Math.sqrt(x * x + y * y + z * z);
    return (Math.isFinite(len) && len > 1e-12)
      ? {x: x / len, y: y / len, z: z / len}
      : {x: 0.0, y: 0.0, z: 1.0};
  }

  static function expandTransformedBounds(b:BoundsAccum, min:Vec3, max:Vec3, worldPose:BlueprintPose):Void {
    final xs = [min.x, max.x];
    final ys = [min.y, max.y];
    final zs = [min.z, max.z];
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final pt = worldPose.transformPoint(x, y, z);
          expandBounds(b, pt.x, pt.y, pt.z);
        }
      }
    }
  }

  static function expandBounds(b:BoundsAccum, x:Float, y:Float, z:Float):Void {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return;
    if (!b.initialized) {
      b.initialized = true;
      b.minX = x;
      b.minY = y;
      b.minZ = z;
      b.maxX = x;
      b.maxY = y;
      b.maxZ = z;
      return;
    }
    if (x < b.minX) b.minX = x;
    if (y < b.minY) b.minY = y;
    if (z < b.minZ) b.minZ = z;
    if (x > b.maxX) b.maxX = x;
    if (y > b.maxY) b.maxY = y;
    if (z > b.maxZ) b.maxZ = z;
  }

  static function colorForComponent(componentId:String):String {
    if (componentId.contains("extrusion-frame")) return "#94a3b8";
    if (componentId.contains("enclosure")) return "#64748b";
    if (componentId.contains("linear-stage") || componentId.contains("xyz-stage")) return "#3b82f6";
    if (componentId.contains("belt-drive")) return "#06b6d4";
    if (componentId.contains("robot-arm")) return "#f59e0b";
    if (componentId.contains("gripper") || componentId.contains("vacuum-head")) return "#a855f7";
    if (componentId.contains("spindle") || componentId.contains("mill-head")) return "#ef4444";
    if (componentId.contains("press-ram") || componentId.contains("gantry-welder")) return "#f97316";
    if (componentId.contains("hotwire-bow") || componentId.contains("screwdriver")) return "#ec4899";
    if (componentId.contains("mobile-chassis")) return "#22c55e";
    if (componentId.contains("worktable")) return "#64748b";
    if (componentId.contains("servo")) return "#6366f1";
    return "#10b981";
  }

  static function opacityForComponent(componentId:String):Float {
    if (componentId.contains("enclosure")) return 0.35;
    return 1.0;
  }

  static function num(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v.roundTo(3) : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }
}
