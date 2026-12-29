import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Resizable lid with four face-attached, through counterbored mounting holes. */
class CounterboredEnclosureLid {
  public final document:Document;
  public private(set) var lid:BlockFeature;
  public private(set) var hole:HoleFeature;
  public private(set) var holes:LinearPatternFeature;
  public private(set) var finish:BooleanFeature;

  private static inline final EDGE_CLEARANCE:Float = 6;

  public function new() {
    final built = build();
    document = built.document;
    lid = built.lid;
    hole = built.hole;
    holes = built.holes;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    lid:BlockFeature,
    hole:HoleFeature,
    holes:LinearPatternFeature,
    finish:BooleanFeature
  } {
    final builder = DocumentBuilder();
    try {
      final width = builder.dimension("lid.width", 60);
      final depth = builder.dimension("lid.depth", 40);
      final thickness = builder.dimension("lid.thickness", 6);
      final localX = builder.dimension("holes.local-x", 0);
      final localY = builder.dimension("holes.local-y", 0);
      final boreDiameter = builder.dimension("holes.bore-diameter", 4);
      final recessDiameter = builder.dimension("holes.recess-diameter", 8);
      final recessDepth = builder.dimension("holes.recess-depth", 2);
      final columns = builder.dimension("holes.columns", 2);
      final rows = builder.dimension("holes.rows", 2);
      final spacingX = builder.dimension("holes.spacing-x", width.value - 2 * EDGE_CLEARANCE);
      final spacingY = builder.dimension("holes.spacing-y", depth.value - 2 * EDGE_CLEARANCE);

      final lid = builder.box(width, depth, thickness);
      final hole = builder.throughCounterbore(lid, {
        selection: SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1),
        xDirection: Vector.X(),
        x: localX,
        y: localY
      }, boreDiameter, recessDiameter, recessDepth);
      final holes = builder.linearPattern(hole, columns, spacingX, Vector.X(), rows, spacingY, Vector.Y());
      final finish = builder.subtract(lid, holes);
      builder.output(finish);
      return {
        document: builder.finish(),
        lid: lid,
        hole: hole,
        holes: holes,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  public function resize(width:Float, depth:Float, thickness:Float):Void {
    if (width <= 2 * EDGE_CLEARANCE + 8 || depth <= 2 * EDGE_CLEARANCE + 8
      || thickness <= 2) {
      throw ParametricError("lid dimensions must contain the counterbored holes");
    }
    final transaction = document.beginTransaction();
    try {
      document.parameter("lid.width").set(width);
      document.parameter("lid.depth").set(depth);
      document.parameter("lid.thickness").set(thickness);
      document.parameter("holes.spacing-x").set(width - 2 * EDGE_CLEARANCE);
      document.parameter("holes.spacing-y").set(depth - 2 * EDGE_CLEARANCE);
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
