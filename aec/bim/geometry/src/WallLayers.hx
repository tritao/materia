package materia.bim.geometry;

import materia.bim.BimError;
import materia.cad.parametric.Document;
import materia.cad.parametric.Element;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.ToolCollectionFeature;

/** Partition the finished host after extensions and opening cuts. Only the
    masks and intersections belong to this projection. The host is shared. */
class WallLayers {
  static function track(cad:Document, feature:Feature):Feature {
    cad.add(feature);
    cad.trackFeatureCreation(feature);
    return feature;
  }

  static function attach(cad:Document, wall:Element, masks:Array<Feature>, labels:Array<String>):Void {
    final host = wall.output;
    if (host == null) throw BimError("Missing wall body");
    final parts = [for (mask in masks) track(cad, BooleanFeature(host, mask, Common))];
    wall.setOutput(track(cad, ToolCollectionFeature(parts, labels)));
  }

  /** Temporarily expose the cut host when BIM replaces its opening graph. */
  @:borrowed public static function detach(cad:Document, wall:Element):Null<ToolCollectionFeature> {
    final stack = wall.output as? ToolCollectionFeature;
    if (stack == null) return null;
    final first = stack.tools[0] as? BooleanFeature ?? throw BimError("Expected boolean wall layer");
    wall.setOutput(first.first);
    cad.setFeatureActive(stack, false);
    for (part in stack.tools) cad.setFeatureActive(part, false);
    return stack;
  }

  public static function restore(cad:Document, wall:Element, stack:Null<ToolCollectionFeature>):Void {
    if (stack == null) return;
    final masks:Array<Feature> = [];
    for (part in stack.tools) {
      final cut = part as? BooleanFeature ?? throw BimError("Expected boolean wall layer");
      masks.push(cut.second);
    }
    attach(cad, wall, masks, stack.labels);
  }

  public static function clear(cad:Document, wall:Element):Void {
    final stack = detach(cad, wall);
    if (stack == null) return;
    for (part in stack.tools) {
      final cut = part as? BooleanFeature ?? throw BimError("Expected boolean wall layer");
      final mask = cut.second as? PlaceFeature ?? throw BimError("Expected placed wall layer mask");
      cad.setFeatureActive(mask, false);
      cad.setFeatureActive(mask.source, false);
    }
  }

  public static function stage(cad:Document, wall:Element, span:Float, height:Float,
      labels:Array<String>, depths:Array<Float>):Void {
    if (labels.length != depths.length) throw BimError("Wall layer labels and depths must match");
    var stack = wall.output as? ToolCollectionFeature;
    if (stack != null && stack.labels.join("|") != labels.join("|")) {
      clear(cad, wall);
      stack = null;
    }
    if (labels.length < 2) return;
    final masks:Array<Feature> = [];
    var offset = 0.0;
    // Extend beyond both ends and the peak. Only the depth planes split the host.
    for (i in 0...labels.length) {
      if (stack == null) {
        final block = track(cad, BlockFeature.corner(span + 2, depths[i], height + 2));
        masks.push(track(cad, PlaceFeature.offset(block, -1, offset, -1)));
      } else {
        final cut = stack.tools[i] as? BooleanFeature ?? throw BimError("Expected boolean wall layer");
        final mask = cut.second as? PlaceFeature ?? throw BimError("Expected placed wall layer mask");
        final block = mask.source as? BlockFeature ?? throw BimError("Expected block wall layer mask");
        block.x.set(span + 2);
        block.y.set(depths[i]);
        block.z.set(height + 2);
        mask.y.set(offset);
      }
      offset += depths[i];
    }
    if (stack == null) attach(cad, wall, masks, labels);
  }
}
