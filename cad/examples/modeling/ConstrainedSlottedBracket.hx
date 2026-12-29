import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.NamedParameter;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sketch.ArcAngles;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/** Constrained rectangular bracket with a tangent capsule slot and two holes. */
class ConstrainedSlottedBracket {
  public final document:Document;
  public private(set) var profile:ConstrainedSketchFeature;
  public private(set) var extrusion:ExtrudeFeature;
  public private(set) var finish:FilletFeature;

  public function new() {
    final built = build();
    document = built.document;
    profile = built.profile;
    extrusion = built.extrusion;
    finish = built.finish;
  }

  private static function build():{
    document:Document,
    profile:ConstrainedSketchFeature,
    extrusion:ExtrudeFeature,
    finish:FilletFeature
  } {
    final builder = DocumentBuilder();
    try {
      final width = builder.dimension("bracket.width", 80);
      final height = builder.dimension("bracket.height", 50);
      final holeRadius = builder.dimension("holes.radius", 3);
      final thickness = builder.dimension("bracket.thickness", 6);
      final filletRadius = builder.dimension("fillet.radius", 2);
      final dimensions:Map<String, NamedParameter> = Map();
      dimensions.set("body.width", width);
      dimensions.set("body.height", height);
      dimensions.set("hole.radius", holeRadius);
      final profile = builder.constrainedSketch(makeSketch(width.value, height.value, holeRadius.value), dimensions);
      final extrusion = builder.extrude(profile, thickness);
      final finish = builder.fillet(extrusion, filletRadius,
        SelectionRecipe("edge", "line", Vector.Z(), "ends", Vector.X(), 4));
      builder.output(finish);
      return {
        document: builder.finish(),
        profile: profile,
        extrusion: extrusion,
        finish: finish
      };
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  private static function makeSketch(width:Float, height:Float, holeRadius:Float):ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final halfWidth = width / 2;
    final halfHeight = height / 2;
    for (point in [
      SketchPoint("body.bl", -halfWidth, -halfHeight), SketchPoint("body.br", halfWidth, -halfHeight),
      SketchPoint("body.tr", halfWidth, halfHeight), SketchPoint("body.tl", -halfWidth, halfHeight),
      SketchPoint("axis.x0", -1, 0), SketchPoint("axis.x1", 1, 0),
      SketchPoint("axis.y0", 0, -1), SketchPoint("axis.y1", 0, 1),
      SketchPoint("slot.left", -10, 0), SketchPoint("slot.right", 10, 0),
      SketchPoint("slot.bl", -10, -5), SketchPoint("slot.br", 10, -5),
      SketchPoint("slot.tl", -10, 5), SketchPoint("slot.tr", 10, 5),
      SketchPoint("hole.left", -28, 0), SketchPoint("hole.right", 28, 0)
    ]) {
      sketch.addPoint(point);
    }

    sketch.addEntity(SketchEntity.line("body.bottom", "body.bl", "body.br"))
      .addEntity(SketchEntity.line("body.right", "body.br", "body.tr"))
      .addEntity(SketchEntity.line("body.top", "body.tr", "body.tl"))
      .addEntity(SketchEntity.line("body.left", "body.tl", "body.bl"))
      .addEntity(SketchEntity.line("axis.x", "axis.x0", "axis.x1", true))
      .addEntity(SketchEntity.line("axis.y", "axis.y0", "axis.y1", true))
      .addEntity(SketchEntity.line("slot.bottom", "slot.bl", "slot.br"))
      .addEntity(SketchEntity.line("slot.top", "slot.tl", "slot.tr"))
      .addEntity(SketchEntity.circle("hole.leftCircle", "hole.left", holeRadius))
      .addEntity(SketchEntity.circle("hole.rightCircle", "hole.right", holeRadius));
    // Each arc end is joined to the slot line it meets, so the slot is one closed loop.
    ArcAngles.addWithJoins(sketch, "slot.rightArc", {
      center: "slot.right",
      radius: 5,
      startAngle: -Math.PI / 2,
      endAngle: Math.PI / 2
    });
    ArcAngles.addWithJoins(sketch, "slot.leftArc", {
      center: "slot.left",
      radius: 5,
      startAngle: Math.PI / 2,
      endAngle: 3 * Math.PI / 2
    });

    for (id in [
      "axis.x0",
      "axis.x1",
      "axis.y0",
      "axis.y1",
      "slot.left",
      "slot.right",
      "slot.bl",
      "slot.br",
      "slot.tl",
      "slot.tr",
      "hole.left",
      "hole.right"
    ]) {
      sketch.addConstraint(SketchConstraint.fixed("fixed." + id, id));
    }
    sketch.addConstraint(SketchConstraint.horizontal("body.bottom.horizontal", "body.bottom"))
      .addConstraint(SketchConstraint.horizontal("body.top.horizontal", "body.top"))
      .addConstraint(SketchConstraint.vertical("body.left.vertical", "body.left"))
      .addConstraint(SketchConstraint.vertical("body.right.vertical", "body.right"))
      .addConstraint(SketchConstraint.distance("body.width", "body.bl", "body.br", width))
      .addConstraint(SketchConstraint.distance("body.height", "body.br", "body.tr", height))
      .addConstraint(SketchConstraint.symmetric("body.bottom.centered", "body.bl", "body.br", "axis.y"))
      .addConstraint(SketchConstraint.symmetric("body.right.centered", "body.br", "body.tr", "axis.x"));
    sketch.addConstraint(SketchConstraint.tangent("slot.tangent.bottomRight", "slot.bottom", "slot.rightArc"))
      .addConstraint(SketchConstraint.tangent("slot.tangent.topRight", "slot.top", "slot.rightArc"))
      .addConstraint(SketchConstraint.tangent("slot.tangent.topLeft", "slot.top", "slot.leftArc"))
      .addConstraint(SketchConstraint.tangent("slot.tangent.bottomLeft", "slot.bottom", "slot.leftArc"))
      .addConstraint(SketchConstraint.radius("hole.radius", "hole.leftCircle", holeRadius))
      .addConstraint(SketchConstraint.equal("hole.equal", "hole.leftCircle", "hole.rightCircle"));
    return sketch;
  }

  public function resize(width:Float, height:Float, holeRadius:Float, thickness:Float, filletRadius:Float):Void {
    if (width <= 65 || height <= 25 || holeRadius <= 0 || holeRadius >= 8 || thickness <= 0 || filletRadius <= 0)
      throw ParametricError("bracket dimensions must keep the slot and holes inside the body");
    final transaction = document.beginTransaction();
    try {
      document.parameter("bracket.width").set(width);
      document.parameter("bracket.height").set(height);
      document.parameter("holes.radius").set(holeRadius);
      document.parameter("bracket.thickness").set(thickness);
      document.parameter("fillet.radius").set(filletRadius);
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
