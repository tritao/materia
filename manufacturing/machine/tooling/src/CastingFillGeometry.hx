package materia.machine.tooling;

import materia.cad.Shape;
import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Model;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import std.collections.ReadonlyArray;

/** Native geometry backend for the existing critical-level fill analysis.
 * Bounds size the clipping tools only. Every returned region, section and volume
 * is an exact BREP Boolean; neither voxels nor sampled levels are introduced.
 * The caller owns returned parts and closes this backend independently.
 */
class CastingFillGeometry implements std.Disposable {
  final source:Part;
  final low:Vector;
  final high:Vector;
  final padding:Float;
  var closed = false;
  var heightsCache:Null<Array<Float>>;
  static inline final EPS = 1e-7;

  public function new(public final sourceId:String, part:Part) {
    if (part.volume() <= EPS || part.shape.subshapeCount(CadKit.ShapeKind.Solid)
      == 0) {
      throw "Fill geometry needs a positive solid: " + sourceId;
    }
    final bounds = part.shape.bounds();
    low = Vector.fromNative(bounds.get_min());
    high = Vector.fromNative(bounds.get_max());
    padding = Math.max(1, high.subtract(low).length());
    final cloned = part.shape.cloneShape();
    cloned.setThreadedFaces([]);
    final unnamed = GeometryNamingPolicy.applyToShape(cloned, DisplayOnly);
    unnamed.key = null;
    source = Part(unnamed);
  }

  function ensureOpen():Void {
    if (closed) throw "Closed fill geometry: " + sourceId;
  }

  /** Exact global height interval. Bounds only place enclosing planes; native
   * shape distance determines the actual extrema, including curved edges.
   */
  public function heightInterval():Array<Float> {
    ensureOpen();
    final scope = Scope();
    defer scope.close();
    final lower = low.z - padding;
    final upper = high.z + padding;
    final bottom = scope.own(plane(lower));
    final top = scope.own(plane(upper));
    final result = [lower + source.shape.distance(bottom.shape), upper - source.shape.distance(top.shape)];
    return result;
  }

  /** The complete height extrema of each conic/straight boundary edge, plus
   * its vertices. Finite planes enclose the whole XY projection, so exact
   * shape distance measures height rather than a distance to a plane edge.
   * Higher-order boundary curves need a stationary-point solver; never use
   * their bounds as a claimed critical level.
   */
  public function criticalHeights():ReadonlyArray<Float> {
    ensureOpen();
    if (heightsCache != null) return heightsCache;
    final scope = Scope();
    try {
      final lower = low.z - padding;
      final upper = high.z + padding;
      final bottom = scope.own(plane(lower));
      final top = scope.own(plane(upper));
      final heights:Array<Float> = [];
      for (index in 0...source.shape.subshapeCount(CadKit.ShapeKind.Vertex)) {
        final vertex = scope.own(Model(source.shape.subshape(CadKit.ShapeKind.Vertex, index)));
        heights.push(vertex.shape.position().get_z());
      }
      for (index in 0...source.shape.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = scope.own(Model(source.shape.subshape(CadKit.ShapeKind.Edge, index)));
        final kind = edge.shape.curveKind();
        if (kind == CadKit.CurveKind.Line) continue;
        if (kind == CadKit.CurveKind.Circle) {
          final axis = edge.shape.edgeAxis();
          final nz = axis.get_direction().get_z();
          final cz = axis.get_origin().get_z();
          if (Math.abs(nz) >= 1.0 - 1e-12) {
            heights.push(cz);
            continue;
          }
          final r = axis.get_radius();
          if (Math.abs(edge.shape.edgeLength() - 2.0 * Math.PI * r) <= 1e-4 * Math.max(1.0, r)) {
            final dz = r * Math.sqrt(Math.max(0.0, 1.0 - nz * nz));
            heights.push(cz - dz);
            heights.push(cz + dz);
            continue;
          }
        } else if (kind != CadKit.CurveKind.Ellipse && kind != CadKit.CurveKind.Parabola
          && kind != CadKit.CurveKind.Hyperbola) {
          throw "Unsupported fill critical-height curve: "
            + sourceId + " (kind " + kind + ")";
        }
        heights.push(lower + edge.shape.distance(bottom.shape));
        heights.push(upper - edge.shape.distance(top.shape));
      }
      std.Comparison.sort(heights);
      final result:Array<Float> = [];
      for (height in heights) {
        if (result.length == 0 || height - result[result.length - 1] > EPS) result.push(height);
      }
      scope.close();
      heightsCache = result.copy();
      return result;
    } catch (error:Exception) {
      scope.close();
      throw error;
    }
  }

  function plane(height:Float):Sketch {
    return Sketch.rectangle(high.x - low.x + 2 * padding,
      high.y - low.y + 2 * padding,
      Plane(Vector((low.x + high.x) / 2, (low.y + high.y) / 2, height), Vector.X(), Vector.Z()));
  }

  function clipBox(minZ:Float, maxZ:Float):Part {
    final raw = Shape.box(high.x - low.x + 2 * padding, high.y - low.y + 2 * padding, maxZ - minZ);
    final unnamed = GeometryNamingPolicy.applyToShape(raw, DisplayOnly);
    final shifted = unnamed.translate(Vector(low.x - padding, low.y - padding, minZ).native());
    unnamed.close();
    shifted.key = null;
    return Part(shifted);
  }

  function clipShapeSolids(target:Shape, minZ:Float, maxZ:Float):Part {
    ensureOpen();
    if (!Math.isFinite(minZ + maxZ) || maxZ <= minZ) throw "Invalid fill clipping interval: " + sourceId;
    final count = target.subshapeCount(CadKit.ShapeKind.Solid);
    if (count == 0) return Part(Shape.compound([]));
    return Scope.run(scope -> {
      final solids:Array<Shape> = [];
      final straddling:Array<Shape> = [];
      for (index in 0...count) {
        final solid = scope.own(Model(target.subshape(CadKit.ShapeKind.Solid, index))).shape;
        final b = solid.bounds();
        final z0 = b.get_min().get_z(), z1 = b.get_max().get_z();
        if (z1 <= minZ + EPS || z0 >= maxZ - EPS) continue;
        if (z0 >= minZ - EPS && z1 <= maxZ + EPS) {
          solids.push(solid);
        } else {
          straddling.push(solid);
        }
      }
      if (straddling.length > 0) {
        final tool = scope.own(clipBox(minZ, maxZ));
        final input = straddling.length == 1 ? straddling[0] : scope.own(Model(Shape.compound(straddling))).shape;
        input.key = null;
        final common = scope.own(Model(input.common(tool.shape)));
        // At an exact event plane the common may also contain a cap face or
        // edge. Only solids are air/resin volume; retain no lower-dimensional
        // contact as a connection or as a stand-in solid.
        for (index in 0...common.shape.subshapeCount(CadKit.ShapeKind.Solid)) {
          solids.push(scope.own(Model(common.shape.subshape(CadKit.ShapeKind.Solid, index))).shape);
        }
      }
      final result = Shape.compound(solids);
      result.key = null;
      return scope.own(Part(result));
    });
  }

  function clipped(minZ:Float, maxZ:Float):Part {
    return clipShapeSolids(source.shape, minZ, maxZ);
  }

  /** Clip an existing monotone region from below at `height`: exact `region ∩ [height, ∞)`. */
  public function clipAboveRegion(region:Part, height:Float):Part {
    ensureOpen();
    if (!Math.isFinite(height)) throw "Invalid fill height: " + sourceId;
    if (height >= high.z + padding) return Part(Shape.compound([]));
    if (height <= low.z - padding) return Part(region.shape.cloneShape());
    return clipShapeSolids(region.shape, height, high.z + padding);
  }

  /** Extract sorted positive-volume solid air components from an already-clipped `above` region. */
  public static function solidComponents(region:Part):Array<Part> {
    final parts:Array<Part> = [];
    try {
      for (index in 0...region.shape.subshapeCount(CadKit.ShapeKind.Solid)) {
        final s = region.shape.subshape(CadKit.ShapeKind.Solid, index);
        s.key = null;
        final part = Part(s);
        if (part.volume() > EPS) parts.push(part);
        else part.close();
      }
      parts.sort((a, b) -> {
        final x = a.massProperties(), y = b.massProperties();
        for (difference in [
          x.centerOfMass.x - y.centerOfMass.x,
          x.centerOfMass.y - y.centerOfMass.y,
          x.centerOfMass.z - y.centerOfMass.z,
          x.volume - y.volume
        ]) {
          if (Math.abs(difference) > EPS) return difference < 0 ? -1 : 1;
        }
        return 0;
      });
      return parts;
    } catch (error:Exception) {
      for (part in parts) part.close();
      throw error;
    }
  }

  /** Exact BREP volumes below every height in ascending `heights` via parallel binary-split slab integration. */
  public function belowVolumes(heights:ReadonlyArray<Float>):Array<Float> {
    ensureOpen();
    return source.shape.zSlabVolumes(heights);
  }

  /** Exact BREP air-escape screen above every height in ascending `heights`: true when `above(h)` has
      either no solids or a single connected positive-volume solid touching `open` over area > EPS. */
  public function ventedAboveScreen(open:Model, heights:ReadonlyArray<Float>):Array<Bool> {
    ensureOpen();
    return source.shape.zVentedAbove(open.shape, heights, EPS);
  }

  public function below(height:Float):Part {
    ensureOpen();
    if (!Math.isFinite(height)) throw "Invalid fill height: " + sourceId;
    if (height <= low.z - padding) return Part(Shape.compound([]));
    if (height >= high.z + padding) return Part(source.shape.cloneShape());
    return clipped(low.z - padding, height);
  }

  public function above(height:Float):Part {
    ensureOpen();
    if (!Math.isFinite(height)) throw "Invalid fill height: " + sourceId;
    if (height >= high.z + padding) return Part(Shape.compound([]));
    if (height <= low.z - padding) return Part(source.shape.cloneShape());
    return clipped(height, high.z + padding);
  }

  public function section(height:Float):Model {
    ensureOpen();
    if (!Math.isFinite(height)) throw "Invalid fill section height: " + sourceId;
    return Model(source.shape.section(Vector(0, 0, height).native(), Vector.Z().native()));
  }

  /** Boolean solids preserve positive-area connectivity. A mere point or edge
   * at an event plane cannot join two air volumes into one solid.
   */
  public function airComponents(height:Float):Array<Part> {
    final region = above(height);
    final parts:Array<Part> = [];
    try {
      for (index in 0...region.shape.subshapeCount(CadKit.ShapeKind.Solid)) {
        final part = Part(region.shape.subshape(CadKit.ShapeKind.Solid, index));
        if (part.volume() > EPS) parts.push(part);
        else part.close();
      }
      region.close();
      parts.sort((a, b) -> {
        final x = a.massProperties(), y = b.massProperties();
        for (difference in [
          x.centerOfMass.x - y.centerOfMass.x,
          x.centerOfMass.y - y.centerOfMass.y,
          x.centerOfMass.z - y.centerOfMass.z,
          x.volume - y.volume
        ]) {
          if (Math.abs(difference) > EPS) return difference < 0 ? -1 : 1;
        }
        return 0;
      });
      return parts;
    } catch (error:Exception) {
      if (!region.shape.isClosed()) region.close();
      for (part in parts) part.close();
      throw error;
    }
  }

  /** Geometry identity within one fingerprinted source/level. A duplicate key
   * among disconnected components is rejected by the fill analysis rather
   * than resolved by native topology order. Rounding is for identity only.
   */
  public static function componentKey(part:Part):String {
    final p = part.massProperties();
    final c = p.centerOfMass;
    final t = p.inertia;
    final values = [p.volume, p.surfaceArea, c.x, c.y, c.z, t.xx, t.xy, t.xz, t.yy, t.yz, t.zz];
    final quantized = [for (value in values) value.roundTo(6)];
    var vertices:Array<Array<Float>> = [];
    for (index in 0...part.shape.subshapeCount(CadKit.ShapeKind.Vertex)) {
      final vertex = part.shape.subshape(CadKit.ShapeKind.Vertex, index);
      defer vertex.close();
      final point = vertex.position();
      vertices.push([for (value in [point.get_x(), point.get_y(), point.get_z()]) value.roundTo(6)]);
    }
    // Canonical strings determine the existing order; compute each once,
    // rather than allocating two JSON trees on every sort comparison.
    final keyed = [for (vertex in vertices) {
      vertex: vertex, key: materia.tooling.ToolingCodec.canonical(vertex)
    }];
    keyed.sort((a, b) -> std.Comparison.compare(a.key, b.key));
    vertices = [for (row in keyed) row.vertex];
    // No bounding box enters identity: native bounds may include triangulation
    // tolerances and are reserved for sizing Boolean tools.
    final digest = materia.tooling.ToolingCodec.digest({
      moments: quantized,
      vertices: vertices
    });
    return "region-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(24));
  }

  public function highestPoint():Vector {
    ensureOpen();
    final heights = criticalHeights();
    final height = heights[heights.length - 1];
    final scope = Scope();
    defer scope.close();
    final cap = scope.own(plane(height));
    final common = scope.own(Model(source.shape.common(cap.shape)));
    final points:Array<Vector> = [];
    for (index in 0...common.shape.subshapeCount(CadKit.ShapeKind.Vertex)) {
      final vertex = scope.own(Model(common.shape.subshape(CadKit.ShapeKind.Vertex, index)));
      points.push(Vector.fromNative(vertex.shape.position()));
    }
    points.sort((a, b) -> a.x != b.x ? std.Comparison.compare(a.x, b.x) : std.Comparison.compare(a.y, b.y));
    if (points.length == 0
      || Math.abs(points[0].z - height) > 1e-5) {
      throw "Unsupported exact fill ceiling point: " + sourceId;
    }
    final result = points[0];
    return result;
  }

  /** Project all tooling at/above the fill plane, including a contacting face.
   * The existing exact swept-volume construction supplies the projection.
   */
  public function projectedOpening(height:Float):Model {
    ensureOpen();
    return Scope.run(scope -> {
      final contact = scope.own(section(height)), upper = scope.own(above(height));
      if (upper.volume() <= EPS) return contact;
      final sweep = scope.own(SweptRemoval.sweep(upper, Vector(0, 0, -(high.z - height + padding))));
      final projected =
        scope.own(Model(sweep.shape.section(Vector(0, 0, height).native(), Vector.Z().native())));
      return scope.own(Model(projected.shape.fuse(contact.shape)));
    });
  }

  /** Conservative projected widths of potential ceiling patches. Refinement
   * joins same-domain faces before measuring, so Boolean seams cannot turn a
   * broad roof into apparently narrow strips. A non-axial curved face uses
   * its full projected width; it may overestimate its upward-facing portion.
   */
  public function ceilingWidths(opening:Model):Array<{widthMm:Float, face:Model}> {
    ensureOpen();
    final refined = source.refined(), result:Array<{widthMm:Float, face:Model}> = [];
    try {
      for (index in 0...refined.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        var face = Model(refined.shape.subshape(CadKit.ShapeKind.Face, index));
        try {
          var kind = face.shape.surfaceKind(), possible = false;
          if (kind == CadKit.SurfaceKind.Plane) possible = face.shape.faceNormal().get_z() > 1e-10;
          else if (kind == CadKit.SurfaceKind.Cylinder) {
            final axis = Vector.fromNative(face.shape.faceAxis().get_direction()).normalized();
            possible = Math.abs(axis.z) < 1 - 1e-10;
          } else if (kind == CadKit.SurfaceKind.Cone) {
            final axis = Vector.fromNative(face.shape.faceAxis().get_direction()).normalized();
            possible = Math.abs(axis.z) < 1 - 1e-10 || face.shape.faceNormal().get_z() > 1e-10;
          } else {
            throw "Unsupported fill ceiling surface: " + sourceId;
          }
          if (!possible) {
            face.close();
            continue;
          }
          final remaining = Model(face.shape.cut(opening.shape));
          face.close();
          face = remaining;
          if (face.shape.area() <= EPS) {
            face.close();
            continue;
          }
          final bounds = face.shape.bounds(), a = bounds.get_min(), b = bounds.get_max();
          result.push({widthMm: Math.min(b.get_x() - a.get_x(), b.get_y() - a.get_y()), face: face});
        } catch (error:Exception) {
          if (!face.shape.isClosed()) face.close();
          throw error;
        }
      }
      refined.close();
      return result;
    } catch (error:Exception) {
      if (!refined.shape.isClosed()) refined.close();
      for (item in result) item.face.close();
      throw error;
    }
  }

  public function close():Void {
    if (!closed) {
      closed = true;
      source.close();
    }
  }

  public function dispose():Void {
    close();
  }
}
