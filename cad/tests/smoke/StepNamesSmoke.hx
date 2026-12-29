import CadKit;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import std.collections.ReadonlyArray;

/** Steps named by their author: faces are tagged with the step's name, so steps added elsewhere leave them alone. */
class StepNamesSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "step names: " + message;
  }

  /** A labelled plate, with `extra` unlabelled steps recorded before it; its faces and the swept face of its `top` edge. */
  static function plate(extra:Int):{names:ReadonlyArray<String>, top:String, saved:String} {
    var top = "";
    final document = DocumentBuilder.build(b -> {
      for (_ in 0...extra) b.boxBetween(100, 101, 0, 1, 0, 1);
      final section = Outline(0, 0).line(20, 0).to("top", 20, 5).line(0, 5).close();
      var body:Null<Feature> = null;
      b.group("Frame", () -> body = b.label(section.extruded(b, Plane(Vector(0, 0, 0), Vector.X(), Vector.Z()),
        10), "Side plate"));
      final builtBody = body;
      if (builtBody == null) throw "step names: expected body feature";
      top = DocumentBuilder.sweptFace(builtBody, "top");
      b.output(builtBody);
    });
    final result = {
      names: document.result().elementNames(CadKit.ShapeKind.Face),
      top: top,
      saved: DocumentCodec.encode(document)
    };
    document.close();
    return result;
  }

  public static function run():Void {
    final first = plate(0);
    final later = plate(3);
    check(first.top == "side(frame.side-plate.1:e.top)",
      "the swept face is named after its step's sketch: " + first.top);
    check([for (name in first.names) if (name.startsWith("frame.side-plate:")) name].length
      == first.names.length,
      "every face is tagged with the step's name: " + first.names);
    check(first.names.join(",") == later.names.join(","),
      "steps recorded before it leave its face names alone: " + later.names);
    check(first.names.contains("frame.side-plate:" + first.top), "the swept face exists: " + first.names);

    final reloaded = DocumentCodec.decode(first.saved);
    reloaded.recompute();
    check(reloaded.result().elementNames(CadKit.ShapeKind.Face).join(",") == first.names.join(","),
      "a saved document keeps its step names");
    reloaded.close();

    final document = DocumentBuilder.build(b -> {
      final a = b.label(b.boxBetween(0, 1, 0, 1, 0, 1), "Block"), c = b.label(b.boxBetween(2, 3, 0, 1, 0, 1), "Block");
      final d = b.label(b.boxBetween(4, 5, 0, 1, 0, 1), "F12");
      check(a.name == "block" && c.name == "block_2", "a repeated label is numbered: " + a.name + ", " + c.name);
      check(d.name == "f12_1", "a label that reads as a step number is set apart: " + d.name);
      b.label(a, "Renamed");
      check(a.name == "block" && a.label == "Renamed", "a new label keeps the name");
      final section = Outline(0, 0).line(1, 0).to("top", 1, 1).line(0, 1).close();
      final swept = section.extruded(b, Plane(Vector(0, 0, 0), Vector.X(), Vector.Z()), 1);
      final face = DocumentBuilder.sweptFace(swept, "top");
      b.label(swept, "Late");
      check(DocumentBuilder.sweptFace(swept, "top") == face,
        "naming a step leaves the tag of an input whose faces were already named");
      final profile = swept.dependencyFeatures()[0];
      final refused = try {
        b.label(profile, "Late profile");
        false;
      } catch (_:Exception) true;
      check(refused, "a step whose faces were already named cannot be named after them");
      b.output(b.unionAll([a, c, d]));
    });
    document.close();
    println("StepNamesSmoke: named steps tag their faces, keep them across inserted steps and saves, and stay unique");
  }
}
