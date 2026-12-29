package materia.cad.sketch.edit;

import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.SketchPattern;
import std.collections.ReadonlyArray;

/** View-only placement of solved seed geometry. No edit, history entry or additional solve. */
class PatternPreview {
  public final seed:Map<String, Bool>;
  public final points:ReadonlyArray<String>;
  public final replaced:Map<String, Bool>;
  public final removed:Map<String, Bool>;
  public final copies:Array<PatternPlacement>;
  public final signature:String;

  public function new(entities:ReadonlyArray<String>, points:ReadonlyArray<String>, count:Int, x:Float, y:Float,
      angle:Float,
      ?existing:SketchPattern) {
    seed = [for (id in entities) id => true];
    this.points = points.copy();
    replaced = Map();
    removed = Map();
    if (existing != null) {
      final members = existing.members;
      for (i in existing.width()...members.length) {
        if (i >= existing.width() * count) removed.set(members[i], true);
        else replaced.set(members[i], true);
      }
    }
    copies = [for (i in 1...count) PatternPlacement(x, y, angle, i)];
    signature = '$count/$x/$y/$angle';
  }

  /** A prospective edit to the total, angle or one signed component of the step vector. */
  public static function field(editor:SketchEditor, group:String, command:String, key:String,
      text:String):Null<PatternPreview> {
    final sketch = editor.peek();
    final p = sketch.patterns().find(item -> item.id == group);
    final pose = editor.solution();
    if (p == null || pose == null || text.trim() == "") return null;
    final link = p.first(sketch);
    final anchor = link.third;
    if (anchor == null) return null;
    final kind = switch command {
      case "pattern-count": ParameterKind.Count;
      case "pattern-angle": ParameterKind.Angle;
      case "dimension": ParameterKind.Length;
      default: return null;
    };
    final input = DimensionInput.parse(text, kind, sketch.units);
    if (!input.ok || !Math.isFinite(input.canonical)) return null;
    var count = p.count;
    if (kind == ParameterKind.Count) {
      if (input.canonical < 2 || input.canonical > 256) return null;
      count = input.canonical.toInt();
    }
    var x:Float;
    var y:Float;
    var angle = 0.0;
    if (link.kind == "rotated") {
      if (kind == ParameterKind.Length) return null;
      x = pose.x(anchor);
      y = pose.y(anchor);
      angle = kind == ParameterKind.Angle ? input.canonical : SketchArrays.respaced(link.value, p.count, count);
      if (angle == 0) return null;
    } else {
      final vector = sketch.viewEntities().find(e -> e.id == anchor);
      if (vector == null || vector.second == null || kind == ParameterKind.Angle) return null;
      x = pose.x(vector.second) - pose.x(vector.first);
      y = pose.y(vector.second) - pose.y(vector.first);
      if (kind == ParameterKind.Length) {
        final row = sketch.viewConstraints().find(c -> c.id == key);
        if (row == null || row.first != vector.first || row.second != vector.second) return null;
        if (row.kind == "horizontalDistance") x = input.shown;
        else if (row.kind == "verticalDistance") y = input.shown;
        else return null;
      }
    }
    final first = [for (id in p.links.slice(0, p.stride())) id => true];
    final points =
      [for (c in sketch.viewConstraints()) if (first.exists(c.id) && c.kind != "equal" && c.second != null) c.second];
    return PatternPreview(p.members.slice(0, p.width()), points, count, x, y, angle, p);
  }
}
