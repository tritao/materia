package materia.sim.blueprint.ui;

import materia.cad.scene.CadSceneGeometry;
import materia.component.Blueprint.BlueprintPose;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;

/** Classification of a real-time interference or clearance event during constrained drag. */
enum DragInterferenceKind {
  Collision;
  Clearance;
}

/** Local-space axis-aligned bounding box in millimetres cached at drag start (zero OCCT calls per frame). */
struct LocalBoundsMm {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;
}

/** Real-time colliding or near-clearance occurrence pair detected during 60fps constrained drag. */
typedef DragInterferencePair = {
  final a:String;
  final b:String;
  final sceneIdA:String;
  final sceneIdB:String;
  /** Signed distance in millimetres: negative/zero penetration for `Collision`, positive gap for `Clearance`. */
  final distanceMm:Float;
  final kind:DragInterferenceKind;
  /** World-space anchor point on `a` in metres. */
  final pointA:Array<Float>;
  /** World-space anchor point on `b` in metres. */
  final pointB:Array<Float>;
}

private typedef WorldObb = {
  final id:String;
  final cx:Float;
  final cy:Float;
  final cz:Float;
  final ax:Array<Float>;
  final ay:Array<Float>;
  final az:Array<Float>;
  final hx:Float;
  final hy:Float;
  final hz:Float;
  final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
}

/**
 * Fast, zero-OCCT-allocation broadphase AABB + 15-axis OBB Separating Axis Theorem (SAT)
 * interference and clearance detector for live 60fps constrained drag.
 */
class BlueprintDragInterference {
  public static inline final DEFAULT_CLEARANCE_MM:Float = 2.0;
  public static inline final CONTACT_TOLERANCE_MM:Float = 0.1;

  /**
   * Snapshot local-space bounding boxes (in mm) for every resolved occurrence in `session`
   * once at drag start so per-frame drag checks never touch OCCT.
   */
  public static function captureBoundsCache(session:BlueprintAssemblySession):Map<String, LocalBoundsMm> {
    final cache = Map<String, LocalBoundsMm>();
    final assembly = session.evaluated();
    if (session.closed || assembly == null) return cache;
    for (occ in assembly.resolved) {
      final preview = session.previewMesh(occ.id);
      if (preview != null) {
        final b = preview.bounds;
        final lo = b.get_min();
        final hi = b.get_max();
        cache.set(occ.id, LocalBoundsMm(lo.get_x(), lo.get_y(), lo.get_z(), hi.get_x(), hi.get_y(), hi.get_z()));
        continue;
      }
      final compiled = session.compiled(occ.id);
      if (compiled != null) {
        final b = compiled.part.shape.bounds();
        final lo = b.get_min();
        final hi = b.get_max();
        cache.set(occ.id, LocalBoundsMm(lo.get_x(), lo.get_y(), lo.get_z(), hi.get_x(), hi.get_y(), hi.get_z()));
      }
    }
    return cache;
  }

  /**
   * Evaluate colliding and near-clearance occurrence pairs for `assembly` using cached local bounds.
   * Direct mate partners are allowed flush contact within `CONTACT_TOLERANCE_MM` without false alarms,
   * while actual penetration (`> CONTACT_TOLERANCE_MM`) is always reported as `Collision`.
   */
  public static function evaluate(assembly:EvaluatedAssembly, boundsCache:Map<String, LocalBoundsMm>,
      clearanceThresholdMm:Float = DEFAULT_CLEARANCE_MM,
      ?focusOccurrenceId:String):Array<DragInterferencePair> {
    final pairs:Array<DragInterferencePair> = [];
    final threshold = Math.max(0.0, Math.isFinite(clearanceThresholdMm) ? clearanceThresholdMm : DEFAULT_CLEARANCE_MM);
    final mated = buildMatePartnerSet(assembly);
    final obbs:Array<WorldObb> = [];

    for (occ in assembly.resolved) {
      final local = boundsCache.get(occ.id);
      if (local == null) continue;
      obbs.push(buildWorldObb(occ.id, local, occ.pose));
    }

    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final count = obbs.length;
    for (i in 0...count) {
      final a = obbs[i];
      for (j in (i + 1)...count) {
        final b = obbs[j];
        if (focusOccurrenceId != null && a.id != focusOccurrenceId && b.id != focusOccurrenceId) continue;

        // World-space AABB broadphase.
        if (a.maxX + threshold < b.minX || b.maxX + threshold < a.minX
          || a.maxY + threshold < b.minY || b.maxY + threshold < a.minY
          || a.maxZ + threshold < b.minZ || b.maxZ + threshold < a.minZ) {
          continue;
        }

        final signedDist = obbSignedDistanceSat(a, b);
        if (signedDist > threshold) continue;

        final isMated = mated.exists(pairKey(a.id, b.id));
        if (signedDist < -CONTACT_TOLERANCE_MM) {
          pairs.push({
            a: a.id,
            b: b.id,
            sceneIdA: BlueprintScene.objectId(a.id),
            sceneIdB: BlueprintScene.objectId(b.id),
            distanceMm: signedDist,
            kind: Collision,
            pointA: [a.cx * scale, a.cy * scale, a.cz * scale],
            pointB: [b.cx * scale, b.cy * scale, b.cz * scale]
          });
        } else if (!isMated && signedDist >= -CONTACT_TOLERANCE_MM && signedDist <= threshold) {
          final kind:DragInterferenceKind = signedDist <= 0.0 ? Collision : Clearance;
          pairs.push({
            a: a.id,
            b: b.id,
            sceneIdA: BlueprintScene.objectId(a.id),
            sceneIdB: BlueprintScene.objectId(b.id),
            distanceMm: signedDist,
            kind: kind,
            pointA: [a.cx * scale, a.cy * scale, a.cz * scale],
            pointB: [b.cx * scale, b.cy * scale, b.cz * scale]
          });
        }
      }
    }
    return pairs;
  }

  static function buildWorldObb(id:String, local:LocalBoundsMm, pose:BlueprintPose):WorldObb {
    final lcx = (local.minX + local.maxX) * 0.5;
    final lcy = (local.minY + local.maxY) * 0.5;
    final lcz = (local.minZ + local.maxZ) * 0.5;
    final hx = Math.max(0.0, (local.maxX - local.minX) * 0.5);
    final hy = Math.max(0.0, (local.maxY - local.minY) * 0.5);
    final hz = Math.max(0.0, (local.maxZ - local.minZ) * 0.5);
    final wc = pose.transformPoint(lcx, lcy, lcz);
    final ax = normalizeOr([pose.xx, pose.xy, pose.xz], [1.0, 0.0, 0.0]);
    final ay = normalizeOr([pose.yx, pose.yy, pose.yz], [0.0, 1.0, 0.0]);
    final az = normalizeOr([pose.zx, pose.zy, pose.zz], [0.0, 0.0, 1.0]);
    final ex = Math.abs(ax[0]) * hx + Math.abs(ay[0]) * hy + Math.abs(az[0]) * hz;
    final ey = Math.abs(ax[1]) * hx + Math.abs(ay[1]) * hy + Math.abs(az[1]) * hz;
    final ez = Math.abs(ax[2]) * hx + Math.abs(ay[2]) * hy + Math.abs(az[2]) * hz;
    return {
      id: id,
      cx: wc.x,
      cy: wc.y,
      cz: wc.z,
      ax: ax,
      ay: ay,
      az: az,
      hx: hx,
      hy: hy,
      hz: hz,
      minX: wc.x - ex,
      minY: wc.y - ey,
      minZ: wc.z - ez,
      maxX: wc.x + ex,
      maxY: wc.y + ey,
      maxZ: wc.z + ez
    };
  }

  /**
   * Signed separation distance (mm) along the minimum-penetration / maximum-separation SAT axis
   * across all 6 face normals + 9 edge cross products. Negative means overlap/penetration.
   */
  static function obbSignedDistanceSat(a:WorldObb, b:WorldObb):Float {
    final tx = b.cx - a.cx;
    final ty = b.cy - a.cy;
    final tz = b.cz - a.cz;
    var maxSeparation = Math.NEGATIVE_INFINITY;

    function testAxis(lx:Float, ly:Float, lz:Float):Void {
      final lenSq = lx * lx + ly * ly + lz * lz;
      if (lenSq <= 1e-10) return;
      final invLen = 1.0 / Math.sqrt(lenSq);
      final nx = lx * invLen;
      final ny = ly * invLen;
      final nz = lz * invLen;
      final dist = Math.abs(tx * nx + ty * ny + tz * nz);
      final ra = a.hx * Math.abs(a.ax[0] * nx + a.ax[1] * ny + a.ax[2] * nz)
        + a.hy * Math.abs(a.ay[0] * nx + a.ay[1] * ny + a.ay[2] * nz)
        + a.hz * Math.abs(a.az[0] * nx + a.az[1] * ny + a.az[2] * nz);
      final rb = b.hx * Math.abs(b.ax[0] * nx + b.ax[1] * ny + b.ax[2] * nz)
        + b.hy * Math.abs(b.ay[0] * nx + b.ay[1] * ny + b.ay[2] * nz)
        + b.hz * Math.abs(b.az[0] * nx + b.az[1] * ny + b.az[2] * nz);
      final sep = dist - (ra + rb);
      if (sep > maxSeparation) maxSeparation = sep;
    }

    final aAxes = [a.ax, a.ay, a.az];
    final bAxes = [b.ax, b.ay, b.az];
    for (u in aAxes) testAxis(u[0], u[1], u[2]);
    for (v in bAxes) testAxis(v[0], v[1], v[2]);
    for (u in aAxes) {
      for (v in bAxes) {
        testAxis(u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]);
      }
    }
    return maxSeparation;
  }

  static function buildMatePartnerSet(assembly:EvaluatedAssembly):Map<String, Bool> {
    final out = Map<String, Bool>();
    for (mate in assembly.mates) {
      final f = BlueprintJointPreview.splitPortRef(mate.from)?.occId;
      final t = BlueprintJointPreview.splitPortRef(mate.to)?.occId;
      if (f != null && t != null && f != t) out.set(pairKey(f, t), true);
    }
    return out;
  }

  static function pairKey(a:String, b:String):String {
    return a < b ? '$a\n$b' : '$b\n$a';
  }

  static function normalizeOr(v:Array<Float>, fallback:Array<Float>):Array<Float> {
    final len = Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    return len > 1e-12 ? [v[0] / len, v[1] / len, v[2] / len] : fallback;
  }
}
