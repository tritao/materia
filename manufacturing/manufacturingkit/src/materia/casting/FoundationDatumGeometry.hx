package materia.casting;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingCavities.CastingFace3;
import materia.casting.FoundationDatumScheme.FoundationDatum;
import materia.casting.FoundationDatumScheme.FoundationDatumInsert;

/** Nominal reference-frame consistency, in source coordinates. These numerical
 * tolerances are identity checks, not manufacturing tolerances or proof that a
 * physical contact patch is available after cutting, lining or finishing.
 */
@:allow(materia.casting) class FoundationDatumGeometry {
  static inline final POSITION_EPS_MM = 1e-7;
  static inline final DIRECTION_EPS = 1e-8;

  static function validate(scheme:FoundationDatumScheme,
      envelope:Array<CastingPrism>,
      features:Array<CastingFeature>,
      inserts:Array<FoundationDatumInsert>):Void {
    final bodyFaces = CastingCavities.boundary(envelope);
    final cavities = CastingCavities.derive(envelope, features);
    for (datum in FoundationDatumScheme.FoundationDatums.ordered(scheme)) {
      switch datum.reference {
        case BodyFace(faceId):
          face(datum, bodyFaces.filter(face -> face.id == faceId), 1);
        case FeatureFace(featureId, faceId):
          final cavity = cavities.filter(cavity -> cavity.featureId == featureId)[0];
          switch cavity.geometry {
            case Prisms(pieces):
              // A cavity boundary points into material; the casting face points into the cavity.
              face(datum, CastingCavities.boundary(pieces).filter(face -> face.id == faceId), -1);
            case SolidIntersection(_, _, _), UnsupportedGeometry(_):
              // Reference validation emits the unresolved feature record; no surrogate frame.
          }
        case InsertHole(insertId, holeId):
          final insert = inserts.filter(insert -> insert.id == insertId)[0];
          final hole = insert.holes.filter(hole -> hole.id == holeId)[0];
          final entry = F.compose(insert.pose, hole.frame);
          if (distance(datum.frame, entry) > POSITION_EPS_MM || !aligned(datum.frame,
            entry, 0, 0, 1)) {
            throw "Datum frame does not match source hole entry: " + datum.id;
          }
        case InsertInterface(insertId, interfaceId):
          final insert = inserts.filter(insert -> insert.id == insertId)[0];
          final requirement = insert.interfaces.filter(requirement -> requirement.id == interfaceId)[0];
          switch requirement.geometry {
            case Plane(frame):
              final source = F.compose(insert.pose, frame);
              final normal = F.transformVector(source, 0, 0, 1);
              final separation = normal.x * (datum.frame.x
                - source.x) + normal.y * (datum.frame.y - source.y) + normal.z * (datum.frame.z - source.z);
              if (Math.abs(separation) > POSITION_EPS_MM || !aligned(datum.frame,
                source, 0, 0, 1)) {
                throw "Datum frame does not match source interface plane: " + datum.id;
              }
            case Line(frame):
              final source = F.compose(insert.pose, frame);
              final direction = F.transformVector(source, 1, 0, 0);
              final x = datum.frame.x - source.x;
              final y = datum.frame.y - source.y;
              final z = datum.frame.z - source.z;
              final along = x * direction.x + y * direction.y + z * direction.z;
              final dx = x - along * direction.x;
              final dy = y - along * direction.y;
              final dz = z - along * direction.z;
              if (Math.sqrt(dx * dx + dy * dy + dz * dz) > POSITION_EPS_MM || !aligned(datum.frame,
                source, 1, 0, 0)) {
                throw "Datum frame does not match source interface line: " + datum.id;
              }
          }
      }
    }
  }

  static function aligned(a:AssemblyFrame, b:AssemblyFrame, x:Float, y:Float, z:Float):Bool {
    final first = F.transformVector(a, x, y, z);
    final second = F.transformVector(b, x, y, z);
    final dx = first.x - second.x;
    final dy = first.y - second.y;
    final dz = first.z - second.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz) <= DIRECTION_EPS;
  }

  static function distance(a:AssemblyFrame, b:AssemblyFrame):Float {
    final x = a.x - b.x;
    final y = a.y - b.y;
    final z = a.z - b.z;
    return Math.sqrt(x * x + y * y + z * z);
  }

  static function face(datum:FoundationDatum, faces:Array<CastingFace3>, materialNormalSign:Float):Void {
    final direction = F.transformVector(datum.frame, 0, 0, 1);
    for (face in faces) {
      final points = face.points;
      var nx = 0.0;
      var ny = 0.0;
      var nz = 0.0;
      // Newell's area normal tolerates collinear vertices introduced by exact clipping.
      for (i in 0...points.length) {
        final a = points[i];
        final b = points[(i + 1) % points.length];
        nx += (a.y - b.y) * (a.z + b.z);
        ny += (a.z - b.z) * (a.x + b.x);
        nz += (a.x - b.x) * (a.y + b.y);
      }
      final length = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (length <= 1e-12) continue;
      nx /= length;
      ny /= length;
      nz /= length;
      final dx = direction.x - materialNormalSign * nx;
      final dy = direction.y - materialNormalSign * ny;
      final dz = direction.z - materialNormalSign * nz;
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) > DIRECTION_EPS) continue;
      final origin = points[0];
      final planeDistance = nx
        * (datum.frame.x - origin.x) + ny * (datum.frame.y - origin.y) + nz * (datum.frame.z - origin.z);
      if (Math.abs(planeDistance) > POSITION_EPS_MM) continue;
      var inside = true;
      for (i in 0...points.length) {
        final a = points[i];
        final b = points[(i + 1) % points.length];
        final x = b.x - a.x;
        final y = b.y - a.y;
        final z = b.z - a.z;
        final px = datum.frame.x - a.x;
        final py = datum.frame.y - a.y;
        final pz = datum.frame.z - a.z;
        final cross = nx * (y * pz - z * py) + ny * (z * px - x * pz) + nz * (x * py - y * px);
        if (cross < -POSITION_EPS_MM * Math.sqrt(x * x + y * y + z * z)) inside = false;
      }
      if (inside) return;
    }
    throw "Datum frame does not match referenced face: " + datum.id;
  }
}
