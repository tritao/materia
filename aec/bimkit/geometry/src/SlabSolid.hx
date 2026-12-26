package bimkit.geometry;

import bimkit.BimDocument;
import bimkit.BimSchema;
import bimkit.core.Slab;
import cadkit.modeling.Vector;
import cadkit.parametric.Element;
import cadkit.parametric.Feature;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.ToolCollectionFeature;

/** One selectable slab. Each layer owns its block and placement, so dimensions
    and offsets can change in place while the ordered layer IDs are stable. */
internal class SlabSolid {
  public static function foundation(model:BimDocument, storey:Element, strip:bimkit.core.StripFoundation):Element {
    return concrete(model, storey, "Strip foundation", strip.bottom, strip.boxes, strip);
  }

  public static function concrete(model:BimDocument, storey:Element, label:String, bottom:Float,
      parts:Array<bimkit.core.PadFooting.ConcreteBox>, ?strip:bimkit.core.StripFoundation):Element {
    final tools:Array<Feature> = [];
    final labels:Array<String> = [];
    if (strip != null) for (pour in strip.pours) {
      final path = pour.path;
      final points = [for (p in path) new Vector(p.x, p.y, pour.base - bottom)];
      if (bimkit.core.PolygonRoom.area(path) < 0) points.reverse();
      labels.push("concrete-" + tools.length);
      tools.push(Materialize.verticalPanel(model, points, strip.top - pour.base));
    }
    for (p in parts) {
      if (p.path != null) {
        labels.push("concrete-" + tools.length);
        tools.push(Materialize.verticalPanel(model, [for (v in p.path) new Vector(v.x, v.y, p.bottom - bottom)],
          p.top - p.bottom));
        continue;
      }
      final block = model.cad.add(BlockFeature.corner(p.east - p.west, p.north - p.south, p.top - p.bottom));
      model.cad.trackFeatureCreation(block);
      final solid = model.cad.add(PlaceFeature.offset(block, p.west, p.south, p.bottom - bottom));
      model.cad.trackFeatureCreation(solid);
      labels.push("concrete-" + tools.length);
      tools.push(solid);
    }
    final stack = model.cad.add(new ToolCollectionFeature(tools, labels));
    model.cad.trackFeatureCreation(stack);
    final member = model.cad.createElement(label, stack);
    member.setProperty(TypedProperty.token("bim.class", BimSchema.Slab, BimSchema.ElementClass));
    Materialize.place(member, 0, 0, bottom, false);
    _ = model.stageAddToStorey(storey.id, member.id);
    return member;
  }

  public static function create(model:BimDocument, storey:Element, panel:Slab, elevation:Int):Element {
    final s = panel.part;
    final label = panel.space.label + " slab";
    final member = if (panel.layers.length == 0 && panel.pockets.length == 0) model.createSlab(label, s.width, s.depth,
      panel.thickness) else {
        final tools:Array<Feature> = [];
        final labels:Array<String> = [];
        function course(id:String, offset:Float, height:Float):Void {
          final block = model.cad.add(BlockFeature.corner(s.width, s.depth, height));
          model.cad.trackFeatureCreation(block);
          var solid:Feature = model.cad.add(PlaceFeature.offset(block, 0, 0, offset));
          model.cad.trackFeatureCreation(solid);
          for (p in panel.pockets) {
            if (offset + height <= panel.thickness - p.drop) continue;
            final tool = model.cad.add(BlockFeature.corner(p.width, p.depth, p.drop + 1));
            model.cad.trackFeatureCreation(tool);
            final placed = model.cad.add(PlaceFeature.offset(tool, p.x, p.y, panel.thickness - p.drop));
            model.cad.trackFeatureCreation(placed);
            solid = model.cad.add(new BooleanFeature(solid, placed, Cut));
            model.cad.trackFeatureCreation(solid);
          }
          tools.push(solid);
          labels.push(id);
        }
        if (panel.layers.length == 0) course(panel.id, 0, panel.thickness);
        else for (part in panel.layers) if (part.volume > 0) course(part.layer.id, part.offset, part.layer.thickness);
        final stack = model.cad.add(new ToolCollectionFeature(tools, labels));
        model.cad.trackFeatureCreation(stack);
        final slab = model.cad.createElement(label, stack);
        slab.setProperty(TypedProperty.token("bim.class", BimSchema.Slab, BimSchema.ElementClass));
        slab;
      };
    Materialize.place(member, s.x, s.y, elevation - panel.thickness, false);
    _ = model.stageAddToStorey(storey.id, member.id);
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
    if (output == null) throw new Exception("Missing slab output for " + panel.id);
    if (panel.layers.length == 0) {
      final block = output as? BlockFeature ?? throw new Exception("Expected block slab output for " + panel.id);
      resize(block, panel.thickness);
    } else {
      final stack = output as? ToolCollectionFeature
        ?? throw new Exception("Expected layered slab output for " + panel.id);
      for (i in 0...panel.layers.length) {
        final part = panel.layers[i];
        final placed = stack.tools[i] as? PlaceFeature
          ?? throw new Exception("Expected placed slab layer for " + panel.id);
        final block = placed.source as? BlockFeature
          ?? throw new Exception("Expected block slab layer for " + panel.id);
        resize(block, part.layer.thickness);
        placed.z.set(part.offset);
      }
    }
    Materialize.place(member, s.x, s.y, elevation - panel.thickness, false);
  }
}
