import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Resizable flange with a face-attached polar pattern of through countersunk holes. */
class CountersunkFlange {
  public final document:Document;
  public private(set) var flange:CylinderAlongFeature;
  public private(set) var hole:HoleFeature;
  public private(set) var holes:PolarPatternFeature;
  public private(set) var finish:BooleanFeature;

  public function new() {
    final built = build();
    document = built.document;
    flange = built.flange;
    hole = built.hole;
    holes = built.holes;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    flange:CylinderAlongFeature,
    hole:HoleFeature,
    holes:PolarPatternFeature,
    finish:BooleanFeature
  } {
    final builder = DocumentBuilder();
    try {
      final radius = builder.dimension("flange.radius", 30);
      final thickness = builder.dimension("flange.thickness", 8);
      final localX = builder.dimension("holes.local-x", 0);
      final localY = builder.dimension("holes.local-y", 0);
      final boreDiameter = builder.dimension("holes.bore-diameter", 4);
      final mouthDiameter = builder.dimension("holes.mouth-diameter", 10);
      final includedAngle = builder.dimension("holes.included-angle", Math.PI / 2);
      final count = builder.dimension("holes.count", 6);
      final circleRadius = builder.dimension("holes.circle-radius", 20);
      final span = builder.dimension("holes.angular-span", 2 * Math.PI);

      final flange = builder.cylinder(radius, thickness);
      final hole = builder.throughCountersink(flange, {
        selection: SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1),
        xDirection: Vector.X(),
        x: localX,
        y: localY
      }, boreDiameter, mouthDiameter, includedAngle);
      final holes = builder.polarPattern(hole, count, circleRadius, span, {
        origin: Vector(),
        direction: Vector.Z(),
        radialDirection: Vector.X(),
        orientInstances: false
      });
      final finish = builder.subtract(flange, holes);
      builder.output(finish);
      return {
        document: builder.finish(),
        flange: flange,
        hole: hole,
        holes: holes,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  public function resize(flangeRadius:Float, thickness:Float, holeCount:Int, circleRadius:Float):Void {
    if (flangeRadius <= 0 || thickness <= 3 || holeCount < 1 || circleRadius <= 0 || circleRadius + 5
      >= flangeRadius) {
      throw ParametricError("countersunk holes must remain inside a sufficiently thick flange");
    }
    final transaction = document.beginTransaction();
    try {
      document.parameter("flange.radius").set(flangeRadius);
      document.parameter("flange.thickness").set(thickness);
      document.parameter("holes.count").set(holeCount);
      document.parameter("holes.circle-radius").set(circleRadius);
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
