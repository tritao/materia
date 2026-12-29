package materia.bim.core;

import materia.bim.core.PolygonRoom.PolygonPart;

/** A wall-hosted outdoor floor. Coordinates are in building space, in mm. */
struct ExteriorDeck {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final wall:String;
  public final west:Float;
  public final south:Float;
  public final east:Float;
  public final north:Float;
  public final top:Float;
  public final guardLength:Float;
  public final parts:Array<PolygonPart>;
  public final outwardFall:Int = 0;
  public final jointWidth:Int = 0;
  public final wallGap:Int = 0;

  public function framed():Bool return parts.exists(p -> p.id.contains(":derived:guard-rail-"));

  public function planParts():Array<PolygonPart> {
    if (jointWidth > 0) return parts.filter(p -> p.role != "edge-web" && p.role != "edge-seat");
    if (!framed()) return parts;
    return parts.filter(p -> !p.id.contains(":derived:guard-") || p.id.contains(":derived:guard-rail-"));
  }

  public function areaM2():Float return (east - west) * (north - south) / 1e6;
  public function contains(x:Float, y:Float):Bool return x >= west && x <= east && y >= south && y <= north;
  public function overlaps(x:Float, y:Float, right:Float, back:Float):Bool
    return west < right && east > x && south < back && north > y;
}
