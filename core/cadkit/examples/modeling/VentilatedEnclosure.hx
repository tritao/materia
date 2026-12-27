import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.NamedParameter;
import cadkit.parametric.ParametricError;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

/** Resizable enclosure with a workplane-aware row of through ventilation slots. */
class VentilatedEnclosure {
  public final document:Document;
  public private(set) var enclosure:BlockFeature;
  public private(set) var slot:ConstrainedSketchFeature;
  public private(set) var slots:LinearPatternFeature;
  public private(set) var finish:PocketFeature;

  public function new() {
    var built = build();
    document = built.document;
    enclosure = built.enclosure;
    slot = built.slot;
    slots = built.slots;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    enclosure:BlockFeature,
    slot:ConstrainedSketchFeature,
    slots:LinearPatternFeature,
    finish:PocketFeature
  } {
    var builder = new DocumentBuilder();
    try {
      var width = builder.dimension("enclosure.width", 60);
      var depth = builder.dimension("enclosure.depth", 40);
      var height = builder.dimension("enclosure.height", 5);
      var count = builder.dimension("vents.count", 5);
      var spacing = builder.dimension("vents.spacing", 8);
      var enclosure = builder.box(width, depth, height);
      var slot = builder.attachedConstrainedSketch(slotSketch(),
        enclosure,
        new SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1),
        Vector.X(),
        new Map<String, NamedParameter>());
      var slots = builder.linearPattern(slot, count, spacing, Vector.X());
      var finish = builder.pocketThroughAll(enclosure, slots);
      builder.output(finish);
      return {
        document: builder.finish(),
        enclosure: enclosure,
        slot: slot,
        slots: slots,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  private static function slotSketch():ConstrainedSketch {
    var sketch = new ConstrainedSketch();
    for (point in [
      new SketchPoint("vent.bl", -2, -10),
      new SketchPoint("vent.br", 2, -10),
      new SketchPoint("vent.tr", 2, 10),
      new SketchPoint("vent.tl", -2, 10)
    ]) {
      sketch.addPoint(point);
    }
    sketch.addEntity(SketchEntity.line("vent.bottom", "vent.bl", "vent.br")).addEntity(SketchEntity.line("vent.right",
      "vent.br",
      "vent.tr")).addEntity(SketchEntity.line("vent.top",
      "vent.tr",
      "vent.tl")).addEntity(SketchEntity.line("vent.left",
      "vent.tl",
      "vent.bl"));
    for (index in 0...4) {
      sketch.addConstraint(SketchConstraint.fixed("vent.fixed" + index,
        ["vent.bl", "vent.br", "vent.tr", "vent.tl"][index]));
    }
    return sketch;
  }

  public function resize(width:Float, count:Int, spacing:Float):Void {
    if (width <= 0 || count < 1 || spacing <= 4 || (count - 1) * spacing + 4
      >= width) {
      throw new ParametricError("vent slots must be separated and remain inside the enclosure");
    }
    var transaction = document.beginTransaction();
    try {
      document.parameter("enclosure.width").set(width);
      document.parameter("vents.count").set(count);
      document.parameter("vents.spacing").set(spacing);
      document.recompute();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
    transaction.commit();
  }

  public function close():Void {
    document.close();
  }
}
