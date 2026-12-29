package materia.arch;

import materia.bim.core.FootprintPart;

/** Absolute plan coordinates shared by solid-web floor and ceiling bays. */
class HorizontalLayout {
  public static function opening(hole:materia.arch.BuildingRoomInput.CeilingVoidInput):Result<FootprintPart, String> {
    final key = try Plan.identity(hole.header);
    final x = try Plan.mm(hole.x, key);
    final y = try Plan.mm(hole.y, key);
    final w = try Plan.mm(hole.width, key, true);
    final d = try Plan.mm(hole.depth, key, true);
    if (x > 2147483647 - w || y > 2147483647 - d) return Err('Void #$key exceeds coordinate range');
    return Ok(FootprintPart(key, x, y, w, d));
  }

  public static function station(support:materia.arch.BuildingRoomInput.CeilingSupportInput,
      turned:Bool):Result<Int, String> {
    final key = try Plan.identity(support.header);
    if ((turned ? support.y : support.x).amount != 0) return Err('Support #$key must be perpendicular to the joists');
    return Plan.mm(turned ? support.x : support.y, key);
  }

  public static function split(p:FootprintPart, turned:Bool, s:Int):Array<FootprintPart> {
    if (turned) {
      if (s <= p.x || s >= p.east()) return [p];
      return [
        FootprintPart(p.id, p.x, p.y, s - p.x, p.depth),
        FootprintPart(p.id, s, p.y, p.east() - s, p.depth)
      ];
    }
    if (s <= p.y || s >= p.north()) return [p];
    return [
      FootprintPart(p.id, p.x, p.y, p.width, s - p.y),
      FootprintPart(p.id, p.x, s, p.width, p.north() - s)
    ];
  }
}
