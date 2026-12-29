import materia.cad.modeling.Axis;
import materia.cad.modeling.BuildPart;
import materia.cad.modeling.BuildSketch;
import materia.cad.modeling.Locations;
import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Selection;

/** An 80 x 50 x 6 plate, four diameter-6 holes, and radius-2 outer corners. */
class MountingPlate {
  public static function build():Part {
    return Scope.run((scope:Scope) -> {
      final sketch = scope.own(BuildSketch.build(b -> {
        b.rectangle(80, 50);
        b.circles(3, Locations.grid(2, 2, 60, 30), Subtract);
      }));
      return BuildPart.build(b -> {
        b.extrude(sketch, 6);
        final corners = b.edges().parallel(Axis.Z()).filter(edge -> {
          return Math.abs(Selection.center(edge).x) > 39;
        });
        try {
          b.fillet(corners, 2);
          corners.close();
        } catch (error:Exception) {
          corners.close();
          throw error;
        }
      });
    });
  }

  static function main():Int {
    final plate = build();
    {
      defer plate.close();
      plate.exportStep("mounting-plate.step");
    }
    return 0;
  }
}
