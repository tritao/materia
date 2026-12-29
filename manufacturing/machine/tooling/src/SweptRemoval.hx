package materia.machine.tooling;

import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.assembly.AssemblyFrames as F;
import materia.tooling.panel.PanelAssemblyPlan;
import materia.tooling.panel.PanelAssemblyPlan.PanelBlockingRelation;

typedef RemovalMember = {
  var id:String;
  var part:Part;
  var direction:Vector;
}

typedef RemovalReport = materia.tooling.casting.ToolingSweepReport;

/** Exact straight-translation sweeps. Inputs remain borrowed; every temporary is closed.
 * Standalone swept solids require supported boundary surfaces. Relation checks
 * may also certify the same predicate from rigorous inner/outer bounds.
 */
class SweptRemoval {
  static function prism(face:Shape, delta:Vector, pieces:Array<Part>):Void {
    final shape = face.extrude(delta.native());
    final part = Part(shape);
    pieces.push(part);
    if (!part.valid()) throw "Invalid boundary-face sweep";
  }

  /** Exact half-space split; each resulting face projects without folds. */
  static function radialSweep(face:Shape, delta:Vector, pieces:Array<Part>):Void {
    final axis = face.faceAxis();
    final d = Vector.fromNative(axis.get_direction()).normalized();
    final projected = delta.subtract(d.scale(delta.dot(d)));
    if (projected.length() > 1e-8) {
      // Split at exact tangent generators of a cylinder, or a cone
      // under purely transverse translation, before extrusion.
      // This prevents a >180-degree face prism from folding over itself.
      final u = projected.normalized();
      final w = u.cross(d).normalized();
      final origin = Vector.fromNative(axis.get_origin());
      final bb = face.bounds();
      final lo = Vector.fromNative(bb.get_min());
      final hi = Vector.fromNative(bb.get_max());
      final length = 2 * (hi.subtract(lo).length() + lo.subtract(origin).length() + 1);
      for (sign in [-1.0, 1.0]) {
        final pose = F.fromRotationMatrix(origin.x, origin.y, origin.z, [u.x, d.x, w.x, u.y, d.y, w.y, u.z, d.z, w.z]);
        final x0 = sign > 0 ? 0.0 : -length;
        final x1 = sign > 0 ? length : 0.0;
        final clip =
          materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(x0, x1, -length, length,
          -length, length), pose));
        var half:Shape;
        {
          defer clip.close();
          half = face.common(clip.shape);
        }
        defer half.close();
        for (j in 0...half.subshapeCount(CadKit.ShapeKind.Face)) {
          final sub = half.subshape(CadKit.ShapeKind.Face, j);
          defer sub.close();
          prism(sub, delta, pieces);
        }
      }
    }
  }

  static function boundarySweep(part:Part, delta:Vector, strict:Bool):{part:Part, complete:Bool} {
    var complete = true;
    if (delta.length() < 1e-8) throw "Removal displacement must be nonzero";
    var pieces:Array<Part> = [];
    try {
      pieces.push(Part(part.shape.cloneShape()));
      pieces.push(part.translated(delta));
      for (i in 0...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final face = part.shape.subshape(CadKit.ShapeKind.Face, i);
        final kind = face.surfaceKind();
        try {
          if (face.surfaceKind() == CadKit.SurfaceKind.Plane) {
            if (Math.abs(Vector.fromNative(face.faceNormal()).dot(delta.normalized())) > 1e-10) {
              prism(face,
                delta,
                pieces);
            }
          } else if (face.surfaceKind() == CadKit.SurfaceKind.Cone) {
            final axis = Vector.fromNative(face.faceAxis().get_direction()).normalized();
            if (axis.cross(delta.normalized()).length() <= 1e-10) prism(face, delta, pieces);
            else if (Math.abs(axis.dot(delta.normalized())) <= 1e-10) radialSweep(face, delta, pieces);
            else if (strict) throw "Unsupported removal boundary surface";
            else complete = false;
          } else if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
            radialSweep(face, delta, pieces);
          } else if (strict) throw "Unsupported removal boundary surface";
          else complete = false;
          face.close();
        } catch (e:Exception) {
          face.close();
          throw 'Boundary face $i ($kind): ' + '$e';
        }
      }
      final result = Part.fuseAll(pieces);
      for (p in pieces) p.close();
      pieces = [result];
      if (!result.valid()) {
        result.close();
        throw "Invalid union of boundary sweeps";
      }
      return {part: result, complete: complete};
    } catch (e:Exception) {
      for (p in pieces) {
        if (!p.shape.isClosed()) p.close();
      }
      throw e;
    }
  }

  public static function sweep(part:Part, delta:Vector):Part {
    return boundarySweep(part, delta, true).part;
  }

  public static function intersectionVolume(a:Part, b:Part):Float {
    final common = a.intersect(b);
    defer common.close();
    final volume = common.volume();
    return volume;
  }

  /** Full-set diagonal clears every possible projected bound along a unit direction. */
  public static function analyze(members:Array<RemovalMember>, contactVolumeToleranceMm3:Float = 1e-5):RemovalReport {
    if (members == null || members.length == 0 || members.length > 256
      || !Math.isFinite(contactVolumeToleranceMm3) || contactVolumeToleranceMm3 < 0) {
      throw "Invalid removal analysis";
    }
    final ids:Array<String> = [];
    var low = Vector(Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY);
    var high = Vector(Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY);
    for (m in members) {
      if (ids.contains(m.id) || m.id == null || m.id == "") throw "Duplicate/invalid removal member";
      ids.push(m.id);
      if (Math.abs(m.direction.length() - 1) > 1e-8) throw "Removal direction must be unit length";
      final b = m.part.shape.bounds();
      final a = Vector.fromNative(b.get_min());
      final c = Vector.fromNative(b.get_max());
      low = Vector(Math.min(low.x, a.x), Math.min(low.y, a.y), Math.min(low.z, a.z));
      high = Vector(Math.max(high.x, c.x), Math.max(high.y, c.y), Math.max(high.z, c.z));
    }
    final travel = high.subtract(low).length() + 1;
    final blocking:Array<PanelBlockingRelation> = [];
    // Exact broad phase: disjoint bounds cannot contain a positive-volume intersection.
    // Accepted pairs use boundary-face sweeps and exact boolean intersections.
    function meets(a:Part, b:Part):Bool {
      final x = a.shape.bounds();
      final y = b.shape.bounds();
      final al = Vector.fromNative(x.get_min());
      final ah = Vector.fromNative(x.get_max());
      final bl = Vector.fromNative(y.get_min());
      final bh = Vector.fromNative(y.get_max());
      return Math.min(ah.x, bh.x) > Math.max(al.x, bl.x) && Math.min(ah.y, bh.y) > Math.max(al.y, bl.y)
        && Math.min(ah.z,
        bh.z) > Math.max(al.z,
        bl.z);
    }
    for (i in 0...members.length) {
      for (j in i + 1...members.length) {
        if (!meets(members[i].part, members[j].part)) continue;
        final volume = intersectionVolume(members[i].part, members[j].part);
        if (volume > contactVolumeToleranceMm3) throw 'Initial overlap ${members[i].id}/${members[j].id}';
      }
    }
    for (a in members) {
      final delta = a.direction.scale(travel);
      final bounds = a.part.shape.bounds();
      final lo = Vector.fromNative(bounds.get_min());
      final hi = Vector.fromNative(bounds.get_max());
      final outerLo = Vector(Math.min(lo.x, lo.x + delta.x),
        Math.min(lo.y, lo.y + delta.y),
        Math.min(lo.z, lo.z + delta.z));
      final outerHi = Vector(Math.max(hi.x, hi.x + delta.x),
        Math.max(hi.y, hi.y + delta.y),
        Math.max(hi.z, hi.z + delta.z));
      final candidates = members.filter(b -> {
        if (b.id == a.id) return false;
        final bb = b.part.shape.bounds();
        final bl = Vector.fromNative(bb.get_min()), bh = Vector.fromNative(bb.get_max());
        final upperVolume = Math.max(0, Math.min(outerHi.x, bh.x) - Math.max(outerLo.x, bl.x)) * Math.max(0,
          Math.min(outerHi.y, bh.y) - Math.max(outerLo.y, bl.y)) * Math.max(0,
          Math.min(outerHi.z, bh.z) - Math.max(outerLo.z, bl.z));
        return upperVolume > contactVolumeToleranceMm3;
      });
      if (candidates.length == 0) continue;
      var swept:{part:Part, complete:Bool};
      try swept = boundarySweep(a.part,
        delta, false) catch (error:Exception) throw 'Removal sweep ${a.id}: ' + '$error';
      var outer:Null<Part> = null;
      defer {
        swept.part.close();
        outer?.close();
      }
      if (!swept.complete) {
        outer = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(outerLo.x, outerHi.x, outerLo.y,
          outerHi.y, outerLo.z, outerHi.z));
      }
      for (b in candidates) {
        // The partial sweep is a subset; the enclosing box is a superset.
        // Either bound can prove the predicate. An unresolved pair stays unsupported.
        if (outer != null && intersectionVolume(outer, b.part) <= contactVolumeToleranceMm3) continue;
        final volume = intersectionVolume(swept.part, b.part);
        if (volume > contactVolumeToleranceMm3) blocking.push({movingId: a.id, blockerId: b.id});
        else if (!swept.complete)
          throw 'Unsupported removal relation ${a.id}/${b.id}: unsupported boundary surface prevents certification';
      }
    }
    blocking.sort((a, b) -> {
      final moving = std.Comparison.compare(a.movingId, b.movingId);
      return moving == 0 ? std.Comparison.compare(a.blockerId, b.blockerId) : moving;
    });
    final order = PanelAssemblyPlan.topological(ids, blocking);
    final assembly = order.copy();
    assembly.reverse();
    return {
      blocking: blocking,
      removalOrder: order,
      assemblyOrder: assembly,
      travelMm: travel,
      contactVolumeToleranceMm3: contactVolumeToleranceMm3
    };
  }
}
