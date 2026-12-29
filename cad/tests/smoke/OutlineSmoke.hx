import CadKit;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.cad.parametric.features.RevolveFeature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import std.collections.ReadonlyArray;

/** Named outline edges: every swept face is named after its edge, whatever other edges the outline has. Nothing is solved. */
class OutlineSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "outline: " + message;
  }

  static function faces(build:(DocumentBuilder) -> Feature):{
    names:ReadonlyArray<String>,
    swept:Feature,
    volume:Float,
    saved:String
  } {
    var swept:Null<Feature> = null;
    final document = DocumentBuilder.build(b -> {
      final built = build(b);
      swept = built;
      b.output(built);
    });
    final builtSwept = swept;
    if (builtSwept == null) throw "outline: builder did not produce a feature";
    final shape = document.result();
    final result = {
      names: shape.elementNames(CadKit.ShapeKind.Face),
      swept: builtSwept,
      volume: shape.volume(),
      saved: DocumentCodec.encode(document)
    };
    document.close();
    return result;
  }

  static function profileOf(swept:Feature):ProfileFeature {
    final source = (swept is RevolveFeature)
      ? swept.source : cast(swept, ExtrudeFeature).source;
    return cast(source, ProfileFeature);
  }

  /** A stepped shaft's half-section: a journal, a shoulder with a root round, and an optional groove in the larger step. */
  static function shaft(b:DocumentBuilder, groove:Bool):Feature {
    final outline = Outline(0, 0).to("input-end", 4, 0).to("journal", 4, 10).round("root", 0.5).to("shoulder", 6, 10);
    if (groove) outline.to("lead", 6, 14).to("groove-start", 5, 14).to("groove", 5, 15).to("groove-end", 6, 15);
    return outline.to("body", 6, 30).to("output-end", 0, 30).close("axis").turned(b);
  }

  /** Whether the result names a face that `swept` made from `edge`; a result's names carry the sweep's own tag. */
  static function named(result:{names:ReadonlyArray<String>, swept:Feature, volume:Float, saved:String},
      edge:String):Bool
    return result.names.contains(Document.tagOf(result.swept) + ":" + DocumentBuilder.sweptFace(result.swept, edge));

  public static function run():Void {
    final plain = faces(b -> shaft(b, false));
    final grooved = faces(b -> shaft(b, true));
    for (edge in ["input-end", "journal", "root", "shoulder", "body", "output-end"]) {
      check(named(plain, edge), 'plain shaft names its $edge face: ${plain.names}');
      check(named(grooved, edge), 'grooved shaft names its $edge face');
    }
    check(DocumentBuilder.sweptFace(plain.swept, "journal") == DocumentBuilder.sweptFace(grooved.swept, "journal"),
      "a groove elsewhere leaves the journal's name alone");
    check(named(grooved, "groove"), "the groove floor is named");
    // The root round takes material back into the corner: a quarter-circle fillet of 0.5 swept at radius about 4.4.
    check(plain.volume > Math.PI * (16 * 10 + 36 * 20) && plain.volume < Math.PI * (16 * 10 + 36 * 20) + 2,
      "rounded root adds a small ring of material: " + plain.volume);
    check(grooved.volume < plain.volume, "the groove removes material");

    final plate = faces(b -> Outline(0, 0).to("bottom", 20, 0).round("corner", 3).to("right", 20, 10).to("top", 0, 10)
      .close("left").extruded(b, Plane.XY(), 5));
    for (edge in ["bottom", "corner", "right", "top", "left"])
      check(named(plate, edge), 'extruded plate names its $edge face: ${plate.names}');
    check(Math.abs(plate.volume - 5 * (200 - (9 - Math.PI * 9 / 4))) < 1e-6, "rounded plate volume " + plate.volume);

    // Edges nothing refers to are drawn unnamed and named after their points.
    final unnamed = faces(b -> Outline(0, 0).line(20, 0).line(20, 10).to("top", 0, 10).close().extruded(b, Plane.XY(),
      5));
    for (edge in ["e0", "e1", "e2", "top"]) {
      check(named(unnamed, edge),
        'an unnamed edge is named $edge: ${unnamed.names}');
    }

    // The profile shows what code computed, by edge: positions of named square edges and radii of rounds.
    final shown = Map<String, Float>();
    for (dimension in profileOf(plain.swept).dimensions) shown.set(dimension.name, dimension.value);
    check(shown.get("journal.x") == 4 && shown.get("shoulder.y") == 10 && shown.get("root.radius") == 0.5,
      "the profile shows the journal radius, shoulder height and root round: " + [for (k in shown.keys()) k]);

    // Any corner can be rounded: here one between a slanted edge and a horizontal one.
    final slanted = faces(b -> Outline(0, 0).to("bottom", 20, 0).to("slope", 10, 10).round("tip", 2).to("top", 0,
      10).close("left")
      .extruded(b, Plane.XY(), 5));
    check(named(slanted, "tip") && slanted.volume < 5 * 150, "a slanted corner is rounded: " + slanted.volume);

    final reloaded = DocumentCodec.decode(plain.saved);
    reloaded.recompute();
    check(reloaded.result().elementNames(CadKit.ShapeKind.Face).join(",") == plain.names.join(",")
      && Math.abs(reloaded.result().volume() - plain.volume) < 1e-6, "a saved profile reloads to the same faces");
    reloaded.close();

    var rejected = 0;
    for (attempt in [
      () -> Outline(0, 0).to("a", 1, 0).to("a", 1, 1).close("b").edges(),
      () -> Outline(0, 0).to("a b", 1, 0).to("c", 1, 1).close("d").edges(),
      () -> Outline(0, 0).to("a", 1, 0).round("r", 2).to("c", 1, 1).close("d").edges()
    ]) {
      try {
        attempt();
      } catch (_:Exception) rejected++;
    }
    check(rejected == 3, "repeated names, escaped characters and oversized rounds are refused");

    // A spline edge sweeps to one named face; a lone arc is a circle; a ball is a turned half-disc.
    final curved = faces(b -> b.extrude(b.profile([
      ProfileEdge.Straight(Vector(0, 0), Vector(10, 0)),
      ProfileEdge.Named("crest", ProfileEdge.Spline([
        Vector(10, 0),
        Vector(8, 4),
        Vector(5, 5),
        Vector(0, 3)
      ])),
      ProfileEdge.Straight(Vector(0, 3), Vector(0, 0))
    ]), 2));
    check(named(curved, "crest"), "a spline edge names its face: " + curved.names);
    final curvedAgain = DocumentCodec.decode(curved.saved);
    curvedAgain.recompute();
    check(Math.abs(curvedAgain.result().volume() - curved.volume) < 1e-6,
      "a saved spline profile rebuilds the same solid");
    curvedAgain.close();
    final disc =
      faces(b -> b.extrude(b.profile([ProfileEdge.Named("rim", ProfileEdge.Arc(Vector(0, 0), 3, 0, 0, false))]),
      2));
    check(Math.abs(disc.volume - Math.PI * 9 * 2) < 1e-3 && named(disc, "rim"),
      "one arc closing on itself is a circle: " + disc.volume);
    final ball = faces(b -> b.sphere(Vector(1, 2, 3), 2));
    check(Math.abs(ball.volume - 4 / 3 * Math.PI * 8) < 1e-3, "a sphere has a ball's volume: " + ball.volume);
    final ballAgain = DocumentCodec.decode(ball.saved);
    ballAgain.recompute();
    check(Math.abs(ballAgain.result().volume() - ball.volume) < 1e-6, "a saved sphere rebuilds the same ball");
    ballAgain.close();
  }
}
