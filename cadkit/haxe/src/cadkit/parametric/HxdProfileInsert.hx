package cadkit.parametric;

import cadkit.sketch.ConstrainedSketch;
import spatialkit.LengthUnit;
import std.document.StructureEdit;

/** Translate one independent circle or axis-aligned rectangle from the sketch tools.
 * Only new blocks are written. Existing seeds, expressions and IDs stay untouched.
 */
class HxdProfileInsert {
  public static function source(part:DocumentHxd, sketchId:String, original:ConstrainedSketch,
      draft:ConstrainedSketch):Result<String, String> {
    final parent = part.blockById(sketchId);
    if (parent == null || parent.kind != "constrained") return Err("Missing constrained sketch");
    final points = draft.points().slice(original.points().length);
    final edges = draft.entities().slice(original.entities().length);
    final circle = points.length == 1 && edges.length == 1 && edges[0].kind == "circle";
    if (!circle && (points.length != 4 || edges.length != 4)) return Err("Draw a complete circle or rectangle");
    final target:std.document.Block = parent;
    final edits:Array<StructureEdit> = [];
    var serial = 0;
    function fresh():String {
      var id = "d" + serial++;
      while (part.blockById(id) != null) id = "d" + serial++;
      return id;
    }
    function add(source:String):Void edits.push(Insert(target, source));
    final mm = LengthUnit.millimetresPerUnit(part.part.length_unit);
    function length(value:Float):String return '${value * mm}mm';
    final ids:Array<String> = [];
    for (p in points) {
      final id = fresh();
      ids.push(id);
      add('point #$id { x = ${length(p.x)} y = ${length(p.y)} }');
    }
    add('fixed #${fresh()} { point = "${ids[0]}" }');
    if (circle) {
      final edge = edges[0];
      if (edge.first != points[0].id || !(edge.radius > 0)) return Err("Invalid circle");
      final entity = fresh(), radius = fresh();
      add('circle #$entity { center = "${ids[0]}" radius = ${length(edge.radius)} }');
      add('radius "Radius $radius" #$radius { entity = "$entity" length = ${length(edge.radius)} }');
    } else {
      for (i in 0...4) {
        final next = (i + 1) % 4;
        final a = points[i], b = points[next], edge = edges[i];
        final horizontal = i % 2 == 0;
        if (edge.kind != "line" || edge.first != a.id || edge.second != b.id
          || (horizontal ? a.y != b.y : a.x != b.x)) return Err("Expected an axis-aligned rectangle");
        final entity = fresh();
        add('line #$entity { start = "${ids[i]}" end = "${ids[next]}" }');
        final alignment = horizontal ? "horizontal" : "vertical";
        add('$alignment #${fresh()} { line = "$entity" }');
        if (i < 2) {
          final distance = Math.abs(horizontal ? b.x - a.x : b.y - a.y);
          if (!(distance > 0)) return Err("Rectangle sides must have positive length");
          final label = horizontal ? "Width" : "Height";
          final dimension = fresh();
          add('distance "$label $dimension" #$dimension { start = "${ids[i]}" end = "${ids[next]}" length = ${length(distance)} }');
        }
      }
    }
    final result = try part.hxd.restructure(edits);
    return Ok(result.source);
  }
}
