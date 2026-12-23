package framingkit;

import bimkit.core.Building;
import bimkit.core.PanelLayer;
import bimkit.core.PolygonRoom.PolygonPart;

/** A room finish has a horizontal footprint even for mitred skirting.
    Board thickness is measured across the trim, sweep height vertically. */
struct RoomCourse {
  public final level:String;
  public final role:String;
  public final part:PolygonPart;
  public final course:PanelLayer;

  public function id():String return part.id + "/" + course.layer.id;
  public function thickness():Float return role == "skirting" ? part.depth : course.layer.thickness;
  public function area():Float return course.volume / thickness();
  public function length():Float return role == "skirting" ? part.length() : 0.0;

  public static function resolve(building:Building):Array<RoomCourse> {
    final result:Array<RoomCourse> = [];
    for (level in building.storeys) {
      function append(role:String, parts:Null<Array<PolygonPart>>):Void {
        if (parts != null) for (part in parts) for (course in part.layers())
          result.push(new RoomCourse(level.id, role, part, course));
      }
      function room(id:String):Void {
        append("floor-finish", building.floorFinishes.get(id));
        append("skirting", building.skirtings.get(id));
        append("room-ceiling", building.roomCeilings.get(id));
      }
      for (p in level.polygons) room(p.id);
      for (s in level.spaces) room(s.id);
    }
    return result;
  }
}
