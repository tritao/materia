package bimkit.ifc;

import bimkit.IfcGeometry.IfcPlane;
import bimkit.IfcGeometry.IfcPoint3;
import bimkit.IfcWallPart;

/** Finish courses of polygon rooms and sloped decks, as parts of the slab or wall they lie on. */
internal class BuildingIfcCourses {
  public static function encodeRoomCourses(ctx:BuildingIfcContext):Void {
    for (item in framingkit.RoomCourse.resolve(ctx.building)) {
      final panel = item.part;
      final course = item.course;
      final tag = item.id();
      final key = panel.id;
      final children = ctx.children(key);
      final path = [for (p in panel.path) IfcPoint3(p.x, p.y, 0.0)];
      if (bimkit.core.PolygonRoom.area(panel.path) < 0) path.reverse();
      final material = course.layer.material;
      children.push(IfcWallPart(ctx.guid('room-part:$tag'), tag,
        material, item.role, Panel, material,
        IfcPlane(IfcPoint3(0.0, 0.0, course.offset), IfcPoint3.unitX(), IfcPoint3.unitZ()),
        Sweep(path, course.layer.thickness), thickness: item.thickness(), area: item.area(), volume: course.volume));
      ctx.parts.set(key, children);
    }
  }

  public static function encodeSlopedDecks(ctx:BuildingIfcContext):Void {
    // Deck slab placements are at the first corner's elevation, with world XY.
    // Sweep each vertical section across the level axis to preserve course thickness.
    for (level in ctx.building.storeys) {
      for (deck in level.decks) {
        if (deck.outwardFall > 0) {
          for (p in deck.parts) {
            final a = p.path[0];
            final b = p.path[2];
            final acrossX = p.slopeX == 0;
            final span = acrossX ? b.x - a.x : b.y - a.y;
            final run = acrossX ? b.y - a.y : b.x - a.x;
            final rise = p.rise(b.x, b.y);
            final children:Array<IfcWallPart> = [];
            function course(role:String, material:String, offset:Float, height:Float):Void {
              final tag = deck.id + "/exterior/" + role;
              final plane = IfcPlane(IfcPoint3(a.x, a.y, offset),
                acrossX ? IfcPoint3.unitY() : IfcPoint3(-1.0, 0.0, 0.0),
                acrossX ? IfcPoint3.unitX() : IfcPoint3.unitY());
              final end = acrossX ? run : -run;
              final path = [
                IfcPoint3(0.0, 0.0, 0.0),
                IfcPoint3(end, rise, 0.0),
                IfcPoint3(end, rise + height, 0.0),
                IfcPoint3(0.0, height, 0.0)
              ];
              if (!acrossX) path.reverse();
              children.push(IfcWallPart(ctx.guid('deck:$tag'), tag, p.label,
                role, Panel, material, plane, Sweep(path, span), thickness: height, area: span * run,
                volume: span * run * height));
            }
            if (p.assembly != null) {
              for (c in p.layers()) course("surface-" + c.layer.id, c.layer.material, c.offset, c.layer.thickness);
            } else if (p.role == "") course("base", "Concrete", 0, p.height);
            else course(p.role, p.role == "movement-seal" ? "Flexible joint" : "Metal", 0, p.height);
            ctx.parts.set(p.id, children);
          }
        }
      }
    }
  }
}
