package bimkit;

import cadkit.parametric.ElementId;
import cadkit.parametric.Feature;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.LevelBoxFeature;

/** BIM metadata for a straight vertical wall; geometry stays in CadKit. */
class WallRole {
  public final elementId:ElementId;
  public final uncutOutput:Feature;
  public final body:Null<BlockFeature>;
  public final levelBody:Null<LevelBoxFeature>;

  public function new(elementId:ElementId, uncutOutput:Feature) {
    this.elementId = elementId;
    this.uncutOutput = uncutOutput;
    // A straight wall's body is a block from its own origin (length, thickness, height).
    var block = (cast BlockFeature:Class<BlockFeature>).downcast(uncutOutput);
    this.body = block != null
      && block.align.join(",") == [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN].join(",") ? block : null;
    this.levelBody = uncutOutput.serializationType() == "level-box" ? cast uncutOutput : null;
    if (body == null
      && levelBody == null) throw new BimError("straight wall requires a corner block or level-box feature");
  }

  public var length(get, never):Float;

  private function get_length():Float {
    if (body != null) {
      var box:BlockFeature = cast body;
      return box.x.value;
    }
    var level:LevelBoxFeature = cast levelBody;
    return level.width.value;
  }

  public var thickness(get, never):Float;

  private function get_thickness():Float {
    if (body != null) {
      var box:BlockFeature = cast body;
      return box.y.value;
    }
    var level:LevelBoxFeature = cast levelBody;
    return level.depth.value;
  }

  public var height(get, never):Float;

  private function get_height():Float {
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
