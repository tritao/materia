package materia.bim.ifc;

import materia.bim.IfcCeiling;
import materia.bim.IfcGeometry.IfcPlane;
import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcWallPart;
import materia.bim.IfcWallPart.IfcWallPartKind;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.AnchorGeometry;
import materia.framing.geometry.CassetteGeometry;
import materia.framing.geometry.HorizontalPlacement;
import materia.framing.geometry.SolidInterference;

/** Framed floors with their foundations, bearings and suspended ceilings. */
internal class BuildingIfcFloors {
  public static function encodeFloor(ctx:BuildingIfcContext, framing:ResolvedFraming,
      floor:materia.framing.ResolvedFraming.ResolvedFloorFraming,
      bases:SolidInterference):Void {
    final panel = floor.panel;
    final host = panel.id;
    final base = Vector(panel.part.x, panel.part.y, panel.base(floor.storey.elevation));
    function guid(id:String):String return ctx.guid('floor-part:$host:$id');
    final anchored = floor.foundations.length > 0 || floor.rivets.length > 0
      || framing.anchors.exists(a -> a.supportId == host);
    final children = BuildingIfcSteel.steelParts(ctx, host, 0, floor.schedule, true, guid, anchored);
    if (panel.turned) {
      for (i in 0...children.length) {
        final child = children[i];
        children[i] = child.with(placement: BuildingIfcGeometry.toIfcPlane(HorizontalPlacement.place(panel,
          BuildingIfcGeometry.toCadPlane(child.placement))));
      }
    }
    if (anchored) {
      for (child in children) {
        final solid = ctx.stockByKey.get(child.geometryKey) ?? throw Exception("Missing floor stock");
        final p = BuildingIfcGeometry.toCadPlane(child.placement);
        bases.add(child.source, "support", solid, Plane(base.add(p.origin), p.xDirection, p.normal));
      }
    }
    for (pin in floor.rivets) {
      final axes = CassetteGeometry.rivetAxes(pin);
      final placement = HorizontalPlacement.place(panel,
        Plane(Vector(pin.x, pin.y, pin.z), axes.xDirection, axes.normal));
      BuildingIfcSteel.addRivet(ctx, pin, {placement: placement, offset: base}, bases, children, guid);
    }
    if (floor.foundations.length > 0) encodeFloorFoundation(ctx, floor, host, bases, children);
    encodeFloorBearings(ctx, framing, host, base, bases, children);
    final spec = panel.ceiling;
    if (spec == null) ctx.parts.set(host, children);
    else encodeFloorCeiling(ctx, floor, host, spec, children);
  }

  static function encodeFloorFoundation(ctx:BuildingIfcContext,
      floor:materia.framing.ResolvedFraming.ResolvedFloorFraming,
      host:String, bases:SolidInterference, children:Array<IfcWallPart>):Void {
    final p = floor.panel;
    final base = Vector(p.part.x, p.part.y, floor.storey.elevation - p.thickness);
    final concrete = AnchorGeometry.floorBase(floor);
    defer concrete.close();
    final tag = host + "/concrete";
    final corner = Vector(0, 0, -p.floorFoundation - floor.foundations[0].gap);
    bases.add(tag, tag, concrete, BuildingIfcGeometry.upright(base.add(corner)));
    children.push(BuildingIfcGeometry.concretePart(ctx.guid('foundation:$tag'), tag, "Drilled floor foundation",
      "foundation", corner, concrete));
    for (a in floor.foundations) encodeFloorAnchor(ctx, a, base, bases, children);
  }

  /** Keep this out of `encodeFloorFoundation`. Together they hold so many values that the x86-64 JIT spills both the
      base and the offset of the array stores in `push`, then loads both into one register and writes to a wild address. */
  static function encodeFloorAnchor(ctx:BuildingIfcContext, a:materia.framing.FloorAnchor, base:Vector,
      bases:SolidInterference, children:Array<IfcWallPart>):Void {
    final bolt = AnchorGeometry.floorBolt(a);
    defer bolt.close();
    final pos = Vector(a.x, a.y, 0);
    bases.add(a.id, a.id, bolt, BuildingIfcGeometry.upright(base.add(pos)));
    children.push(BuildingIfcGeometry.hardwarePart(ctx.guid('anchor:${a.id}'), a.id, a.description(), "base-anchor",
      AnchorBolt(materia.framing.BaseAnchor.shaft, a.grip()), pos, bolt).with(geometryKey: a.key()));
  }

  static function encodeFloorBearings(ctx:BuildingIfcContext, framing:ResolvedFraming, host:String, base:Vector,
      bases:SolidInterference, children:Array<IfcWallPart>):Void {
    for (a in framing.bearings) {
      if (a.spec.frame != host) continue;
      final stock = AnchorGeometry.bearing(a);
      defer stock.close();
      final pos = Vector(a.x, a.y, a.z);
      bases.add(a.id, a.id, stock, BuildingIfcGeometry.upright(pos));
      final kind:IfcWallPartKind = if (a.hanger()) SuspensionRod(a.diameter(), a.grip())
        else if (a.beam()) AnchorBolt(a.diameter(), a.grip())
        else Rivet(a.diameter(), a.grip());
      children.push(BuildingIfcGeometry.hardwarePart(ctx.guid('bearing:${a.id}'), a.id, a.description(), a.spec.mode,
        kind, pos.subtract(base), stock).with(geometryKey: a.key()));
    }
  }

  static function encodeFloorCeiling(ctx:BuildingIfcContext, floor:materia.framing.ResolvedFraming.ResolvedFloorFraming,
      host:String, spec:materia.bim.core.Ceiling, children:Array<IfcWallPart>):Void {
    final panel = floor.panel;
    final key = "ceiling:" + host;
    final origin = IfcPoint3(panel.part.x, panel.part.y, spec.elevation);
    ctx.ceilings.set(key, IfcCeiling(floor.storey.id,
      ctx.guid(key), host, panel.space.label,
      IfcPlane(origin, IfcPoint3.unitX(), IfcPoint3.unitZ())));
    for (piece in floor.finishes) {
      final c = piece.component;
      final pos = Vector(c.along + c.width / 2, c.base + c.height / 2, c.offset - c.depth / 2);
      children.push(IfcWallPart(ctx.guid('$key/${c.id}'), host + "/" + c.id,
        c.label, piece.face, piece.face == "insulation" ? Insulation : Panel, piece.material,
        BuildingIfcGeometry.toIfcPlane(HorizontalPlacement.place(panel, BuildingIfcGeometry.upright(pos))),
        Box(c.width, c.height, c.depth),
        thickness: c.depth, area: piece.area(), volume: piece.area() * c.depth));
    }
    ctx.parts.set(key, children);
  }
}
