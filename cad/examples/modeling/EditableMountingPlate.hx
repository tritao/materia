import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.GridFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Reusable document example: dimensions, hole spacing, thickness and fillets are parameters. */
class EditableMountingPlate {
  public final document:Document;
  public private(set) var outline:SketchFeature;
  public private(set) var hole:SketchFeature;
  public private(set) var holes:GridFeature;
  public private(set) var extrusion:ExtrudeFeature;
  public private(set) var finish:FilletFeature;

  public function new() {
    final built = build();
    document = built.document;
    outline = built.outline;
    hole = built.hole;
    holes = built.holes;
    extrusion = built.extrusion;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    outline:SketchFeature,
    hole:SketchFeature,
    holes:GridFeature,
    extrusion:ExtrudeFeature,
    finish:FilletFeature
  } {
    final builder = DocumentBuilder();
    try {
      final width = builder.dimension("plate.width", 80);
      final depth = builder.dimension("plate.depth", 50);
      final holeRadius = builder.dimension("holes.radius", 3);
      final spacingX = builder.dimension("holes.spacingX", 60);
      final spacingY = builder.dimension("holes.spacingY", 30);
      final thickness = builder.dimension("plate.thickness", 6);
      final filletRadius = builder.dimension("fillet.radius", 2);

      final outline = builder.rectangle(width, depth);
      final hole = builder.circle(holeRadius);
      final holes = builder.grid(hole, 2, 2, spacingX, spacingY);
      final profile = builder.subtract(outline, holes);
      final extrusion = builder.extrude(profile, thickness);
      final finish = builder.fillet(extrusion,
        filletRadius,
        SelectionRecipe("edge", "line", Vector.Z(), "ends", Vector.X(), 4));
      builder.output(finish);
      return {
        document: builder.finish(),
        outline: outline,
        hole: hole,
        holes: holes,
        extrusion: extrusion,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  /** Validate a grouped edit through staged recompute before committing undo history. */
  public function resize(width:Float, depth:Float, spacingX:Float, spacingY:Float):Void {
    if (!Math.isFinite(width) || !Math.isFinite(depth) || !Math.isFinite(spacingX)
      || !Math.isFinite(spacingY) || spacingX <= 2 * hole.width.value || spacingY <= 2 * hole.width.value || width
      <= spacingX + 2 * (hole.width.value + finish.radius.value)
      || depth <= spacingY + 2 * (hole.width.value + finish.radius.value)) {
      throw ParametricError("holes must be separated and clear of the rounded plate boundary");
    }
    final transaction = document.beginTransaction();
    try {
      document.parameter("plate.width").set(width);
      document.parameter("plate.depth").set(depth);
      document.parameter("holes.spacingX").set(spacingX);
      document.parameter("holes.spacingY").set(spacingY);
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

  static function main():Int {
    final model = EditableMountingPlate();
    defer model.close();
    model.resize(100, 60, 70, 40);
    std.fs.Files.writeText("editable-mounting-plate.json", DocumentCodec.encode(model.document)).unwrap();
    final finishShape = model.finish.currentShape();
    if (finishShape == null) throw ParametricError("mounting plate finish feature did not produce a shape");
    finishShape.exportStep("editable-mounting-plate.step");
    model.document.undo();
    model.document.recompute();
    model.document.redo();
    model.document.recompute();
    final loaded = DocumentCodec.decode(std.fs.Files.readText("editable-mounting-plate.json").unwrap());
    {
      defer loaded.close();
      final loadedShape = loaded.featureAt(loaded.featureCount() - 1).currentShape();
      if (loadedShape == null) throw ParametricError("reloaded mounting plate did not produce a shape");
      loadedShape.exportStep("editable-mounting-plate-reloaded.step");
    }
    return 0;
  }
}
