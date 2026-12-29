package materia.cad.parametric;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxonCompiler.DatumAxisData;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.DocumentHxonSchema.HxonPartBody;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDatumAxis;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDatumPlane;
import std.document.Block;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxonPath;

/**
 * Shared `.part.hxon` indexing, vector/plane math, and datum plane/axis resolution used by both
 * `DocumentHxonCompiler` and its collaborators (OCCT B-Rep) and `FeatureGraphLowerer` (Manifold / FeatureGraph IR).
 */
class HxonPartGraph {
  public static function headerPath(header:BlockHeader):String {
    final label = labelOf(header);
    return header.kind + "." + HxonPath.slug(label);
  }

  public static function labelOf(header:BlockHeader):String
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);

  /**
   * The bound features of one kind, from the part and its bodies, by the unique key of their block (`Binding.key`). A path
   * of kind and label would not do: two bodies may each have a `block "Base"`.
   */
  public static function featureIndex<T>(binding:Binding<HxonPart>, root:Array<T>, bodies:Array<HxonPartBody>,
      children:(HxonPartBody) -> Array<T>, header:(T) -> BlockHeader):Map<String, T> {
    final result = Map<String, T>();
    // Bound lists keep the source order of their blocks.
    function add(container:Block, items:Array<T>):Void {
      var next = 0;
      for (child in container.children) {
        if (next < items.length && child.kind == header(items[next]).kind) {
          result.set(binding.key(child) ?? HxonPath.blockPath(child), items[next++]);
        }
      }
    }
    final rootBlock = binding.document.roots[0];
    add(rootBlock, root);
    final bodyBlocks = [for (child in rootBlock.children) if (child.kind == "body") child];
    for (index in 0...bodies.length) add(bodyBlocks[index], children(bodies[index]));
    return result;
  }

  public static function normalizeVector(values:Array<Float>):Null<Vector> {
    if (values.length != 3) return null;
    if (!Math.isFinite(values[0]) || !Math.isFinite(values[1]) || !Math.isFinite(values[2])) return null;
    final vec = Vector(values[0], values[1], values[2]);
    if (vec.length() < 1e-12) return null;
    return vec.normalized();
  }

  public static function requireVector(values:Array<Float>, owner:String):Vector {
    final v = normalizeVector(values);
    if (v == null) throw ParametricError('$owner requires 3 finite non-zero vector components');
    return v;
  }

  public static function basePlane(name:String, x:Float = 0.0, y:Float = 0.0, z:Float = 0.0):Null<Plane> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    final base = switch name {
      case "XY": Plane.XY();
      case "XZ": Plane.XZ();
      case "YZ": Plane.YZ();
      default: return null;
    };
    return (x == 0.0 && y == 0.0 && z == 0.0) ? base : Plane(Vector(x, y, z), base.xDirection, base.normal);
  }

  public static function offsetPlane(base:Plane, x:Float, y:Float, z:Float):Plane {
    if (x == 0.0 && y == 0.0 && z == 0.0) return base;
    return Plane(base.origin.add(Vector(x, y, z)), base.xDirection, base.normal);
  }

  public static function rotateAround(v:Vector, axis:Vector, angle:Float):Vector {
    final c = Math.cos(angle);
    final s = Math.sin(angle);
    return v.scale(c).add(axis.cross(v).scale(s)).add(axis.scale(axis.dot(v) * (1.0 - c)));
  }

  /**
   * Resolve a `datumPlane` block (`offset`, `midplane`, `angle`, `threePoint`, `from` chaining,
   * optional face `support` via callback, and `flipped`). Returns `null` when a required input or
   * face support callback is unavailable (so `FeatureGraphLowerer` can fall back cleanly to OCCT).
   */
  public static function resolveDatumPlane(data:HxonPartDatumPlane, mmPerUnit:Float,
      datumPlaneByRef:(String, String) -> Null<Plane>,
      ?supportResolver:(HxonPartDatumPlane) -> Null<Plane>):Null<Plane> {
    final owner = 'datumPlane "${labelOf(data.header)}"';
    var result:Plane;
    if (data.mode == "threePoint") {
      final o = data.origin;
      final xp = data.x_point;
      final yp = data.y_point;
      if (o == null || xp == null || yp == null || o.length != 3 || xp.length != 3 || yp.length != 3) return null;
      final p0 = Vector(o[0] / mmPerUnit, o[1] / mmPerUnit, o[2] / mmPerUnit);
      final p1 = Vector(xp[0] / mmPerUnit, xp[1] / mmPerUnit, xp[2] / mmPerUnit);
      final p2 = Vector(yp[0] / mmPerUnit, yp[1] / mmPerUnit, yp[2] / mmPerUnit);
      final vx = p1.subtract(p0);
      final vy = p2.subtract(p0);
      final normal = vx.cross(vy);
      if (vx.length() < 1e-12 || normal.length() < 1e-12) return null;
      result = Plane(p0, vx.normalized(), normal.normalized());
    } else {
      final base:Null<Plane> = if (data.support != null) {
        supportResolver == null ? null : supportResolver(data);
      } else if (data.from != null) {
        datumPlaneByRef(data.from, '$owner from');
      } else {
        basePlane(data.base);
      };
      if (base == null) return null;
      final offset = data.offset.value / mmPerUnit;
      if (!Math.isFinite(offset)) return null;
      result = switch data.mode {
        case "offset":
          offset == 0.0 ? base : base.offset(offset);
        case "midplane":
          final second = data.second_offset == null ? 0.0 : data.second_offset.value / mmPerUnit;
          if (!Math.isFinite(second)) return null;
          base.offset((offset + second) * 0.5);
        case "angle":
          final rotAxis = data.axis == null ? base.xDirection : normalizeVector(data.axis);
          if (rotAxis == null) return null;
          final shifted = offset == 0.0 ? base : base.offset(offset);
          final theta = data.angle.value;
          if (!Math.isFinite(theta)) return null;
          final newNormal = rotateAround(shifted.normal, rotAxis, theta).normalized();
          final newX = rotateAround(shifted.xDirection, rotAxis, theta).normalized();
          Plane(shifted.origin, newX, newNormal);
        default:
          return null;
      };
    }
    return data.flipped ? Plane(result.origin, result.xDirection, result.normal.scale(-1)) : result;
  }

  /** Resolve a `datumAxis` block into origin + unit direction, or `null` when invalid. */
  public static function resolveDatumAxis(data:HxonPartDatumAxis, mmPerUnit:Float):Null<DatumAxisData> {
    final dir = normalizeVector(data.direction);
    if (dir == null) return null;
    final ox = data.origin_x.value / mmPerUnit;
    final oy = data.origin_y.value / mmPerUnit;
    final oz = data.origin_z.value / mmPerUnit;
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) return null;
    return {origin: Vector(ox, oy, oz), direction: dir};
  }
}
