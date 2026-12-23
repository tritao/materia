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
    final stack = (cast ToolCollectionFeature:Class<ToolCollectionFeature>).downcast(wall.output);
    if (stack == null) return null;
    final first = cast(stack.tools[0], BooleanFeature);
    wall.setOutput(first.first);
    model.cad.setFeatureActive(stack, false);
    for (part in stack.tools) model.cad.setFeatureActive(part, false);
    return stack;
  }

  internal static function restore(model:BimDocument, wall:Element, stack:Null<ToolCollectionFeature>):Void {
    if (stack == null) return;
    final masks:Array<Feature> = [];
    for (part in stack.tools) {
      final cut = cast(part, BooleanFeature);
      masks.push(cut.second);
    }
    attach(model, wall, masks, stack.labels);
  }

  public static function clear(model:BimDocument, wall:Element):Void {
    final stack = detach(model, wall);
    if (stack == null) return;
    for (part in stack.tools) {
      final cut = cast(part, BooleanFeature);
      final mask = cast(cut.second, PlaceFeature);
      model.cad.setFeatureActive(mask, false);
      model.cad.setFeatureActive(mask.source, false);
    }
  }

  public static function stage(model:BimDocument, wall:Element, span:Float, height:Float,
      labels:Array<String>, depths:Array<Float>):Void {
    if (labels.length != depths.length) throw new BimError("Wall layer labels and depths must match");
    var stack = (cast ToolCollectionFeature:Class<ToolCollectionFeature>).downcast(wall.output);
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
        final cut = cast(stack.tools[i], BooleanFeature);
        final mask = cast(cut.second, PlaceFeature);
        final block = cast(mask.source, BlockFeature);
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
