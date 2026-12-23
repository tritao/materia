package bimkit;

import cadkit.parametric.ElementId;
import cadkit.parametric.Feature;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.LevelBoxFeature;

/** BIM metadata for a straight vertical wall; geometry stays in CadKit. */
class WallRole {
  public final elementId:ElementId;
  public final uncutOutput:Feature;
  public final body:Null<BlockFeature>;
  public final extension:Null<Feature>;
  public final levelBody:Null<LevelBoxFeature>;

  final profile:Null<{length:Float, thickness:Float, height:Float}>;

  public function new(elementId:ElementId, uncutOutput:Feature,
      ?profile:{length:Float, thickness:Float, height:Float}) {
    this.profile = profile;
    this.elementId = elementId;
    this.uncutOutput = uncutOutput;
    // A straight wall's body is a block from its own origin (length, thickness, height).
    var block = (cast BlockFeature:Class<BlockFeature>).downcast(uncutOutput);
    this.body = block != null
      && block.align.join(",") == [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN].join(",") ? block : null;
    final joined = (cast BooleanFeature:Class<BooleanFeature>).downcast(uncutOutput);
    if (joined != null && joined.operation == Fuse) {
      this.levelBody = (cast LevelBoxFeature:Class<LevelBoxFeature>).downcast(joined.first);
      this.extension = joined.second;
    } else {
      this.levelBody = (cast LevelBoxFeature:Class<LevelBoxFeature>).downcast(uncutOutput);
      this.extension = null;
    }
    if (profile == null && body == null
      && levelBody == null) throw new BimError("straight wall requires a corner block or level-box feature");
  }

  public var length(get, never):Float;

  private function get_length():Float {
    if (profile != null) return profile.length;
    if (body != null) {
      var box:BlockFeature = cast body;
      return box.x.value;
    }
    var level:LevelBoxFeature = cast levelBody;
    return level.width.value;
  }

  public var thickness(get, never):Float;

  private function get_thickness():Float {
    if (profile != null) return profile.thickness;
    if (body != null) {
      var box:BlockFeature = cast body;
      return box.y.value;
    }
    var level:LevelBoxFeature = cast levelBody;
    return level.depth.value;
  }

  public var height(get, never):Float;

  private function get_height():Float {
    if (profile != null) return profile.height;
    if (body != null) {
      var box:BlockFeature = cast body;
      return box.z.value;
    }
    var level:LevelBoxFeature = cast levelBody;
    var doc = uncutOutput.document;
    if (doc == null) throw new BimError("Wall feature has no owning document");
    return level.height(doc);
  }

  public function baseElevation():Float {
    if (levelBody == null) return 0;
    var level:LevelBoxFeature = cast levelBody;
    var doc = uncutOutput.document;
    if (doc == null) throw new BimError("Wall feature has no owning document");
    return level.baseElevation(doc);
  }
}
