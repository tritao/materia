package materia.building;

import materia.bim.core.Building;
import materia.bim.core.FootprintPart;

/** Furniture with a role. Loose furniture has none. */
struct HousingFixture {
  public final room:String;
  public final label:String;
  public final bounds:FootprintPart;
  public final role:String;
  public function standard():Bool return role == "storage" && bounds.width == 600 && bounds.depth == 600;
}

class HousingFitout {
  public final fixtures:Array<HousingFixture> = [];
  public final tops:Array<FootprintPart> = [];

  public function new(building:Building) {
    for (level in building.storeys) {
      for (room in level.spaces) {
        for (item in room.furniture) {
          if (item.role != "") fixtures.push(HousingFixture(room.id, item.label, item.bounds, item.role));
        }
      }
    }
    final corner = fixtures.find(f -> f.role == "corner");
    if (corner == null) return;
    final c = corner.bounds;
    // The west blank owns the corner. Only merge touching, aligned footprints.
    final west = [c];
    final north:Array<FootprintPart> = [];
    for (f in fixtures) {
      if ((switch f.role {
        case "storage" | "sink" | "hob" | "dishwasher": true;
        default: false;
      })) {
        final b = f.bounds;
        if (f.room != corner.room) return;
        if (b.x == c.x && b.width == c.width) west.push(b);
        else if (b.north() == c.north() && b.depth == c.width) north.push(b);
        else return;
      }
    }
    if (north.length == 0) return;
    west.sort((a, b) -> std.Comparison.compare(a.y, b.y));
    north.sort((a, b) -> std.Comparison.compare(a.x, b.x));
    if (north[0].x != c.east() || west[west.length - 1].id != c.id) return;
    for (i in 1...west.length) {
      if (west[i - 1].north() != west[i].y) return;
    }
    for (i in 1...north.length) {
      if (north[i - 1].east() != north[i].x) return;
    }
    tops.push(FootprintPart("west", c.x, west[0].y, c.width, c.north() - west[0].y));
    tops.push(FootprintPart("north", north[0].x, north[0].y, north[north.length - 1].east() - north[0].x,
      north[0].depth));
  }

  public function csv():Result<String, String> {
    if (tops.length != 2) return Err("Check kitchen corner and continuous worktop runs");
    final rows = ["room,id,role,x_mm,y_mm,width_mm,depth_mm,standard_base"];
    for (f in fixtures) {
      final b = f.bounds;
      rows.push('${f.room},${b.id},${f.role},${b.x},${b.y},${b.width},${b.depth},${f.standard()}');
    }
    for (b in tops) rows.push('a1,${b.id},worktop,${b.x},${b.y},${b.width},${b.depth},false');
    return Ok(rows.join("\n") + "\n");
  }
}
