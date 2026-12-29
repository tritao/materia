import materia.cad.parametric.Document;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Wall height derived from upper and base level elevations in explicit units. */
class ExpressionDrivenWall {
  public final document:Document;
  public private(set) var wall:BlockFeature;

  public function new() {
    final built = build();
    document = built.document;
    wall = built.wall;
  }

  private static function build():{document:Document, wall:BlockFeature} {
    final builder = DocumentBuilder();
    try {
      builder.length("baseLevel.elevation", 0, "m");
      builder.length("upperLevel.elevation", 3, "m");
      final width = builder.length("wall.width", 4, "m");
      final depth = builder.length("wall.depth", 20, "cm");
      final height = builder.expression("wall.height",
        ParameterKind.Length,
        "m",
        "upperLevel.elevation - baseLevel.elevation");
      final wall = builder.box(width, depth, height);
      builder.output(wall);
      return {document: builder.finish(), wall: wall};
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  public function setLevels(baseMetres:Float, upperMetres:Float):Void {
    if (!Math.isFinite(baseMetres) || !Math.isFinite(upperMetres)
      || upperMetres <= baseMetres) {
      throw ParametricError("upper level must be above the base level");
    }
    final transaction = document.beginTransaction();
    try {
      document.parameter("baseLevel.elevation").set(baseMetres, "m");
      document.parameter("upperLevel.elevation").set(upperMetres, "m");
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
