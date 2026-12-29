package materia.bim;

import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcReader.IfcDocument;
import materia.bim.IfcReader.IfcElementInfo;
import materia.bim.IfcStepParser.IfcStepEntity;
import materia.bim.IfcStepParser.IfcStepValue;

/** World-space triangles of one IFC element: metres, Z-up, counter-clockwise seen from outside. */
struct IfcTriangleMesh {
  /** STEP `#id` of the element. */
  public final entityId:Int;
  public final globalId:String;
  /** Upper-case STEP type name, as in `IfcElementInfo.entityType`. */
  public final entityType:String;
  public final name:String;
  public final storeyName:Null<String>;
  /** Flat `x, y, z` coordinates in metres. */
  public final positions:Array<Float>;
  /** Flat vertex indices, three for each triangle. */
  public final indices:Array<Int>;
  /** Category tint as `0xRRGGBB`. */
  public final colorHex:Int;
  /** 1 for opaque categories. */
  public final opacity:Float;
}

/** Meshes of a document and their bounds in metres. The bounds are zero when there are no meshes. */
class IfcGeometrySummary {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;

  public function new(
    public final meshes:Array<IfcTriangleMesh>,
    public final totalTriangles:Int,
    /** Products with a shape of which nothing could be extracted. Openings and spaces are not counted. */
    public final skippedEntityCount:Int,
    low:IfcPoint3,
    high:IfcPoint3
  ) {
    minX = low.x;
    minY = low.y;
    minZ = low.z;
    maxX = high.x;
    maxY = high.y;
    maxZ = high.z;
  }
}

/** Geometry backend boundary: turns a parsed document into display meshes. */
interface IfcMeshProvider {
  public function extract(doc:IfcDocument):IfcGeometrySummary;
}

/** Entry point for IFC geometry extraction, and the display style of each IFC category. */
class IfcReaderGeometry {
  /** Extracts display meshes with `provider`, by default `PureHaxeIfcMeshProvider`. */
  public static function extract(doc:IfcDocument, ?provider:IfcMeshProvider):IfcGeometrySummary {
    final backend:IfcMeshProvider = provider ?? PureHaxeIfcMeshProvider();
    return backend.extract(doc);
  }

  /** Category tint of an upper-case STEP type name. */
  public static function colorOf(entityType:String):Int return switch entityType {
    case "IFCWALL" | "IFCWALLSTANDARDCASE": 0xe8e3d9;
    case "IFCSLAB" | "IFCFOOTING": 0x9fa3a6;
    case "IFCROOF": 0xa65a42;
    case "IFCDOOR": 0x8a5a36;
    case "IFCWINDOW": 0x8fc9ea;
    case "IFCMEMBER" | "IFCBEAM" | "IFCCOLUMN" | "IFCPLATE" | "IFCMECHANICALFASTENER": 0xa9b4bc;
    case "IFCPIPESEGMENT": 0x2fa8c9;
    case "IFCDUCTSEGMENT" | "IFCCABLECARRIERSEGMENT": 0x4a84c4;
    case "IFCFURNISHINGELEMENT" | "IFCFURNITURE": 0xc49a62;
    case "IFCSTAIR" | "IFCSTAIRFLIGHT": 0xcfc8ba;
    case "IFCCOVERING" | "IFCBUILDINGELEMENTPART": 0xd9d2c3;
    default: 0xb8b8b8;
  };

  public static function opacityOf(entityType:String):Float return entityType == "IFCWINDOW" ? 0.45 : 1.0;
}

/**
 * Dependency-free backend for swept solids (rectangle, circle and polygonal profiles), triangulated and polygonal face
 * sets, faceted B-reps and mapped items. Inner boundaries of profiles and faces are ignored, and Boolean results and
 * curved surfaces are not supported. Convex openings are cut out of the elements that they void, so that the doors and
 * windows in them can be seen.
 */
class PureHaxeIfcMeshProvider implements IfcMeshProvider {
  public function new() {}

  public function extract(doc:IfcDocument):IfcGeometrySummary return IfcGeometryBuilder(doc).build();
}

/** Column-vector affine transform from a local frame. */
private struct Frame {
  public final origin:IfcPoint3;
  public final x:IfcPoint3;
  public final y:IfcPoint3;
  public final z:IfcPoint3;

  public static function identity():Frame
    return Frame(IfcPoint3.zero(), IfcPoint3.unitX(), IfcPoint3.unitY(), IfcPoint3.unitZ());

  public function direction(v:IfcPoint3):IfcPoint3
    return IfcPoint3(x.x * v.x + y.x * v.y + z.x * v.z, x.y * v.x + y.y * v.y + z.y * v.z,
      x.z * v.x + y.z * v.y + z.z * v.z);

  public function point(p:IfcPoint3):IfcPoint3 return origin.add(direction(p));

  /** The transform that applies `local` first and then this one. */
  public function compose(local:Frame):Frame
    return Frame(point(local.origin), direction(local.x), direction(local.y), direction(local.z));

  public function scaled(factor:Float):Frame
    return Frame(Vec.scale(origin, factor), Vec.scale(x, factor), Vec.scale(y, factor), Vec.scale(z, factor));

  public function mirrors():Bool return Vec.dot(Vec.cross(x, y), z) < 0;
}

private struct Plane3 {
  public final normal:IfcPoint3;
  public final offset:Float;

  public function distance(p:IfcPoint3):Float return Vec.dot(normal, p) - offset;
}

/** Triangles of one representation item. `closed` marks a solid with outward faces. */
private struct ItemMesh {
  public final points:Array<IfcPoint3>;
  public final triangles:Array<Int>;
  public final closed:Bool;

  public function transformed(frame:Frame):ItemMesh {
    final flipped = triangles.copy();
    if (frame.mirrors()) {
      for (t in 0...(flipped.length / 3).toInt()) {
        final second = flipped[t * 3 + 1];
        flipped[t * 3 + 1] = flipped[t * 3 + 2];
        flipped[t * 3 + 2] = second;
      }
    }
    return ItemMesh([for (p in points) frame.point(p)], flipped, closed);
  }

  public function usable():Bool
    return triangles.length >= 3 && points.all(p -> p.x.isFinite() && p.y.isFinite() && p.z.isFinite());
}

private class Vec {
  public static function scale(v:IfcPoint3, factor:Float):IfcPoint3
    return IfcPoint3(v.x * factor, v.y * factor, v.z * factor);

  public static function dot(a:IfcPoint3, b:IfcPoint3):Float return a.x * b.x + a.y * b.y + a.z * b.z;

  public static function cross(a:IfcPoint3, b:IfcPoint3):IfcPoint3
    return IfcPoint3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);

  /** The unit vector along `v`, or null when `v` has no direction. */
  public static function unit(v:IfcPoint3):Null<IfcPoint3> {
    final length = Math.sqrt(dot(v, v));
    return length.isFinite() && length > 1e-12 ? scale(v, 1.0 / length) : null;
  }

  /** The unit vector along the part of `v` that is perpendicular to the unit vector `axis`. */
  public static function perpendicular(v:IfcPoint3, axis:IfcPoint3):Null<IfcPoint3> {
    final direction = unit(v);
    if (direction == null) return null;
    final rest = direction.subtract(scale(axis, dot(direction, axis)));
    return dot(rest, rest) < 1e-12 ? null : unit(rest);
  }

  /** An orthonormal X axis for `z`, along `reference` when that is possible. */
  public static function xAxis(z:IfcPoint3, reference:Null<IfcPoint3>):IfcPoint3 {
    final asked = reference == null ? null : perpendicular(reference, z);
    return asked ?? perpendicular(IfcPoint3.unitX(), z) ?? perpendicular(IfcPoint3.unitY(), z) ?? IfcPoint3.unitX();
  }
}

/** Triangulation of simple polygons. */
private class Polygons {
  /** Ear-clips the counter-clockwise polygon of `xs` and `ys`. Always ends, also for a self-intersecting polygon. */
  public static function triangulate(xs:Array<Float>, ys:Array<Float>):Array<Int> {
    final ring = [for (i in 0...xs.length) i];
    final result:Array<Int> = [];
    final tolerance = 1e-12 * extentSquared(xs, ys);
    while (ring.length > 3) {
      final ear = findEar(xs, ys, ring, tolerance);
      final m = ring.length;
      final prev = ring[(ear + m - 1) % m];
      final next = ring[(ear + 1) % m];
      // A vertex on a straight edge leaves no triangle.
      if (turn(xs, ys, prev, ring[ear], next) > tolerance) pushTriangle(result, prev, ring[ear], next);
      ring.splice(ear, 1);
    }
    if (ring.length == 3 && turn(xs, ys, ring[0], ring[1], ring[2]) > tolerance) {
      pushTriangle(result, ring[0], ring[1], ring[2]);
    }
    return result;
  }

  public static function pushTriangle(target:Array<Int>, a:Int, b:Int, c:Int):Void {
    target.push(a);
    target.push(b);
    target.push(c);
  }

  static function findEar(xs:Array<Float>, ys:Array<Float>, ring:Array<Int>, tolerance:Float):Int {
    final m = ring.length;
    var straight = -1;
    var sharpest = 0;
    var sharpestTurn = Math.NEGATIVE_INFINITY;
    for (i in 0...m) {
      final prev = ring[(i + m - 1) % m];
      final curr = ring[i];
      final next = ring[(i + 1) % m];
      final cross = turn(xs, ys, prev, curr, next);
      if (cross > sharpestTurn) {
        sharpest = i;
        sharpestTurn = cross;
      }
      if (cross.abs() <= tolerance) straight = i;
      if (cross > tolerance && !ring.exists(k -> k != prev && k != curr && k != next
        && contains(xs, ys, prev, curr, next, k, tolerance))) {
        return i;
      }
    }
    return straight >= 0 ? straight : sharpest;
  }

  static function contains(xs:Array<Float>, ys:Array<Float>, a:Int, b:Int, c:Int, p:Int, tolerance:Float):Bool {
    // A vertex that repeats a corner does not block the ear.
    for (corner in [a, b, c]) {
      if (xs[p] == xs[corner] && ys[p] == ys[corner]) return false;
    }
    return turn(xs, ys, a, b, p) >= -tolerance && turn(xs, ys, b, c, p) >= -tolerance
      && turn(xs, ys, c, a, p) >= -tolerance;
  }

  static function turn(xs:Array<Float>, ys:Array<Float>, a:Int, b:Int, c:Int):Float
    return (xs[b] - xs[a]) * (ys[c] - ys[a]) - (ys[b] - ys[a]) * (xs[c] - xs[a]);

  public static function area(outline:Array<IfcPoint3>):Float {
    var twice = 0.0;
    // Relative to the first point, so that large coordinates do not lose precision.
    for (i in 1...outline.length - 1) {
      final a = outline[i].subtract(outline[0]);
      final b = outline[i + 1].subtract(outline[0]);
      twice += a.x * b.y - b.x * a.y;
    }
    return twice * 0.5;
  }

  public static function extentSquared(xs:Array<Float>, ys:Array<Float>):Float {
    var size = 0.0;
    for (i in 0...xs.length) size = Math.max(size, Math.max((xs[i] - xs[0]).abs(), (ys[i] - ys[0]).abs()));
    return size * size;
  }

  /** The outline counter-clockwise and without repeated points; null when it bounds no area. */
  public static function cleanOutline(points:Array<IfcPoint3>):Null<Array<IfcPoint3>> {
    if (points.length < 3) return null;
    final extent = extentSquared([for (p in points) p.x], [for (p in points) p.y]);
    function same(a:IfcPoint3, b:IfcPoint3):Bool {
      final d = a.subtract(b);
      return d.x * d.x + d.y * d.y <= extent * 1e-14;
    }
    final result:Array<IfcPoint3> = [];
    for (p in points) {
      if (result.length == 0 || !same(p, result[result.length - 1])) result.push(p);
    }
    while (result.length > 1 && same(result[0], result[result.length - 1])) _ = result.pop();
    if (result.length < 3) return null;
    final signed = area(result);
    if (!signed.isFinite() || signed.abs() <= extent * 1e-12) return null;
    if (signed < 0) result.reverse();
    return result;
  }

  /** Adds the triangles of the planar polygon `ring` of indices into `points`, keeping its orientation. */
  public static function addPlanarFace(points:Array<IfcPoint3>, ring:Array<Int>, target:Array<Int>):Void {
    if (ring.length < 3) return;
    if (ring.length == 3) {
      pushTriangle(target, ring[0], ring[1], ring[2]);
      return;
    }
    var normal = IfcPoint3.zero();
    final base = points[ring[0]];
    for (i in 1...ring.length - 1)
      normal = normal.add(Vec.cross(points[ring[i]].subtract(base), points[ring[i + 1]].subtract(base)));
    final z = Vec.unit(normal);
    if (z == null) return;
    final x = Vec.xAxis(z, null);
    final y = Vec.cross(z, x);
    final local = [for (index in ring) points[index].subtract(base)];
    for (corner in triangulate([for (p in local) Vec.dot(p, x)], [for (p in local) Vec.dot(p, y)]))
      target.push(ring[corner]);
  }
}

/** Subtracts convex openings from triangle meshes in metres. */
private class VoidCutter {
  static inline final EPSILON:Float = 1e-5;

  /** The face planes of a closed convex mesh; null for any other mesh. */
  public static function convexPlanes(mesh:ItemMesh):Null<Array<Plane3>> {
    if (!mesh.closed) return null;
    final planes:Array<Plane3> = [];
    for (t in 0...(mesh.triangles.length / 3).toInt()) {
      final a = mesh.points[mesh.triangles[t * 3]];
      final b = mesh.points[mesh.triangles[t * 3 + 1]];
      final c = mesh.points[mesh.triangles[t * 3 + 2]];
      final normal = Vec.unit(Vec.cross(b.subtract(a), c.subtract(a)));
      if (normal == null) continue;
      final plane = Plane3(normal, Vec.dot(normal, a));
      if (planes.exists(p -> Vec.dot(p.normal, normal) > 1.0 - 1e-9 && (p.offset - plane.offset).abs() < EPSILON)) {
        continue;
      }
      if (mesh.points.exists(p -> plane.distance(p) > EPSILON)) return null;
      planes.push(plane);
    }
    return planes.length < 4 ? null : planes;
  }

  /**
   * `host` without the part inside `opening`. The sides of the hole are added when `hostPlanes` bound the uncut host;
   * a host that is not convex gets a hole without sides.
   */
  public static function cut(host:ItemMesh, hostPlanes:Null<Array<Plane3>>, opening:ItemMesh,
      openingPlanes:Array<Plane3>):ItemMesh {
    final points = host.points.copy();
    final triangles:Array<Int> = [];
    function emit(polygon:Array<IfcPoint3>, reversed:Bool):Void {
      final first = points.length;
      for (p in polygon) points.push(p);
      for (i in 1...polygon.length - 1) {
        if (reversed) Polygons.pushTriangle(triangles, first, first + i + 1, first + i);
        else Polygons.pushTriangle(triangles, first, first + i, first + i + 1);
      }
    }
    for (t in 0...(host.triangles.length / 3).toInt()) {
      final corners = [for (i in 0...3) host.triangles[t * 3 + i]];
      var inside = [for (index in corners) host.points[index]];
      final outside:Array<Array<IfcPoint3>> = [];
      for (plane in openingPlanes) {
        final parts = split(inside, plane, true);
        if (parts.outside.length >= 3) outside.push(parts.outside);
        inside = parts.inside;
        if (inside.length < 3) break;
      }
      if (inside.length < 3) Polygons.pushTriangle(triangles, corners[0], corners[1], corners[2]);
      else for (polygon in outside) emit(polygon, false);
    }
    if (hostPlanes != null) {
      for (t in 0...(opening.triangles.length / 3).toInt()) {
        var inside = [for (i in 0...3) opening.points[opening.triangles[t * 3 + i]]];
        for (plane in hostPlanes) {
          inside = split(inside, plane, false).inside;
          if (inside.length < 3) break;
        }
        if (inside.length >= 3) emit(inside, true);
      }
    }
    return ItemMesh(points, triangles, false);
  }

  /** Splits a convex polygon. One in the plane is inside when `keepFlush` is set and it faces the same way. */
  static function split(polygon:Array<IfcPoint3>, plane:Plane3, keepFlush:Bool):{
    inside:Array<IfcPoint3>,
    outside:Array<IfcPoint3>
  } {
    final distances = [for (p in polygon) plane.distance(p)];
    final above = distances.exists(d -> d > EPSILON);
    final below = distances.exists(d -> d < -EPSILON);
    if (!above && !below) {
      final normal = Vec.cross(polygon[1].subtract(polygon[0]), polygon[2].subtract(polygon[0]));
      return keepFlush && Vec.dot(normal, plane.normal) > 0 ? {inside: polygon, outside: []}
        : {inside: [], outside: polygon};
    }
    if (!above) return {inside: polygon, outside: []};
    if (!below) return {inside: [], outside: polygon};
    final inside:Array<IfcPoint3> = [];
    final outside:Array<IfcPoint3> = [];
    for (i in 0...polygon.length) {
      final j = (i + 1) % polygon.length;
      final from = distances[i];
      final to = distances[j];
      if (from <= EPSILON) inside.push(polygon[i]);
      if (from >= -EPSILON) outside.push(polygon[i]);
      if ((from > EPSILON && to < -EPSILON) || (from < -EPSILON && to > EPSILON)) {
        final crossing = polygon[i].add(Vec.scale(polygon[j].subtract(polygon[i]), from / (from - to)));
        inside.push(crossing);
        outside.push(crossing);
      }
    }
    return {inside: inside, outside: outside};
  }
}

/** Resolves the placements and shapes of one document. Unknown and malformed entities give no geometry. */
private class IfcGeometryBuilder {
  /** Limit on nested placements and mapped items, which can be cyclic in a malformed file. */
  static inline final MAX_DEPTH = 64;
  static inline final CIRCLE_SEGMENTS = 12;

  final placements:Map<Int, Frame> = [];
  /** `IfcOpeningElement` ids by the id of the element that they void. */
  final openingsByHost:Map<Int, Array<Int>> = [];

  public function new(final doc:IfcDocument) {
    for (opening => host in doc.voidsByOpening) {
      final list = openingsByHost.get(host);
      if (list == null) openingsByHost.set(host, [opening]);
      else list.push(opening);
    }
  }

  public function build():IfcGeometrySummary {
    final world = Frame.identity().scaled(lengthScale());
    final meshes:Array<IfcTriangleMesh> = [];
    var skipped = 0;
    var totalTriangles = 0;
    var low = IfcPoint3(Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY);
    var high = IfcPoint3(Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY);
    for (entity in doc.entities) {
      if (entity.typeName == "IFCOPENINGELEMENT" || entity.typeName == "IFCSPACE" || shapeOf(entity) == null) continue;
      final element = doc.elementById(entity.id);
      final mesh = element == null ? null : elementMesh(element, entity, world);
      if (mesh == null) {
        skipped++;
        continue;
      }
      meshes.push(mesh);
      totalTriangles += (mesh.indices.length / 3).toInt();
      for (i in 0...(mesh.positions.length / 3).toInt()) {
        final x = mesh.positions[i * 3];
        final y = mesh.positions[i * 3 + 1];
        final z = mesh.positions[i * 3 + 2];
        low = IfcPoint3(Math.min(low.x, x), Math.min(low.y, y), Math.min(low.z, z));
        high = IfcPoint3(Math.max(high.x, x), Math.max(high.y, y), Math.max(high.z, z));
      }
    }
    if (meshes.length == 0) {
      low = IfcPoint3.zero();
      high = IfcPoint3.zero();
    }
    return IfcGeometrySummary(meshes, totalTriangles, skipped, low, high);
  }

  function elementMesh(element:IfcElementInfo, entity:IfcStepEntity, world:Frame):Null<IfcTriangleMesh> {
    final items = cutOpenings(productItems(entity, world), openingsByHost.get(entity.id) ?? [], world);
    final positions:Array<Float> = [];
    final indices:Array<Int> = [];
    for (item in items) {
      // Cutting leaves unused points behind, which must not count towards the bounds.
      final remap:Map<Int, Int> = [];
      for (index in item.triangles) {
        final known = remap.get(index);
        if (known != null) {
          indices.push(known);
          continue;
        }
        final next = (positions.length / 3).toInt();
        final p = item.points[index];
        positions.push(p.x);
        positions.push(p.y);
        positions.push(p.z);
        remap.set(index, next);
        indices.push(next);
      }
    }
    if (indices.length == 0) return null;
    return IfcTriangleMesh(element.entityId, element.globalId, element.entityType, element.name, element.storeyName,
      positions, indices, IfcReaderGeometry.colorOf(element.entityType),
      IfcReaderGeometry.opacityOf(element.entityType));
  }

  function cutOpenings(items:Array<ItemMesh>, openings:Array<Int>, world:Frame):Array<ItemMesh> {
    if (openings.length == 0 || items.length == 0) return items;
    final cutters:Array<ItemMesh> = [];
    for (id in openings) {
      final entity = doc.getEntity(id);
      if (entity == null) continue;
      for (item in productItems(entity, world)) cutters.push(item);
    }
    final hostPlanes = [for (item in items) VoidCutter.convexPlanes(item)];
    final result = items.copy();
    for (cutter in cutters) {
      final planes = VoidCutter.convexPlanes(cutter);
      if (planes == null) continue;
      for (i in 0...result.length) result[i] = VoidCutter.cut(result[i], hostPlanes[i], cutter, planes);
    }
    return result;
  }

  // ---- Units and placements ----

  /** Metres in one length unit of the document. */
  function lengthScale():Float {
    final projectId = doc.project?.entityId;
    final project = projectId == null ? null : doc.getEntity(projectId);
    final assigned = project == null ? null : entityArg(project, 8);
    final units = assigned != null && assigned.typeName == "IFCUNITASSIGNMENT" ? [assigned]
      : doc.entitiesOfType("IFCUNITASSIGNMENT");
    for (assignment in units) {
      for (id in IfcReader.refListArg(assignment.args, 0)) {
        final unit = doc.getEntity(id);
        if (unit != null && IfcReader.enumArg(unit.args, 1) == "LENGTHUNIT") return unitScale(unit, 0);
      }
    }
    return 1.0;
  }

  function unitScale(unit:IfcStepEntity, depth:Int):Float {
    if (unit.typeName == "IFCSIUNIT") return prefixScale(IfcReader.enumArg(unit.args, 2));
    // Feet and inches are a measure with a unit of their own.
    final factor = unit.typeName == "IFCCONVERSIONBASEDUNIT" ? entityArg(unit, 3) : null;
    if (factor == null || depth >= MAX_DEPTH) return 1.0;
    final value = numberArg(factor, 0);
    final base = entityArg(factor, 1);
    if (value == null || !value.isFinite() || value <= 0) return 1.0;
    return base == null ? value : value * unitScale(base, depth + 1);
  }

  static function prefixScale(prefix:Null<String>):Float return switch prefix {
    case "KILO": 1000.0;
    case "HECTO": 100.0;
    case "DECA": 10.0;
    case "DECI": 0.1;
    case "CENTI": 0.01;
    case "MILLI": 0.001;
    case "MICRO": 0.000001;
    default: 1.0;
  };

  /** World frame of an `IfcLocalPlacement`, in the units of the document. */
  function placement(entity:Null<IfcStepEntity>, depth:Int = 0):Frame {
    if (entity == null || entity.typeName != "IFCLOCALPLACEMENT" || depth > MAX_DEPTH) return Frame.identity();
    final known = placements.get(entity.id);
    if (known != null) return known;
    final result = placement(entityArg(entity, 0), depth + 1).compose(axisPlacement(entityArg(entity, 1)));
    placements.set(entity.id, result);
    return result;
  }

  /** Frame of an `IfcAxis2Placement3D` or `IfcAxis2Placement2D`; the identity when there is none. */
  function axisPlacement(entity:Null<IfcStepEntity>):Frame {
    if (entity == null) return Frame.identity();
    final origin = coordinates(entityArg(entity, 0)) ?? IfcPoint3.zero();
    final flat = entity.typeName == "IFCAXIS2PLACEMENT2D";
    if (!flat && entity.typeName != "IFCAXIS2PLACEMENT3D") return Frame.identity();
    final axis = flat ? null : coordinates(entityArg(entity, 1));
    final z = (axis == null ? null : Vec.unit(axis)) ?? IfcPoint3.unitZ();
    final x = Vec.xAxis(z, coordinates(entityArg(entity, flat ? 1 : 2)));
    return Frame(origin, x, Vec.cross(z, x), z);
  }

  /** `IfcCartesianTransformationOperator3D`, also with a scale for each axis. It can mirror. */
  function transformOperator(entity:Null<IfcStepEntity>):Frame {
    if (entity == null || !entity.typeName.startsWith("IFCCARTESIANTRANSFORMATIONOPERATOR3D")) return Frame.identity();
    final axis3 = coordinates(entityArg(entity, 4));
    final z = (axis3 == null ? null : Vec.unit(axis3)) ?? IfcPoint3.unitZ();
    final x = Vec.xAxis(z, coordinates(entityArg(entity, 0)));
    final right = Vec.cross(z, x);
    final axis2 = coordinates(entityArg(entity, 1));
    final y = axis2 != null && Vec.dot(axis2, right) < 0 ? Vec.scale(right, -1.0) : right;
    final scale = numberArg(entity, 3) ?? 1.0;
    return Frame(coordinates(entityArg(entity, 2)) ?? IfcPoint3.zero(), Vec.scale(x, scale),
      Vec.scale(y, numberArg(entity, 5) ?? scale), Vec.scale(z, numberArg(entity, 6) ?? scale));
  }

  // ---- Shapes ----

  /** The `IfcProductDefinitionShape` of a product, or null for an entity without one. */
  function shapeOf(entity:IfcStepEntity):Null<IfcStepEntity> {
    final shape = entityArg(entity, 6);
    return shape != null && shape.typeName == "IFCPRODUCTDEFINITIONSHAPE" ? shape : null;
  }

  /** The representation items of a product in world space. */
  function productItems(entity:IfcStepEntity, world:Frame):Array<ItemMesh> {
    final shape = shapeOf(entity);
    if (shape == null) return [];
    final all = [for (id in IfcReader.refListArg(shape.args, 2)) doc.getEntity(id)];
    // Other representations are simplified or for plans; take them only when there is no body.
    final bodies = all.filter(r -> r != null && IfcReader.strArg(r.args, 1) == "Body");
    final frame = world.compose(placement(entityArg(entity, 5)));
    final result:Array<ItemMesh> = [];
    for (representation in bodies.length > 0 ? bodies : all) addRepresentation(representation, frame, 0, result);
    return result;
  }

  function addRepresentation(representation:Null<IfcStepEntity>, frame:Frame, depth:Int,
      target:Array<ItemMesh>):Void {
    if (representation == null) return;
    for (id in IfcReader.refListArg(representation.args, 3)) {
      final item = doc.getEntity(id);
      if (item == null) continue;
      if (item.typeName == "IFCMAPPEDITEM") {
        final source = entityArg(item, 0);
        if (source == null || depth >= MAX_DEPTH) continue;
        final mapped = transformOperator(entityArg(item, 1)).compose(axisPlacement(entityArg(source, 0)));
        addRepresentation(entityArg(source, 1), frame.compose(mapped), depth + 1, target);
        continue;
      }
      final mesh = itemMesh(item)?.transformed(frame);
      if (mesh != null && mesh.usable()) target.push(mesh);
    }
  }

  function itemMesh(item:IfcStepEntity):Null<ItemMesh> return switch item.typeName {
    case "IFCEXTRUDEDAREASOLID": extrusion(item);
    case "IFCTRIANGULATEDFACESET": triangulatedFaceSet(item);
    case "IFCPOLYGONALFACESET": polygonalFaceSet(item);
    case "IFCFACETEDBREP": facetedBrep(item);
    default: null;
  };

  function extrusion(item:IfcStepEntity):Null<ItemMesh> {
    final outline = profileOutline(entityArg(item, 0));
    final along = coordinates(entityArg(item, 2)) ?? IfcPoint3.unitZ();
    final direction = Vec.unit(along);
    final depth = numberArg(item, 3);
    if (outline == null || direction == null || depth == null || depth <= 0) return null;
    // An extrusion within the plane of its profile has no volume.
    if (direction.z.abs() < 1e-9) return null;
    final offset = Vec.scale(direction, depth);
    final n = outline.length;
    final triangles:Array<Int> = [];
    final cap = Polygons.triangulate([for (p in outline) p.x], [for (p in outline) p.y]);
    for (t in 0...(cap.length / 3).toInt()) {
      final a = cap[t * 3];
      final b = cap[t * 3 + 1];
      final c = cap[t * 3 + 2];
      Polygons.pushTriangle(triangles, a, c, b);
      Polygons.pushTriangle(triangles, n + a, n + b, n + c);
    }
    for (i in 0...n) {
      final j = (i + 1) % n;
      Polygons.pushTriangle(triangles, i, j, n + j);
      Polygons.pushTriangle(triangles, i, n + j, n + i);
    }
    // Extruding downwards turns the faces inside out.
    if (direction.z < 0) triangles.reverse();
    final points = outline.concat([for (p in outline) p.add(offset)]);
    return ItemMesh(points, triangles, true).transformed(axisPlacement(entityArg(item, 1)));
  }

  /** Counter-clockwise outer boundary of a profile in its XY plane; null for unsupported profiles. */
  function profileOutline(profile:Null<IfcStepEntity>):Null<Array<IfcPoint3>> {
    if (profile == null) return null;
    switch profile.typeName {
      case "IFCRECTANGLEPROFILEDEF":
        final width = numberArg(profile, 3);
        final height = numberArg(profile, 4);
        if (width == null || height == null || width <= 0 || height <= 0) return null;
        final x = width * 0.5;
        final y = height * 0.5;
        return placedOutline(profile, [IfcPoint3(-x, -y), IfcPoint3(x, -y), IfcPoint3(x, y), IfcPoint3(-x, y)]);
      case "IFCCIRCLEPROFILEDEF":
        final radius = numberArg(profile, 3);
        if (radius == null || radius <= 0) return null;
        return placedOutline(profile, [for (i in 0...CIRCLE_SEGMENTS) {
          final angle = 2.0 * Math.PI * i / CIRCLE_SEGMENTS;
          IfcPoint3(radius * Math.cos(angle), radius * Math.sin(angle));
        }]);
      case "IFCARBITRARYCLOSEDPROFILEDEF" | "IFCARBITRARYPROFILEDEFWITHVOIDS":
        return Polygons.cleanOutline(curvePoints(entityArg(profile, 2)));
      default:
        return null;
    }
  }

  function placedOutline(profile:IfcStepEntity, outline:Array<IfcPoint3>):Null<Array<IfcPoint3>> {
    final frame = axisPlacement(entityArg(profile, 2));
    return Polygons.cleanOutline([for (p in outline) frame.point(p)]);
  }

  function curvePoints(curve:Null<IfcStepEntity>):Array<IfcPoint3> {
    if (curve == null) return [];
    if (curve.typeName == "IFCPOLYLINE") return pointsOf(IfcReader.refListArg(curve.args, 0)) ?? [];
    if (curve.typeName != "IFCINDEXEDPOLYCURVE") return [];
    final points = pointList(entityArg(curve, 0));
    final segments = listArg(curve, 1);
    if (segments.length == 0) return points;
    final result:Array<IfcPoint3> = [];
    for (segment in segments) {
      switch segment {
        case Typed(kind, indices):
          final corners = pick(points, indices);
          if (corners == null) return [];
          if (kind == "IFCARCINDEX" && corners.length == 3) addArc(corners[0], corners[1], corners[2], result);
          else for (p in corners) result.push(p);
        default:
          return [];
      }
    }
    return result;
  }

  /** Adds the arc from `a` over `b` to `c`, with as many segments for each turn as a circle profile. */
  static function addArc(a:IfcPoint3, b:IfcPoint3, c:IfcPoint3, target:Array<IfcPoint3>):Void {
    target.push(a);
    final u = b.subtract(a);
    final v = c.subtract(a);
    final d = 2.0 * (u.x * v.y - u.y * v.x);
    final uu = u.x * u.x + u.y * u.y;
    final vv = v.x * v.x + v.y * v.y;
    if (d.abs() > 1e-9 * (uu + vv)) {
      final center = IfcPoint3(a.x + (v.y * uu - u.y * vv) / d, a.y + (u.x * vv - v.x * uu) / d);
      final radius = Math.sqrt((a.x - center.x) * (a.x - center.x) + (a.y - center.y) * (a.y - center.y));
      final start = Math.atan2(a.y - center.y, a.x - center.x);
      var sweep = Math.atan2(c.y - center.y, c.x - center.x) - start;
      // The points turn left when `d` is positive.
      if (d > 0 && sweep <= 0) sweep += 2.0 * Math.PI;
      if (d < 0 && sweep >= 0) sweep -= 2.0 * Math.PI;
      final count = Math.max(2, Math.ceil(sweep.abs() * CIRCLE_SEGMENTS / (2.0 * Math.PI))).toInt();
      for (i in 1...count) {
        final angle = start + sweep * i / count;
        target.push(IfcPoint3(center.x + radius * Math.cos(angle), center.y + radius * Math.sin(angle)));
      }
    } else {
      target.push(b);
    }
    target.push(c);
  }

  function triangulatedFaceSet(item:IfcStepEntity):Null<ItemMesh> {
    final points = pointList(entityArg(item, 0));
    final order = listArg(item, 4);
    final triangles:Array<Int> = [];
    for (face in listArg(item, 3)) {
      final ring = faceRing(face, order, points.length);
      if (ring != null && ring.length == 3) Polygons.pushTriangle(triangles, ring[0], ring[1], ring[2]);
    }
    return ItemMesh(points, triangles, isClosed(item, 2));
  }

  function polygonalFaceSet(item:IfcStepEntity):Null<ItemMesh> {
    final points = pointList(entityArg(item, 0));
    final order = listArg(item, 3);
    final triangles:Array<Int> = [];
    for (id in IfcReader.refListArg(item.args, 2)) {
      final face = doc.getEntity(id);
      if (face == null || face.args.length == 0) continue;
      final ring = faceRing(face.args[0], order, points.length);
      if (ring != null) Polygons.addPlanarFace(points, ring, triangles);
    }
    return ItemMesh(points, triangles, isClosed(item, 1));
  }

  /** The `IfcFaceOuterBound` of a face, or its first bound when none is marked as the outer one. */
  function outerBound(face:IfcStepEntity):Null<IfcStepEntity> {
    var first:Null<IfcStepEntity> = null;
    for (id in IfcReader.refListArg(face.args, 0)) {
      final bound = doc.getEntity(id);
      if (bound == null) continue;
      if (bound.typeName == "IFCFACEOUTERBOUND") return bound;
      if (first == null) first = bound;
    }
    return first;
  }

  function facetedBrep(item:IfcStepEntity):Null<ItemMesh> {
    final shell = entityArg(item, 0);
    if (shell == null) return null;
    final points:Array<IfcPoint3> = [];
    final triangles:Array<Int> = [];
    for (id in IfcReader.refListArg(shell.args, 0)) {
      final face = doc.getEntity(id);
      if (face == null) continue;
      final bound = outerBound(face);
      final loop = bound == null ? null : entityArg(bound, 0);
      if (bound == null || loop == null || loop.typeName != "IFCPOLYLOOP") continue;
      final corners = pointsOf(IfcReader.refListArg(loop.args, 0));
      if (corners == null) continue;
      if (bound.args.length > 1 && bound.args[1].match(BoolVal(false))) corners.reverse();
      final first = points.length;
      for (p in corners) points.push(p);
      Polygons.addPlanarFace(points, [for (i in 0...corners.length) first + i], triangles);
    }
    return ItemMesh(points, triangles, true);
  }

  // ---- STEP values ----

  function entityArg(entity:IfcStepEntity, index:Int):Null<IfcStepEntity> {
    final id = IfcReader.refArg(entity.args, index);
    return id == null ? null : doc.getEntity(id);
  }

  /** A number, also one in a typed value such as `IFCLENGTHMEASURE(0.3048)`. */
  static function numberArg(entity:IfcStepEntity, index:Int):Null<Float> {
    if (index >= entity.args.length) return null;
    return switch entity.args[index] {
      case Typed(_, inner): IfcReader.toFloat(inner);
      case other: IfcReader.toFloat(other);
    };
  }

  static function listArg(entity:IfcStepEntity, index:Int):Array<IfcStepValue> {
    return index < entity.args.length ? itemsOf(entity.args[index]) : [];
  }

  static function itemsOf(value:IfcStepValue):Array<IfcStepValue> return switch value {
    case List(items): items;
    default: [];
  };

  static function isClosed(entity:IfcStepEntity, index:Int):Bool
    return index < entity.args.length && entity.args[index].match(BoolVal(true));

  /** An `IfcCartesianPoint` or `IfcDirection`; a missing Z is zero. */
  static function coordinates(entity:Null<IfcStepEntity>):Null<IfcPoint3> {
    if (entity == null || (entity.typeName != "IFCCARTESIANPOINT" && entity.typeName != "IFCDIRECTION")) return null;
    return tuple(listArg(entity, 0));
  }

  static function tuple(values:Array<IfcStepValue>):Null<IfcPoint3> {
    final x = IfcReader.floatArg(values, 0);
    final y = IfcReader.floatArg(values, 1);
    return x == null || y == null ? null : IfcPoint3(x, y, IfcReader.floatArg(values, 2) ?? 0.0);
  }

  /** The points with these ids; null when one is missing. */
  function pointsOf(ids:Array<Int>):Null<Array<IfcPoint3>> {
    final result:Array<IfcPoint3> = [];
    for (id in ids) {
      final p = coordinates(doc.getEntity(id));
      if (p == null) return null;
      result.push(p);
    }
    return result;
  }

  /** The rows of an `IfcCartesianPointList2D` or `3D`; empty when one is malformed. */
  static function pointList(entity:Null<IfcStepEntity>):Array<IfcPoint3> {
    if (entity == null || !entity.typeName.startsWith("IFCCARTESIANPOINTLIST")) return [];
    final result:Array<IfcPoint3> = [];
    for (row in listArg(entity, 0)) {
      final p = tuple(itemsOf(row));
      if (p == null) return [];
      result.push(p);
    }
    return result;
  }

  /** Points by a list of 1-based indices; null when one is out of range. */
  static function pick(points:Array<IfcPoint3>, indices:IfcStepValue):Null<Array<IfcPoint3>> {
    final ring = faceRing(indices, [], points.length);
    return ring == null ? null : [for (index in ring) points[index]];
  }

  /** 0-based point indices of a face. A non-empty `order` is the face set's `PnIndex`, which maps to the points. */
  static function faceRing(face:IfcStepValue, order:Array<IfcStepValue>, count:Int):Null<Array<Int>> {
    final result:Array<Int> = [];
    for (corner in itemsOf(face)) {
      var index = indexOf(corner);
      if (index != null && order.length > 0) index = index < order.length ? indexOf(order[index]) : null;
      if (index == null || index >= count) return null;
      result.push(index);
    }
    return result;
  }

  static function indexOf(value:IfcStepValue):Null<Int> {
    if (value is Integer(n)) {
      if (n >= 1 && n <= 0x7fffffff) return n.toInt() - 1;
    }
    return null;
  }
}
