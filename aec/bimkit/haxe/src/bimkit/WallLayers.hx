package bimkit;

import cadkit.parametric.Element;
import cadkit.parametric.Feature;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.ToolCollectionFeature;

/** Partition the finished host after extensions and opening cuts. Only the
    masks and intersections belong to this projection. The host is shared. */
class WallLayers {
  static function track(model:BimDocument, feature:Feature):Feature {
    model.cad.add(feature);
    model.cad.trackFeatureCreation(feature);
    return feature;
  }

  static function attach(model:BimDocument, wall:Element, masks:Array<Feature>, labels:Array<String>):Void {
    final host = wall.output;
    if (host == null) throw new BimError("Missing wall body");
    final parts = [for (mask in masks) track(model, new BooleanFeature(host, mask, Common))];
    wall.setOutput(track(model, new ToolCollectionFeature(parts, labels)));
  }

  /** Temporarily expose the cut host when BIM replaces its opening graph. */
  @:borrowed internal static function detach(model:BimDocument, wall:Element):Null<ToolCollectionFeature> {
    final stack = wall.output as? ToolCollectionFeature;
    if (stack == null) return null;
    final first = stack.tools[0] as? BooleanFeature ?? throw new BimError("Expected boolean wall layer");
    wall.setOutput(first.first);
    model.cad.setFeatureActive(stack, false);
    for (part in stack.tools) model.cad.setFeatureActive(part, false);
    return stack;
  }

  internal static function restore(model:BimDocument, wall:Element, stack:Null<ToolCollectionFeature>):Void {
    if (stack == null) return;
    final masks:Array<Feature> = [];
    for (part in stack.tools) {
      final cut = part as? BooleanFeature ?? throw new BimError("Expected boolean wall layer");
      masks.push(cut.second);
    }
    attach(model, wall, masks, stack.labels);
  }

  public static function clear(model:BimDocument, wall:Element):Void {
    final stack = detach(model, wall);
    if (stack == null) return;
    for (part in stack.tools) {
      final cut = part as? BooleanFeature ?? throw new BimError("Expected boolean wall layer");
      final mask = cut.second as? PlaceFeature ?? throw new BimError("Expected placed wall layer mask");
      model.cad.setFeatureActive(mask, false);
      model.cad.setFeatureActive(mask.source, false);
    }
  }

  public static function stage(model:BimDocument, wall:Element, span:Float, height:Float,
      labels:Array<String>, depths:Array<Float>):Void {
    if (labels.length != depths.length) throw new BimError("Wall layer labels and depths must match");
    var stack = wall.output as? ToolCollectionFeature;
    if (stack != null && stack.labels.join("|") != labels.join("|")) {
      clear(model, wall);
      stack = null;
    }
    if (labels.length < 2) return;
    final masks:Array<Feature> = [];
    var offset = 0.0;
    // Extend beyond both ends and the peak. Only the depth planes split the host.
    for (i in 0...labels.length) {
      if (stack == null) {
        final block = track(model, BlockFeature.corner(span + 2, depths[i], height + 2));
        masks.push(track(model, PlaceFeature.offset(block, -1, offset, -1)));
      } else {
        final cut = stack.tools[i] as? BooleanFeature ?? throw new BimError("Expected boolean wall layer");
        final mask = cut.second as? PlaceFeature ?? throw new BimError("Expected placed wall layer mask");
        final block = mask.source as? BlockFeature ?? throw new BimError("Expected block wall layer mask");
        block.x.set(span + 2);
        block.y.set(depths[i]);
        block.z.set(height + 2);
        mask.y.set(offset);
      }
      offset += depths[i];
    }
    if (stack == null) attach(model, wall, masks, labels);
  }
}
