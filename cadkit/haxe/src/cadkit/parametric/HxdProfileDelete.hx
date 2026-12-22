package cadkit.parametric;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchEntity;
import std.document.StructureEdit;

/** One closed contour or construction line, plus only its unshared dependencies. */
class HxdProfileDelete {
  public final edges:Array<String> = [];
  public final points:Array<String> = [];
  public final constraints:Array<String> = [];
  public final before:String;
  public var after(default, null):String = "";

  function new(before:String) this.before = before;

  static function endpoints(edge:SketchEntity):Array<String> {
    if (edge.construction || edge.kind == "circle") return [];
    return edge.pointIds().slice(edge.kind == "arc" ? 1 : 0);
  }

  public static function plan(part:DocumentHxd, sketchId:String, sketch:ConstrainedSketch,
      selected:String):Result<HxdProfileDelete, String> {
    final parent = part.blockById(sketchId);
    if (parent == null || parent.kind != "constrained") return Err("Missing constrained sketch");
    final plan = new HxdProfileDelete(part.hxd.source);
    final entities = sketch.entities();
    final byId = new Map<String, SketchEntity>();
    final incident = new Map<String, Array<String>>();
    for (edge in entities) {
      byId.set(edge.id, edge);
      for (p in endpoints(edge)) {
        final neighbors = incident.get(p) ?? [];
        neighbors.push(edge.id);
        incident.set(p, neighbors);
      }
    }
    final removed = new Map<String, Bool>();
    plan.edges.push(selected);
    removed.set(selected, true);
    var index = 0;
    while (index < plan.edges.length) {
      final edge = byId.get(plan.edges[index++]);
      if (edge == null) return Err("Unknown sketch edge");
      for (p in endpoints(edge)) {
        final neighbors = incident.get(p);
        if (neighbors == null || neighbors.length != 2) return Err('Open or branched contour at #$p');
        for (other in neighbors) if (!removed.exists(other)) {
          removed.set(other, true);
          plan.edges.push(other);
        }
      }
    }

    final used = new Map<String, Bool>();
    final candidates = new Map<String, Bool>();
    var remaining = false;
    for (edge in entities) {
      final deleting = removed.exists(edge.id);
      if (!deleting && !edge.construction) remaining = true;
      for (p in edge.pointIds()) (deleting ? candidates : used).set(p, true);
    }
    if (!remaining) return Err("Keep at least one profile in the sketch");
    for (point in sketch.points()) if (candidates.exists(point.id) && !used.exists(point.id)) {
      plan.points.push(point.id);
      removed.set(point.id, true);
    }
    for (c in sketch.constraints()) {
      final a = removed.exists(c.first);
      final b = c.second != null && removed.exists(c.second);
      if (!a && !b) continue;
      if (c.second != null && a != b) {
        final binding = a && (c.kind == "pointOn" || c.kind == "midpoint");
        final side = c.kind == "distance" && candidates.exists(c.first) && candidates.exists(c.second);
        if (!binding && !side) return Err('Shared ${c.kind} constraint #${c.id} prevents deletion');
      }
      plan.constraints.push(c.id);
      removed.set(c.id, true);
    }
    final edits:Array<StructureEdit> = [];
    for (child in parent.children) if (child.id != null && removed.exists(child.id)) edits.push(Delete(child));
    if (edits.length != plan.edges.length + plan.points.length + plan.constraints.length)
      return Err("Sketch no longer matches the document");
    final next = try part.hxd.restructure(edits);
    plan.after = next.source;
    return Ok(plan);
  }
}
