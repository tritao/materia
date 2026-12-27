package framingkit;

import bimkit.core.Building;
import bimkit.core.Storey;
import bimkit.core.Wall;
import framingkit.SteelFraming.CutMember;

/** The roof underside along the wall run, in trimmed wall coordinates. */
struct SteelRoofHead {
  public final start:Float;
  public final slope:Float;
  public final ridge:Null<Float> = null;
  public final ridgeHeight:Float = 0;
  public final rightSlope:Float = 0;

  // Limit a horizontal top track to the underside at its downhill edge.
  public static function highTop(roof:bimkit.core.Roof, wall:Wall):Float {
    final center = wall.vertical ? wall.x : wall.y;
    final half = SteelFraming.track(wall).web / 2;
    return roof.underside(center + (roof.spec.pitch > 0 ? -half : half));
  }

  public static function resolve(building:Building, wall:Wall, storey:Storey):Null<SteelRoofHead> {
    if (!wall.steelRoofHead && wall.assembly.wallContribution != SteelFraming.ID) return null;
    final roofs = building.roofs.filter(roof -> roof.heads.exists(wall.id));
    if (!wall.steelRoofHead && !roofs.exists(r -> r.spec.form == "mono" && r.spec.cassettePattern != "")) return null;
    SteelFraming.preset(wall);
    if (roofs.length != 1)
      throw new Exception('Wall #${wall.id} needs one roof above its exterior boundary');
    final roof = roofs[0];
    if (roof.spec.form == "mono" && roof.spec.cassettePattern != "" && wall.vertical != roof.alongX()) {
      final center = wall.vertical ? wall.x : wall.y;
      if ((center > (roof.start() + roof.end()) / 2) != (roof.spec.pitch > 0)) return null;
      return new SteelRoofHead(highTop(roof, wall) - storey.elevation, 0);
    }
    if ((roof.spec.form != "mono" && roof.spec.form != "gable") || roof.panels != null
      || wall.vertical != roof.alongX()) {
      throw new Exception('Wall #${wall.id} needs a regular mono-pitch or gable roof sloping along the wall');
    }
    final origin = wall.vertical ? wall.bottom() : wall.left();
    final finish = wall.vertical ? wall.top() : wall.right();
    final start = roof.underside(origin) - storey.elevation;
    final end = roof.underside(finish) - storey.elevation;
    if (roof.spec.form == "mono") return new SteelRoofHead(start, (end - start) / (finish - origin));
    final peak = (roof.start() + roof.end()) / 2;
    final ridgeHeight = roof.underside(peak) - storey.elevation;
    final rate = (ridgeHeight - (roof.underside(roof.start()) - storey.elevation)) / (peak - roof.start());
    if (finish <= peak || origin >= peak) return new SteelRoofHead(start, origin >= peak ? -rate : rate);
    return new SteelRoofHead(start, rate, peak - origin, ridgeHeight, -rate);
  }

  public function at(x:Float):Float {
    final breakAt = ridge;
    return breakAt != null && x > breakAt ? ridgeHeight + rightSlope * (x - breakAt) : start + slope * x;
  }

  public function fit(member:CutMember, thickness:Float, wall:Wall):CutMember {
    final item = member.component;
    final left = at(item.along);
    final right = at(item.along + item.width);
    final breakAt = ridge;
    final pieceSlope = breakAt != null && item.along >= breakAt - 0.000001 ? rightSlope : slope;
    final factor = Math.sqrt(1 + pieceSlope * pieceSlope);
    if (member.role == "top-track") {
      final center = (left + right) / 2;
      if (Math.min(left, right) < 2 * item.height * factor)
        throw new Exception('Roof leaves insufficient frame height on wall #${wall.id}');
      return member.with(component: item.with(base: center - item.height / 2),
        length: item.width * factor, elevation: left, trackSlope: pieceSlope);
    }
    if (member.role == "header" && item.base + item.height > Math.min(left, right) - thickness * factor)
      throw new Exception('Opening header ${item.id} has insufficient roof clearance on wall #${wall.id}');
    if (member.role != "stud" || item.id.endsWith("/below") || item.id.endsWith("/jack-start")
      || item.id.endsWith("/jack-end")) {
      return member;
    }
    final length = Math.max(left, right) - thickness * factor - item.base;
    if (length - Math.abs(right - left) <= 0)
      throw new Exception('Roof leaves insufficient stud height for ${item.id} on wall #${wall.id}');
    return member.with(component: item.with(height: length), length:, headSlope: pieceSlope);
  }
}
