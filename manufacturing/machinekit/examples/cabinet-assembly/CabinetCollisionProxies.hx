import collisionkit.CollisionGeometry;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.bytes.Bytes;

typedef CabinetProxyPrimitive = {
  pose:Transform3, geometry:CollisionGeometry, bounds:Array<Float>
};

/** Conservative planning geometry. Exact contact solids remain separate and
 * are requested only when a proxy blocks a tight margin or intended contact.
 * Coordinates and padding use the caller's unit; capsule routes use metres.
 */
class CabinetCollisionProxies {
  static function corners(low:Array<Float>, high:Array<Float>, padding:Float):Array<Float> {
    if (!Math.isFinite(padding) || padding < 0) throw "Proxy padding must be finite and nonnegative";
    for (i in 0...3) {
      if (!Math.isFinite(low[i]) || !Math.isFinite(high[i]) || low[i] > high[i])
        throw "Planning proxy needs finite ordered bounds";
    }
    var result:Array<Float> = [];
    for (x in [low[0] - padding, high[0] + padding]) {
      for (y in [low[1] - padding, high[1] + padding]) {
        for (z in [low[2] - padding, high[2] + padding]) {
          result.push(x);
          result.push(y);
          result.push(z);
        }
      }
    }
    return result;
  }
  public static function box(pieces:Array<Array<Float>>, padding:Float = 0):Array<Float> {
    if (pieces == null || pieces.length == 0) throw "Planning proxy needs source solids";
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (piece in pieces) {
      if (piece == null || piece.length < 12
        || piece.length % 3 != 0) {
        throw "Planning source hull needs complete vertices";
      }
      for (i in 0...piece.length) {
        var value = piece[i], axis = i % 3;
        if (!Math.isFinite(value)) throw "Planning source hull is not finite";
        low[axis] = Math.min(low[axis], value);
        high[axis] = Math.max(high[axis], value);
      }
    }
    return corners(low, high, padding);
  }
  public static function meshBox(vertices:Bytes, count:Int, padding:Float):Array<Float> {
    if (vertices == null || count < 4
      || vertices.length < count * 24) {
      throw "Planning proxy needs a complete source mesh";
    }
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in 0...count * 3) {
      var value = vertices.getDouble(i * 8), axis = i % 3;
      if (!Math.isFinite(value)) throw "Planning source mesh is not finite";
      low[axis] = Math.min(low[axis], value);
      high[axis] = Math.max(high[axis], value);
    }
    return corners(low, high, padding);
  }
  /** One enclosing convex per named member; authored compounds are retained
   * only for members whose actual clearance requires refinement. */
  public static function snapshot(source:cadbridge.CellCollisionSnapshot, precise:Map<String, Bool>,
      ?resolve:(String) -> Null<Array<Array<Float>>>):cadbridge.CellCollisionSnapshot {
    var groups:Map<String, Array<cadbridge.CellCollisionSnapshot.CellHullObservation>> = [];
    var order:Array<String> = [];
    function collect(h:cadbridge.CellCollisionSnapshot.CellHullObservation):Void {
      var found = groups.get(h.member);
      if (found == null) {
        found = [];
        groups.set(h.member, found);
        order.push(h.member);
      }
      found.push(h);
    }
    for (h in source.hulls) collect(h);
    for (part in source.parts) {
      var pieces = switch part.collision {
        case Hull(points): [points];
        case Pieces(parts): parts;
        case _: throw "Cabinet planning expects enclosing source solids";
      };
      var p = part.frame, s = part.metresPerUnit;
      var at = source.root.inverse().compose(Transform3.from(new Vec3(p.x * s, p.y * s, p.z * s),
        new Quat(p.qx, p.qy, p.qz, p.qw)));
      for (i in 0...pieces.length) {
        collect(cadbridge.CellCollisionSnapshot.observation(part.member + "/source/" + i,
          part.owner ?? robotkit.collision.CollisionSceneBuilder.CollisionOwner.Fixture,
          [for (v in pieces[i]) v * s], at, false, part.member));
      }
    }
    var result:Array<cadbridge.CellCollisionSnapshot.CellHullObservation> = [];
    for (member in order) {
      var list = groups.get(member);
      if (list == null || list.length == 0) continue;
      var first:cadbridge.CellCollisionSnapshot.CellHullObservation = list[0];
      var analytic = false;
      for (h in list) {
        if (h.geometry != null) analytic = true;
      }
      var refined = precise.exists(member) && resolve != null && !analytic ? resolve(member) : null;
      if (refined != null) {
        for (i in 0...refined.length) {
          result.push(cadbridge.CellCollisionSnapshot.observation(member + "/precise/" + i,
            first.owner, refined[i], first.pose, first.tool, member));
        }
      } else if (analytic || precise.exists(member) || list.length == 1 || (member).startsWith("dock/")) {
        for (h in list) result.push(h);
      } else {
        var inverse = first.pose.inverse();
        var points = [for (h in list) robotkit.collision.CollisionClearance.placed(h.vertices,
          inverse.compose(h.pose))];
        result.push(cadbridge.CellCollisionSnapshot.observation(member + "/proxy", first.owner, box(points), first.pose,
          first.tool, member));
      }
    }
    return new cadbridge.CellCollisionSnapshot(source.controller, source.root, [], result);
  }
  public static function capsules(route:Array<Vec3>, radius:Float):Array<CabinetProxyPrimitive> {
    if (route == null || route.length < 2 || !Math.isFinite(radius) || radius <= 0)
      throw "Harness proxies need a route and positive finite radius";
    var result:Array<CabinetProxyPrimitive> = [];
    for (i in 1...route.length) {
      var from = route[i - 1], to = route[i], delta = to.sub(from), length = delta.norm();
      if (!Math.isFinite(length) || length <= 0) throw "Harness proxy segments must have positive finite length";
      var unit = delta.scale(1 / length);
      var rotation = unit.z < -1 + 1e-12 ? new Quat(1, 0, 0, 0) : new Quat(-unit.y, unit.x, 0, 1 + unit.z).normalized();
      result.push({
        pose: Transform3.from(from.add(to).scale(0.5), rotation),
        geometry: Capsule(radius, length / 2),
        bounds: corners([-radius, -radius, -length / 2 - radius], [radius, radius, length / 2 + radius], 0)
      });
    }
    return result;
  }
}
