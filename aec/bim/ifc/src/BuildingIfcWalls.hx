package materia.bim.ifc;

import materia.bim.IfcGeometry.IfcPlane;
import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcWallPart;
import materia.bim.IfcWallPart.IfcPartGeometry;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.SolidInterference;
import materia.framing.geometry.WallInterference;

/** Framed walls with their sheathing and the installation kits of their openings. */
internal class BuildingIfcWalls {
  public static function encodeWall(ctx:BuildingIfcContext, run:materia.framing.ResolvedFraming.ResolvedWallFraming,
      bases:SolidInterference):Void {
    final wall = run.wall;
    final baseline = wall.faceDepth(false);
    final base = Vector(wall.vertical ? wall.x + baseline : wall.left(),
      wall.vertical ? wall.bottom() : wall.y - baseline, run.storey.elevation);
    function guid(id:String):String return ctx.guid('wall-part:${wall.id}:$id');
    final anchored = run.rivets.length > 0 || wall.steelBase != "none";
    final children = BuildingIfcSteel.steelParts(ctx, wall.id, baseline, run.schedule, false, guid, anchored);
    if (anchored) {
      for (child in children) {
        final solid = ctx.stockByKey.get(child.geometryKey);
        if (solid == null) continue;
        final p = BuildingIfcGeometry.toCadPlane(child.placement);
        // Each blocking part must clear the frame and the clips of neighbouring bays.
        final opening = wall.openings.exists(o -> o.steelReinforced
          && child.source.startsWith(wall.id + "/" + o.id + "/"));
        final group = opening || child.role == "blocking" || child.role == "block-clip" ? child.source : "support";
        bases.add(child.source, group, solid, WallInterference.world(base, wall.vertical, p));
      }
    }
    for (pin in run.rivets) {
      final axes = CassetteGeometry.rivetAxes(pin);
      final placement = Plane(Vector(pin.x, baseline + pin.y, pin.z), axes.xDirection, axes.normal);
      BuildingIfcSteel.addRivet(ctx, pin, {placement: placement, offset: base, vertical: wall.vertical}, bases,
        children, guid);
    }
    encodeWallSheathing(wall, baseline, run.sheathing, guid, children);
    encodeWallOpenings(ctx, wall, guid);
    ctx.parts.set(wall.id, children);
  }

  static function encodeWallSheathing(wall:materia.bim.core.Wall, baseline:Float,
      sheathing:Array<materia.framing.WallSheathing.SheathingPiece>, guid:(String) -> String,
      children:Array<IfcWallPart>):Void {
    for (piece in sheathing) {
      final item = piece.component;
      final origin = IfcPoint3(item.along + item.width / 2, baseline + item.offset, item.base);
      final area = piece.area();
      final inclined = piece.rise != 0;
      final plane = inclined
        ? IfcPlane(origin.add(IfcPoint3(0.0, item.depth / 2, item.height / 2)), IfcPoint3.unitX(),
        IfcPoint3(0.0, -1.0, 0.0))
        : IfcPlane(origin, IfcPoint3.unitX(), IfcPoint3.unitZ());
      final geometry:IfcPartGeometry = inclined
        ? Sweep([for (p in piece.outline()) IfcPoint3(p[0], p[1], 0.0)], item.depth)
        : Box(item.width, item.depth, item.height);
      children.push(IfcWallPart(guid(item.id), '${wall.id}/${item.id}', item.label, piece.face,
        piece.material == "EPS" || piece.face == "cavity" ? Insulation : Panel, piece.material,
        plane, geometry,
        thickness: piece.thickness, area:, volume: area * piece.thickness));
    }
  }

  static function encodeWallOpenings(ctx:BuildingIfcContext, wall:materia.bim.core.Wall, guid:(String) -> String):Void {
    for (o in wall.openings) {
      if (o.bracketPitch > 0) {
        // A wall void cuts its aggregated children too. Attach the kit to the filling
        // and express each sweep relative to the nominal frame origin.
        final kit:Array<IfcWallPart> = [];
        final along = o.along - wall.startTrim;
        for (p in materia.framing.OpeningInstallation.parts(wall, o)) {
          // Wall-local Y points west on a vertical wall. Reflect the outside-in axis only.
          final reverse = wall.exteriorPositive;
          final depth = wall.assembly.thickness;
          final path = [for (q in p.outline) {
            final v = q[p.plan ? 1 : 0];
            final y = reverse ? depth - v : v;
            p.plan ? IfcPoint3(q[0], y, 0.0) : IfcPoint3(y, q[1], 0.0);
          }];
          if (p.signedArea() * (reverse ? -1 : 1) < 0) path.reverse();
          final placement = p.plan
            ? IfcPlane(IfcPoint3(-along, 0.0, p.station - o.sill), IfcPoint3.unitX(), IfcPoint3.unitZ())
            : IfcPlane(IfcPoint3(p.station - along, 0.0, -o.sill), IfcPoint3.unitY(), IfcPoint3.unitX());
          kit.push(IfcWallPart(guid(p.id), wall.id + "/" + p.id, p.role + " (review)", p.role,
            p.role == "reveal" ? Insulation : Panel, p.material, placement, Sweep(path, p.length),
            length: p.length, volume: p.volume()));
        }
        ctx.parts.set(o.id, kit);
      }
    }
  }
}
