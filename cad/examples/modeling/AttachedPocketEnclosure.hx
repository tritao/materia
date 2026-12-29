import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.NamedParameter;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/** Resizable enclosure with a blind top recess and two through-holes on one side. */
class AttachedPocketEnclosure {
  public final document:Document;
  public private(set) var enclosure:BlockFeature;
  public private(set) var topProfile:ConstrainedSketchFeature;
  public private(set) var topPocket:PocketFeature;
  public private(set) var sideProfile:ConstrainedSketchFeature;
  public private(set) var finish:PocketFeature;

  public function new() {
    final built = build();
    document = built.document;
    enclosure = built.enclosure;
    topProfile = built.topProfile;
    topPocket = built.topPocket;
    sideProfile = built.sideProfile;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    enclosure:BlockFeature,
    topProfile:ConstrainedSketchFeature,
    topPocket:PocketFeature,
    sideProfile:ConstrainedSketchFeature,
    finish:PocketFeature
  } {
    final builder = DocumentBuilder();
    try {
      final width = builder.dimension("enclosure.width", 60);
      final depth = builder.dimension("enclosure.depth", 40);
      final height = builder.dimension("enclosure.height", 30);
      final recessWidth = builder.dimension("recess.width", 30);
      final recessDepth = builder.dimension("recess.depth", 20);
      final recessHeight = builder.dimension("recess.height", 5);
      final holeRadius = builder.dimension("side-holes.radius", 3);

      final enclosure = builder.box(width, depth, height);
      final topDimensions:Map<String, NamedParameter> = Map();
      topDimensions.set("recess.width", recessWidth);
      topDimensions.set("recess.depth", recessDepth);
      final topProfile = builder.attachedConstrainedSketch(topSketch(),
        enclosure,
        SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1),
        Vector.X(),
        topDimensions);
      final topPocket = builder.pocket(enclosure, topProfile, recessHeight);

      final sideDimensions:Map<String, NamedParameter> = Map();
      sideDimensions.set("side-holes.radius", holeRadius);
      final sideProfile = builder.attachedConstrainedSketch(sideSketch(),
        topPocket,
        SelectionRecipe("face", "plane", Vector.X(), "max", Vector.X(), 1),
        Vector.Y(),
        sideDimensions);
      final finish = builder.pocketThroughAll(topPocket, sideProfile);
      builder.output(finish);
      return {
        document: builder.finish(),
        enclosure: enclosure,
        topProfile: topProfile,
        topPocket: topPocket,
        sideProfile: sideProfile,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  private static function topSketch():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    for (point in [
      SketchPoint("recess.bl", -15, -10),
      SketchPoint("recess.br", 15, -10),
      SketchPoint("recess.tr", 15, 10),
      SketchPoint("recess.tl", -15, 10)
    ]) {
      sketch.addPoint(point);
    }
    sketch.addEntity(SketchEntity.line("recess.bottom", "recess.bl",
      "recess.br")).addEntity(SketchEntity.line("recess.right",
      "recess.br",
      "recess.tr")).addEntity(SketchEntity.line("recess.top",
      "recess.tr",
      "recess.tl")).addEntity(SketchEntity.line("recess.left",
      "recess.tl",
      "recess.bl"));
    sketch.addConstraint(SketchConstraint.fixed("recess.origin",
      "recess.bl")).addConstraint(SketchConstraint.horizontal("recess.bottom.horizontal",
      "recess.bottom")).addConstraint(SketchConstraint.horizontal("recess.top.horizontal",
      "recess.top")).addConstraint(SketchConstraint.vertical("recess.right.vertical",
      "recess.right")).addConstraint(SketchConstraint.vertical("recess.left.vertical",
      "recess.left")).addConstraint(SketchConstraint.distance("recess.width",
      "recess.bl",
      "recess.br",
      30)).addConstraint(SketchConstraint.distance("recess.depth",
      "recess.br",
      "recess.tr",
      20));
    return sketch;
  }

  private static function sideSketch():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("side-hole.left",
      -10, 0)).addPoint(SketchPoint("side-hole.right", 10,
      0)).addEntity(SketchEntity.circle("side-hole.left.circle",
      "side-hole.left",
      3)).addEntity(SketchEntity.circle("side-hole.right.circle",
      "side-hole.right",
      3)).addConstraint(SketchConstraint.fixed("side-hole.left.fixed",
      "side-hole.left")).addConstraint(SketchConstraint.fixed("side-hole.right.fixed",
      "side-hole.right")).addConstraint(SketchConstraint.radius("side-holes.radius",
      "side-hole.left.circle",
      3)).addConstraint(SketchConstraint.equal("side-holes.equal",
      "side-hole.left.circle",
      "side-hole.right.circle"));
    return sketch;
  }

  public function resize(width:Float, depth:Float, height:Float):Void {
    if (width <= 40 || depth <= 25
      || height <= 15) {
      throw ParametricError("enclosure dimensions must contain the recess and side holes");
    }
    final transaction = document.beginTransaction();
    try {
      document.parameter("enclosure.width").set(width);
      document.parameter("enclosure.depth").set(depth);
      document.parameter("enclosure.height").set(height);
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
