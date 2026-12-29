import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.cad.parametric.features.HolesFeature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.assembly.AssemblyFrames as F;
import materia.project.ThreadSpecData.ThreadHand;

/** Holes described by `HoleSpec` and cut by one `holes` feature: geometry, face names and the saved form. */
class HolesFeatureSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "HolesFeatureSmoke: " + message;
  }

  static function near(a:Float, b:Float, what:String):Void check(Math.abs(a - b) < 1e-6 * Math.max(1, Math.abs(b)),
    '$what: $a vs $b');

  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "HolesFeatureSmoke: expected feature shape";
    return shape;
  }

  static function m8():materia.cad.threads.ThreadSpec return materia.cad.threads.ThreadSpec("M8", 8, 1.25,
    {starts: 1, hand: RightHand, internal: true});

  static function specs():Array<HoleSpec> {
    // The plate's top face, +Z into the material (pointing down), as a joint's face frame is.
    // Its +Y is world -Y, so holes at frame y 10..30 lie in the plate (world y -60..0).
    final top = F.fromRotationMatrix(0, 0, 20, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]);
    return [
      {
        frame: top,
        x: 20,
        y: 10,
        diameter: 6.8,
        depth: 13,
        kind: Tapped({spec: m8().data(), length: 10}),
        name: "J1.h1.tap"
      },
      {
        frame: top,
        x: 50,
        y: 10,
        diameter: 9,
        depth: 20,
        through: true,
        kind: Clearance({screw: "M8"}),
        name: "J2.h1.clearance",
        recess: {diameter: 15, depth: 11.5, name: "J2.h1.counterbore"}
      },
      {frame: top, x: 80, y: 30, diameter: 6, depth: 20, kind: Dowel, fit: "H7", through: true}
    ];
  }

  /** 100 x 60 x 20 plate less: a 13 deep tap drill, a through clearance hole counterbored 11.5 from the far face, a through dowel. */
  static function expectedVolume():Float {
    final area = (d:Float) -> Math.PI * d * d / 4;
    return 100 * 60 * 20 - area(6.8) * 13 - (area(9) * (20 - 11.5) + area(15) * 11.5) - area(6) * 20;
  }

  public static function run():Void {
    final document = DocumentBuilder.build(b -> {
      final plate = b.boxBetween(0, 100, -60, 0, 0, 20);
      b.output(b.holes(plate, specs()));
    });
    final shape = shapeOf(document.outputFeature());
    near(shape.volume(), expectedVolume(), "plate with holes");
    final names = shape.elementNames(CadKit.ShapeKind.Face).join(" ");
    for (name in ["J1.h1.tap", "J2.h1.clearance", "J2.h1.counterbore", "cut1"])
      check(names.contains(name), 'faces named under $name: $names');

    // The same tools as MachineComponent.machined cuts (it calls HolesFeature.tools): identical solid.
    final raw = Part.box(100, 60, 20);
    final body = raw.translated(materia.cad.modeling.Vector(50, -30, 0));
    raw.close();
    final tools = HolesFeature.tools(specs());
    final direct = body.subtractAll(tools);
    near(direct.volume(), shape.volume(), "same volume as the direct cut");
    final directNames = direct.shape.elementNames(CadKit.ShapeKind.Face).join(" ");
    // The document prefixes each name with the feature that made it (f1:, f2:); the rest is the same name.
    final unprefixed = [for (name in names.split(" ")) std.regex.Regex.compile("^f[0-9]+:").unwrap().replace(name,
      "")].join(" ");
    check(unprefixed == directNames, 'same face names as the direct cut: $unprefixed vs $directNames');
    direct.close();
    body.close();
    for (tool in tools) tool.close();

    final threads = materia.cad.threads.Threads.ofShape(shape);
    check(threads.length == 1 && threads[0].attribute.spec.designation == "M8",
      "the tapped bore carries its M8 thread");
    near(threads[0].length, 10, "the thread runs its length from the mouth");

    final text = DocumentCodec.encode(document);
    check(text.contains('"type":"holes"') && text.contains('"J2.h1.counterbore"'),
      "holes saved with their names");
    document.close();
    final restored = DocumentCodec.decode(text);
    check(DocumentCodec.encode(restored) == text, "save after restore is identical");
    near(shapeOf(restored.outputFeature()).volume(), expectedVolume(), "restored plate");
    restored.close();
    brokenBore();
    println("HolesFeatureSmoke: hole specs cut in one step, named, threaded, saved and identical to the direct cut");
  }

  /**
   * A tap that breaks into a cavity: the bore is split, each piece keeps the thread from the one mouth, and the hole is
   * accepted while what survives holds the screw.
   */
  static function brokenBore():Void {
    // A 20 mm plate with a 6 mm cavity from z 6 to 12 across the hole: the thread, cut 16 mm from the top, keeps 8 + 2 mm.
    function plate(b:DocumentBuilder, needed:Float) {
      final body = b.cutAll(b.boxBetween(0, 40, -40, 0, 0, 20), [b.boxBetween(-1, 41, -25, -15, 6, 12)]);
      final top = F.fromRotationMatrix(0, 0, 20, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]);
      return b.holes(body, [{
        frame: top,
        x: 20,
        y: 20,
        diameter: 6.8,
        depth: 18,
        name: "J1.h1.tap",
        kind: Tapped({spec: m8().data(), length: 16, engagement: needed})
      }]);
    }
    final document = DocumentBuilder.build(b -> b.output(plate(b, 9)));
    final threads = materia.cad.threads.Threads.ofShape(shapeOf(document.outputFeature()));
    var kept = 0.0;
    for (thread in threads) kept += thread.length;
    check(threads.length == 2, 'the broken bore carries the thread on both pieces: ${threads.length}');
    near(kept, 10, "thread kept: 16 cut less the 6 mm the cavity takes");
    document.close();
    final refused = try {
      DocumentBuilder.build(b -> b.output(plate(b, 11))).close();
      false;
    } catch (error:Exception) '$error'.contains("keeps 10 mm of M8 thread");
    check(refused, "a broken bore that keeps less thread than the screw needs is refused");
  }

  public static function main():Void run();
}
