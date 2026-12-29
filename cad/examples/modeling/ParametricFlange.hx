import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Circular flange with an editable full-circle bolt-hole pattern. */
class ParametricFlange {
  public final document:Document;
  public private(set) var body:CylinderAlongFeature;
  public private(set) var holes:PolarPatternFeature;
  public private(set) var finish:BooleanFeature;

  public function new() {
    final built = build();
    document = built.document;
    body = built.body;
    holes = built.holes;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    body:CylinderAlongFeature,
    holes:PolarPatternFeature,
    finish:BooleanFeature
  } {
    final builder = DocumentBuilder();
    try {
      final radius = builder.dimension("flange.radius", 30);
      final thickness = builder.dimension("flange.thickness", 6);
      final holeRadius = builder.dimension("bolts.hole-radius", 2);
      final count = builder.dimension("bolts.count", 6);
      final circleRadius = builder.dimension("bolts.circle-radius", 20);
      final span = builder.dimension("bolts.angular-span", 2 * Math.PI);

      final body = builder.cylinder(radius, thickness);
      final hole = builder.cylinder(holeRadius, thickness);
      final holes = builder.polarPattern(hole, count, circleRadius, span, {
        origin: Vector(),
        direction: Vector.Z(),
        radialDirection: Vector.X()
      });
      final finish = builder.subtract(body, holes);
      builder.output(finish);
      return {
        document: builder.finish(),
        body: body,
        holes: holes,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  public function resize(flangeRadius:Float, boltCount:Int, boltCircleRadius:Float):Void {
    if (flangeRadius <= 0
      || boltCount < 1 || boltCircleRadius <= 0 || boltCircleRadius + document.parameter("bolts.hole-radius").value
      >= flangeRadius) {
      throw ParametricError("bolt holes must remain inside the flange");
    }
    final transaction = document.beginTransaction();
    try {
      document.parameter("flange.radius").set(flangeRadius);
      document.parameter("bolts.count").set(boltCount);
      document.parameter("bolts.circle-radius").set(boltCircleRadius);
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
