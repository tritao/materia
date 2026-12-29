package materia.cam;

import materia.tooling.panel.PanelPlan.PanelOperation;

/** Breadth-first tool-block scheduling. Saturating a tool's ready operations
 * cannot worsen a precedence-only schedule; every level is exactly one load.
 */
class PanelToolOrder {
  public static function order(operations:Array<PanelOperation>, number:(PanelOperation) -> Int):Array<PanelOperation> {
    final tools = [for (op in operations) number(op)];
    final unique:Array<Int> = [];
    for (tool in tools) {
      if (!unique.contains(tool)) unique.push(tool);
    }
    unique.sort((a, b) -> std.Comparison.compare(a, b));
    final states:Array<Array<PanelOperation>> = [[]];
    final seen = Map<String, Bool>();
    var cursor = 0;
    while (cursor < states.length) {
      final done = states[cursor++];
      if (done.length == operations.length) return done;
      for (tool in unique) {
        final next = done.copy();
        var changed = true;
        while (changed) {
          changed = false;
          for (op in operations) {
            if (!next.contains(op)
              && number(op) == tool && (op.accessVia == null || next.count(p -> p.id == op.accessVia) == 1)
              && (op.kind != OutsideProfile || next.length == operations.length - 1)) {
              next.push(op);
              changed = true;
            }
          }
        }
        if (next.length == done.length) continue;
        final ids = [for (op in next) op.id];
        std.Comparison.sort(ids);
        final key = ids.join("|");
        if (!seen.exists(key)) {
          seen.set(key, true);
          states.push(next);
        }
        if (states.length > 50000) throw "Panel tool scheduling exceeds exact search limit";
      }
    }
    throw "Cyclic panel CAM operation prerequisites";
  }
}
