package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchEntity;

/** One closed contour or construction line, plus only its unshared dependencies. */
class ContourRemoval {
  public final edges:Array<String> = [];
  public final points:Array<String> = [];
  public final constraints:Array<String> = [];
  function new() {}

  static function endpoints(edge:SketchEntity):Array<String> {
    if (edge.construction || edge.kind == "circle") return [];
    return edge.pointIds().slice(edge.kind == "arc" ? 1 : 0);
  }

  public static function plan(sketch:ConstrainedSketch, selected:String):Result<ContourRemoval, String> {
    final plan = new ContourRemoval();
    final entities = sketch.entities();
    final byId = new Map<String, SketchEntity>();
    final incident = new Map<String, Array<String>>();
    for (edge in entities) {
      if (edge.kind != "line" && edge.kind != "arc" && edge.kind != "circle")
        return Err("Contour deletion supports lines, arcs and circles");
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
        for (other in neighbors) {
          if (!removed.exists(other)) {
            removed.set(other, true);
            plan.edges.push(other);
          }
        }
      }
    }

    final used = new Map<String, Bool>();
    final candidates = new Map<String, Bool>();
    var remaining = false;
    for (edge in entities) {
      final deleting = removed.exists(edge.id);
      if (!deleting && !edge.construction) remaining = true;
      for (p in edge.pointIds())(deleting ? candidates : used).set(p, true);
    }
    if (!remaining) return Err("Keep at least one profile in the sketch");
    for (point in sketch.points()) {
      if (candidates.exists(point.id) && !used.exists(point.id)) {
        plan.points.push(point.id);
        removed.set(point.id, true);
      }
    }
    for (c in sketch.constraints()) {
      if (c.third != null && removed.exists(c.third)) return Err('Shared constraint #${c.id} prevents deletion');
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
    return Ok(plan);
  }

  public function remove(sketch:ConstrainedSketch):Void {
    for (id in constraints) sketch.removeConstraint(id);
    for (id in edges) sketch.removeEntity(id);
    for (id in points) sketch.removePoint(id);
  }
}
