package materia.bim.geometry;

import materia.bim.BimSchema;
import materia.bim.core.Slab;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.Element;
import materia.cad.parametric.Feature;
import materia.cad.parametric.TypedProperty;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.ToolCollectionFeature;

/** One selectable slab. Each layer owns its block and placement, so dimensions
    and offsets can change in place while the ordered layer IDs are stable. */
internal class SlabSolid {
  public static function foundation(cad:Document, storey:Element, strip:materia.bim.core.StripFoundation):Element {
    return concrete(cad, storey, "Strip foundation", strip.bottom, strip.boxes, strip);
  }

  public static function concrete(cad:Document, storey:Element, label:String, bottom:Float,
      parts:Array<materia.bim.core.PadFooting.ConcreteBox>, ?strip:materia.bim.core.StripFoundation):Element {
    final tools:Array<Feature> = [];
    final labels:Array<String> = [];
    if (strip != null) {
      for (pour in strip.pours) {
        final path = pour.path;
        final points = [for (p in path) Vector(p.x, p.y, pour.base - bottom)];
        if (materia.bim.core.PolygonRoom.area(path) < 0) points.reverse();
        labels.push("concrete-" + tools.length);
        tools.push(Materialize.verticalPanel(cad, points, strip.top - pour.base));
      }
    }
    for (p in parts) {
      if (p.path != null) {
        labels.push("concrete-" + tools.length);
        tools.push(Materialize.verticalPanel(cad, [for (v in p.path) Vector(v.x, v.y, p.bottom - bottom)],
          p.top - p.bottom));
        continue;
      }
      final block = cad.add(BlockFeature.corner(p.east - p.west, p.north - p.south, p.top - p.bottom));
      cad.trackFeatureCreation(block);
      final solid = cad.add(PlaceFeature.offset(block, p.west, p.south, p.bottom - bottom));
      cad.trackFeatureCreation(solid);
      labels.push("concrete-" + tools.length);
      tools.push(solid);
    }
    final stack = cad.add(ToolCollectionFeature(tools, labels));
    cad.trackFeatureCreation(stack);
    final member = cad.createElement(label, stack);
    member.setProperty(TypedProperty.token("bim.class", BimSchema.Slab, BimSchema.ElementClass));
    Materialize.place(member, 0, 0, bottom, false);
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    return member;
  }

  public static function create(cad:Document, storey:Element, panel:Slab, elevation:Int):Element {
    final s = panel.part;
    final label = panel.space.label + " slab";
    final member = if (panel.layers.length == 0 && panel.pockets.length == 0) CadProjection.createSlab(cad, label,
      s.width, s.depth, panel.thickness) else {
        final tools:Array<Feature> = [];
        final labels:Array<String> = [];
        function course(id:String, offset:Float, height:Float):Void {
          final block = cad.add(BlockFeature.corner(s.width, s.depth, height));
          cad.trackFeatureCreation(block);
          var solid:Feature = cad.add(PlaceFeature.offset(block, 0, 0, offset));
          cad.trackFeatureCreation(solid);
          for (p in panel.pockets) {
            if (offset + height <= panel.thickness - p.drop) continue;
            final tool = cad.add(BlockFeature.corner(p.width, p.depth, p.drop + 1));
            cad.trackFeatureCreation(tool);
            final placed = cad.add(PlaceFeature.offset(tool, p.x, p.y, panel.thickness - p.drop));
            cad.trackFeatureCreation(placed);
            solid = cad.add(BooleanFeature(solid, placed, Cut));
            cad.trackFeatureCreation(solid);
          }
          tools.push(solid);
          labels.push(id);
        }
        if (panel.layers.length == 0) course(panel.id, 0, panel.thickness);
        else for (part in panel.layers) {
          if (part.volume > 0) course(part.layer.id, part.offset, part.layer.thickness);
        }
        final stack = cad.add(ToolCollectionFeature(tools, labels));
        cad.trackFeatureCreation(stack);
        final slab = cad.createElement(label, stack);
        slab.setProperty(TypedProperty.token("bim.class", BimSchema.Slab, BimSchema.ElementClass));
        slab;
      };
    Materialize.place(member, s.x, s.y, elevation - panel.thickness, false);
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    return member;
  }

  public static function update(member:Element, panel:Slab, elevation:Int):Void {
    final s = panel.part;
    member.rename(panel.space.label + " slab");
    if (panel.pockets.length > 0) {
      Materialize.place(member, s.x, s.y, elevation - panel.thickness, false);
      return;
    }
    function resize(block:BlockFeature, thickness:Float):Void {
      block.x.set(s.width);
      block.y.set(s.depth);
      block.z.set(thickness);
    }
    final output = member.output;
    if (output == null) throw Exception("Missing slab output for " + panel.id);
    if (panel.layers.length == 0) {
      final block = output as? BlockFeature ?? throw Exception("Expected block slab output for " + panel.id);
      resize(block, panel.thickness);
    } else {
      final stack = output as? ToolCollectionFeature
        ?? throw Exception("Expected layered slab output for " + panel.id);
      for (i in 0...panel.layers.length) {
        final part = panel.layers[i];
        final placed = stack.tools[i] as? PlaceFeature
          ?? throw Exception("Expected placed slab layer for " + panel.id);
        final block = placed.source as? BlockFeature
          ?? throw Exception("Expected block slab layer for " + panel.id);
        resize(block, part.layer.thickness);
        placed.z.set(part.offset);
      }
    }
    Materialize.place(member, s.x, s.y, elevation - panel.thickness, false);
  }
}
