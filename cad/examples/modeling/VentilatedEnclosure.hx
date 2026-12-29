import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.NamedParameter;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/** Resizable enclosure with a workplane-aware row of through ventilation slots. */
class VentilatedEnclosure {
  public final document:Document;
  public private(set) var enclosure:BlockFeature;
  public private(set) var slot:ConstrainedSketchFeature;
  public private(set) var slots:LinearPatternFeature;
  public private(set) var finish:PocketFeature;

  public function new() {
    final built = build();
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
    final builder = DocumentBuilder();
    try {
      final width = builder.dimension("enclosure.width", 60);
      final depth = builder.dimension("enclosure.depth", 40);
      final height = builder.dimension("enclosure.height", 5);
      final count = builder.dimension("vents.count", 5);
      final spacing = builder.dimension("vents.spacing", 8);
      final enclosure = builder.box(width, depth, height);
      final slot = builder.attachedConstrainedSketch(slotSketch(),
        enclosure,
        SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1),
        Vector.X(),
        Map<String, NamedParameter>());
      final slots = builder.linearPattern(slot, count, spacing, Vector.X());
      final finish = builder.pocketThroughAll(enclosure, slots);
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
    final sketch = ConstrainedSketch();
    for (point in [
      SketchPoint("vent.bl", -2, -10),
      SketchPoint("vent.br", 2, -10),
      SketchPoint("vent.tr", 2, 10),
      SketchPoint("vent.tl", -2, 10)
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
      throw ParametricError("vent slots must be separated and remain inside the enclosure");
    }
    final transaction = document.beginTransaction();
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
