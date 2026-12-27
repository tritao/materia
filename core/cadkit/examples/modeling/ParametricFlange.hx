import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.ParametricError;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.recording.DocumentBuilder;

/** Circular flange with an editable full-circle bolt-hole pattern. */
class ParametricFlange {
  public final document:Document;
  public private(set) var body:CylinderAlongFeature;
  public private(set) var holes:PolarPatternFeature;
  public private(set) var finish:BooleanFeature;

  public function new() {
    var built = build();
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
    var builder = new DocumentBuilder();
    try {
      var radius = builder.dimension("flange.radius", 30);
      var thickness = builder.dimension("flange.thickness", 6);
      var holeRadius = builder.dimension("bolts.hole-radius", 2);
      var count = builder.dimension("bolts.count", 6);
      var circleRadius = builder.dimension("bolts.circle-radius", 20);
      var span = builder.dimension("bolts.angular-span", 2 * Math.PI);

      var body = builder.cylinder(radius, thickness);
      var hole = builder.cylinder(holeRadius, thickness);
      var holes = builder.polarPattern(hole, count, circleRadius, span, new Vector(), Vector.Z(), Vector.X());
      var finish = builder.subtract(body, holes);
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
      throw new ParametricError("bolt holes must remain inside the flange");
    }
    var transaction = document.beginTransaction();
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
