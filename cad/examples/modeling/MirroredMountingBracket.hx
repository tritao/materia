import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.MirrorFeature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Half-bracket workflow with fused body symmetry and mirrored counterbore tools. */
class MirroredMountingBracket {
  public final document:Document;
  public private(set) var half:BlockFeature;
  public private(set) var body:MirrorFeature;
  public private(set) var counterbore:HoleFeature;
  public private(set) var counterbores:MirrorFeature;
  public private(set) var finish:BooleanFeature;

  public function new() {
    final built = build();
    document = built.document;
    half = built.half;
    body = built.body;
    counterbore = built.counterbore;
    counterbores = built.counterbores;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    half:BlockFeature,
    body:MirrorFeature,
    counterbore:HoleFeature,
    counterbores:MirrorFeature,
    finish:BooleanFeature
  } {
    final builder = DocumentBuilder();
    try {
      final halfWidth = builder.dimension("bracket.half-width", 40);
      final depth = builder.dimension("bracket.depth", 30);
      final height = builder.dimension("bracket.height", 8);
      final holeLocalX = builder.dimension("holes.local-x", 14);
      final holeLocalY = builder.dimension("holes.local-y", 0);
      final boreDiameter = builder.dimension("holes.bore-diameter", 4);
      final recessDiameter = builder.dimension("holes.recess-diameter", 8);
      final recessDepth = builder.dimension("holes.recess-depth", 2);

      final half = builder.box(halfWidth, depth, height);
      final body = builder.mirror(half, Vector(), Vector.X(), "fuse");
      final counterbore = builder.throughCounterbore(half, {
        selection: SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1),
        xDirection: Vector.X(),
        x: holeLocalX,
        y: holeLocalY
      }, boreDiameter, recessDiameter, recessDepth);
      final counterbores = builder.mirror(counterbore, Vector(), Vector.X(), "both");
      final finish = builder.subtract(body, counterbores);
      builder.output(finish);
      return {
        document: builder.finish(),
        half: half,
        body: body,
        counterbore: counterbore,
        counterbores: counterbores,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  public function resize(totalWidth:Float, holeSpacing:Float):Void {
    if (totalWidth <= 20 || holeSpacing <= 8 || holeSpacing
      >= totalWidth - 8) {
      throw ParametricError("bracket width and hole spacing must preserve edge clearance");
    }
    final halfWidth = totalWidth / 2;
    final localX = holeSpacing / 2 - halfWidth / 2;
    final transaction = document.beginTransaction();
    try {
      document.parameter("bracket.half-width").set(halfWidth);
      document.parameter("holes.local-x").set(localX);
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
