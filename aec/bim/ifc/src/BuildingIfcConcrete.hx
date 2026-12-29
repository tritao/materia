package materia.bim.ifc;

import materia.bim.IfcWallPart;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.framing.ConcreteJoint;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.AnchorGeometry;
import materia.framing.geometry.JointGeometry;
import materia.framing.geometry.SolidInterference;

/** Drilled concrete with the anchors and dowels that enter it. */
internal class BuildingIfcConcrete {
  public static function encodeBaseAnchors(ctx:BuildingIfcContext, framing:ResolvedFraming,
      bases:SolidInterference):Void {
    for (level in ctx.building.storeys) {
      for (panel in level.slabs) {
        final anchors = framing.anchors.filter(a -> a.supportId == panel.id);
        if (anchors.length == 0) continue;
        final base = Vector(panel.part.x, panel.part.y, level.elevation - panel.thickness);
        if (anchors[0].concrete()) {
          final stock = AnchorGeometry.drilled(panel, anchors);
          defer stock.close();
          attachBase(ctx, bases, panel.id, base, anchors, stock);
        } else {
          attachBase(ctx, bases, panel.id, base, anchors);
        }
      }
    }
    final support = framing.foundationSupport;
    if (support != null) {
      final anchors = framing.anchors.filter(a -> a.supportId == support.id);
      if (anchors.length > 0) {
        final stock = AnchorGeometry.drilledSupport(support, anchors);
        defer stock.close();
        attachBase(ctx, bases, support.id, Vector(0, 0, support.bottom), anchors, stock);
      }
    }
  }

  public static function encodeConcreteJoints(ctx:BuildingIfcContext, framing:ResolvedFraming,
      bases:SolidInterference):Void {
    for (b in ctx.building.beams) {
      final anchors = framing.bearings.filter(a -> a.beam() && a.spec.target == b.spec.id);
      if (anchors.length == 0) continue;
      final pins = framing.dowels.filter(p -> p.host == b.spec.id);
      final stock = JointGeometry.drilled(JointGeometry.bounds(b), pins, b, anchors);
      defer stock.close();
      final tag = b.spec.id + "/concrete";
      bases.add(tag, tag, stock, BuildingIfcGeometry.upright(BuildingIfcGeometry.beamOrigin(b)));
      ctx.parts.set(b.spec.id,
        [BuildingIfcGeometry.concretePart(ctx.guid('beam:$tag'), tag, "Drilled concrete beam", "beam", Vector(0, 0, 0),
        stock)]);
    }
    for (c in ctx.building.columns) {
      encodeConcreteBoxes(ctx, framing, bases, c.id, "column", BuildingIfcGeometry.columnOrigin(c),
        [JointGeometry.column(c)]);
    }
    for (pad in ctx.building.pads)
      encodeConcreteBoxes(ctx, framing, bases, pad.id, "pad-footing", Vector(0, 0, pad.bottom), pad.parts);
    for (pin in framing.dowels) {
      final stock = JointGeometry.dowel(pin);
      defer stock.close();
      final pos = Vector(pin.x, pin.y, pin.z);
      bases.add(pin.id, pin.id, stock, BuildingIfcGeometry.upright(pos));
      final children = ctx.parts.get(pin.host) ?? throw Exception("Missing concrete joint host");
      final base = if (pin.axis == "z") {
        BuildingIfcGeometry.columnOrigin(ctx.building.columns.find(c -> c.id == pin.host)
          ?? throw Exception("Missing column"));
      } else {
        BuildingIfcGeometry.beamOrigin(ctx.building.beams.find(b -> b.spec.id == pin.host)
          ?? throw Exception("Missing beam"));
      };
      final length = 2 * ConcreteJoint.embed;
      children.push(BuildingIfcGeometry.hardwarePart(ctx.guid('dowel:${pin.id}'), pin.id, ConcreteJoint.label, "dowel",
        Dowel(ConcreteJoint.diameter, length), pos.subtract(base), stock).with(geometryKey: "dowel/" + pin.axis));
    }
  }

  static function attachBase(ctx:BuildingIfcContext, bases:SolidInterference, id:String,
      base:Vector, anchors:Array<materia.framing.BaseAnchor>, ?concrete:Part):Void {
    final children = ctx.children(id);
    if (concrete != null) {
      final tag = id + "/concrete";
      bases.add(tag, "support", concrete, BuildingIfcGeometry.upright(base));
      children.push(BuildingIfcGeometry.concretePart(ctx.guid('foundation:$tag'), tag, "Drilled foundation",
        "foundation", Vector(0, 0, 0), concrete));
    }
    for (a in anchors) {
      final stock = AnchorGeometry.hardware(a);
      defer stock.close();
      final origin = Vector(a.x, a.y, a.run.storey.elevation);
      bases.add(a.id, a.id, stock, BuildingIfcGeometry.upright(origin));
      children.push(BuildingIfcGeometry.hardwarePart(ctx.guid('anchor:${a.id}'), a.id, a.description(), "base-anchor",
        a.concrete() ? AnchorBolt(a.diameter(), a.grip()) : Rivet(a.diameter(), a.grip()), origin.subtract(base),
        stock).with(geometryKey: a.key()));
    }
    ctx.parts.set(id, children);
  }

  static function encodeConcreteBoxes(ctx:BuildingIfcContext, framing:ResolvedFraming,
      bases:SolidInterference, id:String, role:String, origin:Vector,
      boxes:Array<materia.bim.core.PadFooting.ConcreteBox>):Void {
    final pins = framing.dowels.filter(p -> p.touches(id));
    if (pins.length == 0) return;
    final children:Array<IfcWallPart> = [];
    for (i in 0...boxes.length) {
      final box = boxes[i];
      final tag = id + "/concrete/" + i;
      final pos = Vector(box.west, box.south, box.bottom);
      final stock = JointGeometry.drilled(box, pins);
      defer stock.close();
      bases.add(tag, tag, stock, BuildingIfcGeometry.upright(pos));
      children.push(BuildingIfcGeometry.concretePart(ctx.guid('concrete:$tag'), tag, "Concrete " + role, role,
        pos.subtract(origin), stock));
    }
    ctx.parts.set(id, children);
  }
}
