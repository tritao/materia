package materia.sim.blueprint.ui;

import materia.cad.scene.CadSceneGeometry;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.spatial.LengthUnit;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;

/** Extents of a solid in its own frame, in millimetres. */
typedef BoundsMm = {
  final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
}

/** Where a world ray enters the bounds of an occurrence. */
typedef BoundsHit = {
  final hitWorldM:Array<Float>;
  final distance:Float;
}

typedef OccurrenceHit = {
  final occurrenceId:String;
  final hitWorldM:Array<Float>;
  final distance:Float;
}

/** The occurrences of an assembly as boxes in the viewport: their extents, corners, and what a ray hits. */
class BlueprintOccurrenceSolids {
  public function new(final blueprint:BlueprintAssemblySession) {}

  /** Bounds of the previewed or compiled solid of `occId`, or of a stand-in while there is neither. */
  public function boundsMm(occId:String):BoundsMm {
    final preview = blueprint.previewMesh(occId);
    if (preview != null) {
      final b = preview.bounds;
      final lo = b.get_min();
      final hi = b.get_max();
      return {
        minX: lo.get_x(),
        minY: lo.get_y(),
        minZ: lo.get_z(),
        maxX: hi.get_x(),
        maxY: hi.get_y(),
        maxZ: hi.get_z()
      };
    }
    final compiled = blueprint.compiled(occId);
    if (compiled != null) {
      final b = compiled.part.shape.bounds();
      final lo = b.get_min();
      final hi = b.get_max();
      return {
        minX: lo.get_x(),
        minY: lo.get_y(),
        minZ: lo.get_z(),
        maxX: hi.get_x(),
        maxY: hi.get_y(),
        maxZ: hi.get_z()
      };
    }
    return {minX: -50.0, minY: -50.0, minZ: 0.0, maxX: 50.0, maxY: 50.0, maxZ: 100.0};
  }

  /** Corner `i` takes the maximum along local X, Y and Z for bits 1, 2 and 4. */
  public function cornersM(occurrence:ResolvedOccurrence):Array<Vec3> {
    final bounds = boundsMm(occurrence.id);
    return [for (i in 0...8) {
      final p = occurrence.pose.transformPoint(i & 1 != 0 ? bounds.maxX : bounds.minX,
        i & 2 != 0 ? bounds.maxY : bounds.minY, i & 4 != 0 ? bounds.maxZ : bounds.minZ);
      Vec3(p.x, p.y, p.z).scale(CadSceneGeometry.METRES_PER_MILLIMETRE);
    }];
  }

  /** Corners, edges and edge midpoints of a component's bounding box, read once per gesture. */
  public function snapFeatures(occurrence:ResolvedOccurrence):Array<SnapFeature> {
    final corners = cornersM(occurrence);
    final out:Array<SnapFeature> = [for (corner in corners) Vertex(corner)];
    for (i in 0...8) {
      for (bit in [1, 2, 4]) {
        if (i & bit != 0) continue;
        final a = corners[i];
        final b = corners[i | bit];
        out.push(EdgeSegment(a, b));
        out.push(EdgeMidpoint(a.lerp(b, 0.5), a, b));
      }
    }
    return out;
  }

  /** The nearest occurrence whose bounds a world ray hits; grounded ones only `withGrounded`. */
  public function pick(rayOrigin:Array<Float>, rayDir:Array<Float>, withGrounded:Bool = false):Null<OccurrenceHit> {
    final assembly = blueprint.evaluated();
    if (assembly == null) return null;
    var best:Null<OccurrenceHit> = null;
    for (occ in assembly.resolved) {
      if (occ.grounded == true && !withGrounded) continue;
      final hit = intersect(occ, rayOrigin, rayDir);
      if (hit == null) continue;
      if (best == null || hit.distance < best.distance) {
        best = {
          occurrenceId: occ.id,
          hitWorldM: hit.hitWorldM,
          distance: hit.distance
        };
      }
    }
    return best;
  }

  public function intersect(occ:ResolvedOccurrence, rayOrigin:Array<Float>, rayDir:Array<Float>):Null<BoundsHit> {
    final assembly = blueprint.evaluated();
    if (assembly == null) return null;
    final scale = LengthUnit.metresPerUnit(assembly.lengthUnit);
    final inv = occ.pose.toTransform3().inverse();

    // Transform world ray (metres -> assembly units -> local part space).
    final oLocal = inv.transformPoint(rayOrigin[0] / scale, rayOrigin[1] / scale, rayOrigin[2] / scale);
    final dLocal = inv.transformVector(rayDir[0], rayDir[1], rayDir[2]);

    final b = boundsMm(occ.id);
    var tMin = 0.0;
    var tMax = Math.POSITIVE_INFINITY;

    final origins = [oLocal.x, oLocal.y, oLocal.z];
    final dirs = [dLocal.x, dLocal.y, dLocal.z];
    final mins = [b.minX, b.minY, b.minZ];
    final maxs = [b.maxX, b.maxY, b.maxZ];

    for (axis in 0...3) {
      final d = dirs[axis];
      final o = origins[axis];
      if (Math.abs(d) <= 1e-9) {
        if (o < mins[axis] || o > maxs[axis]) return null;
      } else {
        var t0 = (mins[axis] - o) / d;
        var t1 = (maxs[axis] - o) / d;
        if (t0 > t1) {
          final tmp = t0;
          t0 = t1;
          t1 = tmp;
        }
        if (t0 > tMin) tMin = t0;
        if (t1 < tMax) tMax = t1;
        if (tMin > tMax) return null;
      }
    }

    final hitUnits = tMin > 0.0 ? tMin : tMax;
    if (hitUnits < 0.0 || !Math.isFinite(hitUnits)) return null;
    final hitDistM = hitUnits * scale;
    return {
      hitWorldM: [
        rayOrigin[0] + rayDir[0] * hitDistM,
        rayOrigin[1] + rayDir[1] * hitDistM,
        rayOrigin[2] + rayDir[2] * hitDistM
      ],
      distance: hitDistM
    };
  }
}
