import CabinetProduct.CabinetConnection;
import CabinetToolExchange.CabinetExchangePart;
import materia.collision.CollisionMargins;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.component.CollisionHullFacet;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

typedef CabinetHarnessObservation = {
  harness:String, present:Bool, from:{part:String, connector:String}, to:{
    part:String,
    connector:String
  }
};
typedef CabinetHarnessQualification = {positionErrorM:Float, angleErrorRad:Float, seconds:Float};

/** Operator route/plug process at planning fidelity. Checks actual CAD route
 * pieces and endpoint access; does not certify flexible routing motion, latch
 * forces or electrical continuity. Only each endpoint's own socket contact is
 * allowed; every other route-piece/environment pair remains checked.
 */
class CabinetHarnessPlan {
  public final product:CabinetProduct;
  public function new(product:CabinetProduct) this.product = product;
  public function connection(id:String):CabinetConnection {
    for (value in product.connections) {
      if (value.id == id) {
        return {
          id: value.id,
          harness: value.harness,
          from: {part: value.from.part, connector: value.from.connector},
          to: {part: value.to.part, connector: value.to.connector}
        };
      }
    }
    throw "Unknown cabinet connection";
  }
  /** Explicit nominal kit identity for reference process tests; hardware must supply its own observation. */
  public function referenceKit(id:String):CabinetHarnessObservation {
    final c = connection(id);
    return {harness: c.harness, present: true, from: c.from, to: c.to};
  }
  public function kitFrame(slot:Int):materia.assembly.AssemblyRecord.AssemblyFrame {
    if (slot < 0 || slot >= product.connections.length) throw "Harness kit slot is outside the product connection set";
    return materia.assembly.AssemblyFrames.translation((2 + (slot % 4) * 0.45) * 1000,
      (-1.2 - (slot / 4).toInt() * 0.4) * 1000, 200);
  }
  public function target(backplate:Transform3):Transform3
    return backplate.compose(CabinetToolExchange.metric(product.member("backplate").target).inverse());
  public function solids(id:String):Array<Array<Float>> {
    final facet = CollisionHullFacet.of(product.member(connection(id).harness).component);
    if (facet == null) throw "Harness lost its authored route solids";
    return [for (hull in facet.hulls) [for (value in hull) value * 0.001]];
  }
  public function capsules(id:String):Array<CabinetCollisionProxies.CabinetProxyPrimitive> {
    final cable = cast(product.member(connection(id).harness).component, CabinetParts.CabinetHarness);
    return CabinetCollisionProxies.capsules([for (p in cable.points) Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001)],
      cable.radiusMm * 0.001);
  }
  public function qualify(id:String, pose:Transform3, parts:Array<CabinetExchangePart>,
      observation:CabinetHarnessObservation):CabinetHarnessQualification {
    final c = connection(id);
    if (observation == null || !observation.present || observation.harness != c.harness || observation.from == null
      || observation.to == null || observation.from.part != c.from.part
      || observation.from.connector != c.from.connector || observation.to.part != c.to.part
      || observation.to.connector != c.to.connector) {
      throw "Missing harness or wrong endpoint identity";
    }
    final component = product.member(c.harness).component;
    var position = 0.0;
    var angle = 0.0;
    final endpoints:Array<{part:String, pose:Transform3}> = [];
    for (end in ["from", "to"]) {
      final expected = end == "from" ? c.from : c.to;
      final matched = [for (part in parts) if (part.id == "work/" + expected.part) part];
      if (matched.length != 1) throw "Harness endpoint module is missing or ambiguous";
      final actual = pose.compose(CabinetToolExchange.metric(component.connector(end).frame));
      final destination = matched[0].pose.compose(CabinetToolExchange.metric(product.member(expected.part).component
        .connector(expected.connector).frame));
      position = Math.max(position, actual.translation().sub(destination.translation()).norm());
      angle = Math.max(angle, actual.rotation().angularDistance(destination.rotation()));
      endpoints.push({part: matched[0].id, pose: actual});
    }
    if (!Math.isFinite(position) || !Math.isFinite(angle) || position > 0.0005
      || angle > 0.02) {
      throw "Harness endpoint poses exceed the reference mating tolerance";
    }
    final world = NativeCollisionWorld();
    final objects:Map<Int, String> = [];
    try {
      final environment:Map<String, Array<Int>> = [];
      for (part in parts) {
        if (part.id != "work/" + c.harness) {
          if (environment.exists(part.id)) throw "Harness clearance needs distinct scene members";
          final body = world.addBody(0);
          world.setBodyStatic(body, true);
          world.setBodyPose(body, collisionPose(part.pose));
          final shapes = [];
          if (part.capsules != null) {
            for (piece in part.capsules) {
              final object = world.add(body, collisionPose(piece.pose), piece.geometry);
              shapes.push(object);
              objects.set(object, part.id);
            }
          } else {
            for (hull in part.hulls) {
              final object = world.add(body, Transform3.identity(), Convex(hull));
              shapes.push(object);
              objects.set(object, part.id);
            }
          }
          environment.set(part.id, shapes);
        }
      }
      final cableBody = world.addBody(0);
      world.setBodyPose(cableBody, collisionPose(pose));
      final pieces = capsules(id);
      for (i in 0...pieces.length) {
        final shape = world.add(cableBody, collisionPose(pieces[i].pose), pieces[i].geometry);
        objects.set(shape, "route/" + id + "/" + i);
        final mate = if (i == 0) endpoints[0].part else if (i == pieces.length - 1) endpoints[1].part else null;
        final mateObjects = mate != null ? environment.get(mate) : null;
        if (mateObjects != null) {
          for (object in mateObjects)
            world.setObjectRule(shape, object, Allow, ProcessContact);
        }
      }
      // Reference operator plug-access envelope: a 6 mm diameter approach,
      // 15 mm above each socket. This is not robot/tool reach qualification.
      for (end in endpoints) {
        final body = world.addBody(0);
        final approach = end.pose.compose(Transform3.from(Vec3(0, 0.0105, 0), Quat.identity()));
        world.setBodyPose(body, collisionPose(approach));
        final shape = world.add(body, Transform3.identity(), Box(0.003, 0.0075, 0.003));
        objects.set(shape, "access/" + end.part);
        // The candidate's own cable occupies this access envelope during plug
        // insertion; all installed cables and other objects remain checked.
        world.setBodyRule(body, cableBody, Allow, ProcessContact);
      }
      final violation = world.violation(CollisionMargins.uniform(0.001));
      if (violation != null) {
        final first = objects.get(violation.a);
        final second = objects.get(violation.b);
        var refined = false;
        final revised:Array<CabinetExchangePart> = [for (part in parts) {
          if ((part.id == first || part.id == second) && part.refine != null && part.capsules == null) {
            refined = true;
            {
              id: part.id, pose: part.pose, hulls: part.refine(), refine: null
            };
          } else {
            part;
          }
        }];
        if (refined) {
          world.dispose();
          return qualify(id, pose, revised, observation);
        }
        throw 'Harness $id blocked: ${objects.get(violation.a)} / ${objects.get(violation.b)}';
      }
      world.dispose();
    } catch (error:Exception) {
      world.dispose();
      throw error;
    }
    final cable = cast(component, CabinetParts.CabinetHarness);
    var length = 0.0;
    for (i in 1...cable.points.length) {
      final a = cable.points[i - 1];
      final b = cable.points[i];
      length += Math.sqrt(Math.pow(b.x - a.x, 2) + Math.pow(b.y - a.y, 2) + Math.pow(b.z - a.z, 2)) * 0.001;
    }
    // Reference operator handling and two plug checks, not measured cycle data.
    return {positionErrorM: position, angleErrorRad: angle, seconds: 4 + length / 0.05};
  }
  static function collisionPose(p:Transform3):Transform3 return p;
}
