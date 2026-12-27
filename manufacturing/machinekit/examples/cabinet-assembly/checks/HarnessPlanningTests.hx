import CabinetToolExchange.CabinetExchangePart;
import machinekit.component.CollisionHullFacet;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

class HarnessPlanningTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(work:() -> Void):Void {
    var failed = false;
    try work() catch (_:Exception) failed = true;
    check(failed, "Invalid harness plan must refuse");
  }
  public static function main():Void {
    var product = new CabinetProduct(), plan = new CabinetHarnessPlan(product), parts:Array<CabinetExchangePart> = [];
    for (entry in product.members) {
      if (entry.id == "backplate" || product.modules.contains(entry.id)
        || (entry.id.contains("-support") && !entry.id.startsWith("plate-"))) {
        var facet = CollisionHullFacet.of(entry.component);
        if (facet == null) throw "Harness fixture lost product CAD";
        parts.push({
          id: "work/" + entry.id,
          pose: CabinetToolExchange.metric(entry.target),
          hulls: [for (hull in facet.hulls) [for (v in hull) v * 0.001]]
        });
      }
    }
    var plate = [for (part in parts) if (part.id == "work/backplate") part][0], target = plan.target(plate.pose);
    var seen:Map<String, Bool> = [];
    for (c in product.connections) {
      for (end in [c.from, c.to]) {
        var frame = product.member(end.part).component.connector(end.connector).frame;
        var key = end.part + ":" + frame.x + ":" + frame.y + ":" + frame.z;
        check(!seen.exists(key), "Distinct harnesses cannot reuse the same physical socket");
        seen.set(key, true);
      }
      var observation = plan.referenceKit(c.id), qualification = plan.qualify(c.id, target, parts, observation);
      check(qualification.positionErrorM < 1e-10 && qualification.angleErrorRad < 1e-7 && qualification.seconds > 4,
        "Actual product route endpoints must mate and have a positive modeled duration");
      var hulls = plan.solids(c.id);
      for (hull in hulls) {
        for (i in 0...(hull.length / 3).toInt()) {
          var point = target.transformPointVec(new Vec3(hull[i * 3], hull[i * 3 + 1], hull[i * 3 + 2]));
          check(Math.abs(point.x) < 0.188 && Math.abs(point.y) < 0.168 && point.z < 0.120,
            "Installed route envelope must fit the enclosure cavity and stay below the cover");
        }
      }
      parts.push({id: "work/" + c.harness, pose: target, hulls: hulls});
      println("Qualified harness " + c.id);
    }
    for (c in product.connections) plan.qualify(c.id, target, parts, plan.referenceKit(c.id));
    var first = product.connections[0], observation = plan.referenceKit(first.id);
    var missingObs:CabinetHarnessPlan.CabinetHarnessObservation = {
      harness: observation.harness,
      present: false,
      from: observation.from,
      to: observation.to
    };
    refuses(() -> plan.qualify(first.id, target, parts, missingObs));
    var wrongTo:CabinetHarnessPlan.CabinetHarnessObservation = {
      harness: observation.harness,
      present: true,
      from: observation.from,
      to: {part: "drive-z", connector: observation.to.connector}
    };
    refuses(() -> plan.qualify(first.id, target, parts, wrongTo));
    var wrongFrom:CabinetHarnessPlan.CabinetHarnessObservation = {
      harness: observation.harness,
      present: observation.present,
      from: {part: observation.from.part, connector: "other"},
      to: observation.to
    };
    refuses(() -> plan.qualify(first.id, target, parts, wrongFrom));
    var wrongHarness:CabinetHarnessPlan.CabinetHarnessObservation = {
      harness: "wrong-harness",
      present: observation.present,
      from: observation.from,
      to: observation.to
    };
    refuses(() -> plan.qualify(first.id, target, parts, wrongHarness));
    observation = plan.referenceKit(first.id);
    refuses(() -> plan.qualify(first.id,
      Transform3.from(target.translation().add(new Vec3(0.001, 0, 0)), Quat.identity()), parts, observation));
    var blocked = parts.copy(), route = plan.solids(first.id)[2];
    blocked.push({id: "obstruction", pose: target, hulls: [route]});
    refuses(() -> plan.qualify(first.id, target, blocked, observation));
    println("Harness plans: eight distinct endpoint pairs, CAD routes/access and enclosure bounds passed; missing, wrong, displaced and obstructed inputs refused.");
  }
}
