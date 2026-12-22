package cadkit.parametric;

import cadkit.sketch.ConstrainedSketch;
import spatialkit.LengthUnit;
import std.document.StructureEdit;

/** Append the sketch tools' new geometry without rewriting existing seeds or formulas.
 * Local draft IDs are mapped once, including references between new blocks.
 */
class HxdProfileInsert {
  public static function source(part:DocumentHxd, sketchId:String, original:ConstrainedSketch,
      draft:ConstrainedSketch):Result<String, String> {
    final parent = part.blockById(sketchId);
    if (parent == null || parent.kind != "constrained") return Err("Missing constrained sketch");
    final points = draft.points().slice(original.points().length);
    final edges = draft.entities().slice(original.entities().length);
    final constraints = draft.constraints().slice(original.constraints().length);
    final circle = edges.length == 1 && edges[0].kind == "circle";
    final guide = edges.length == 1 && edges[0].kind == "line" && edges[0].construction;
    if (!circle && !guide && edges.length != 4) return Err("Expected a complete sketch tool gesture");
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
    final ids = new Map<String, String>();
    final anchored = new Map<String, Bool>();
    for (point in original.points()) {
      ids.set(point.id, point.id);
      anchored.set(point.id, true);
    }
    for (edge in original.entities()) ids.set(edge.id, edge.id);
    function ref(key:Null<String>):String {
      if (key == null) throw new ParametricError("Missing sketch reference");
      return ids.get(key) ?? throw new ParametricError('Unknown sketch reference $key');
    }
    for (point in points) {
      final id = fresh();
      ids.set(point.id, id);
      add('point #$id { x = ${length(point.x)} y = ${length(point.y)} }');
    }
    for (edge in edges) {
      final id = fresh();
      ids.set(edge.id, id);
      switch edge.kind {
        case "circle":
          if (!(edge.radius > 0)) return Err("Invalid circle");
          add('circle #$id { center = "${ref(edge.first)}" radius = ${length(edge.radius)} }');
        case "line":
          final construction = edge.construction ? " construction = true" : "";
          add('line #$id { start = "${ref(edge.first)}" end = "${ref(edge.second)}"$construction }');
        default: return Err("Unsupported sketch entity " + edge.kind);
      }
    }

    var drivenRim = false;
    for (c in constraints) {
      final id = fresh();
      final first = ref(c.first);
      switch c.kind {
        case "horizontal", "vertical": add('${c.kind} #$id { line = "$first" }');
        case "midpoint", "pointOn":
          final field = c.kind == "midpoint" ? "line" : "entity";
          add('${c.kind} #$id { point = "$first" $field = "${ref(c.second)}" }');
          anchored.set(c.first, true);
          if (circle && c.second == edges[0].id) drivenRim = true;
        default: return Err("Unsupported sketch constraint " + c.kind);
      }
    }
    function fix(key:String):Void {
      if (!anchored.exists(key)) add('fixed #${fresh()} { point = "${ref(key)}" }');
    }
    if (guide) {
      for (p in points) fix(p.id);
    } else if (circle) {
      final edge = edges[0];
      fix(edge.first);
      if (!drivenRim) {
        final radius = fresh();
        add('radius "Radius $radius" #$radius { entity = "${ref(edge.id)}" length = ${length(edge.radius)} }');
      }
    } else {
      // If the opposite corner was snapped, let it drive the box. Two
      // anchored corners already determine its size, even when seeds differ.
      final first = edges[0].first, opposite = edges[2].first;
      if (!anchored.exists(opposite)) fix(first);
      if (!anchored.exists(first) || !anchored.exists(opposite)) {
        final solved = draft.solve();
        for (i in 0...2) {
          final a = edges[i].first, b = edges[i + 1].first;
          final distance = Math.abs(solved.point(a)[i] - solved.point(b)[i]);
          if (!(distance > 0)) return Err("Rectangle sides must have positive length");
          final label = i == 0 ? "Width" : "Height";
          final dimension = fresh();
          add('distance "$label $dimension" #$dimension { start = "${ref(a)}" end = "${ref(b)}" length = ${length(distance)} }');
        }
      }
    }
    final result = try part.hxd.restructure(edits);
    return Ok(result.source);
  }
}
