package materia.arch;

import std.expression.Value;
import std.json.Json;

/** Publish all room metadata changes as a single validated plan. */
class RoomDetails {
  public static function edit(plan:Plan, id:String, name:String, number:String, use:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || (block.kind != "room" && block.kind != "space")) return Err("Choose a room");
    if (name.trim() == "" || use.trim() == "") return Err("Enter a room name and use");
    var doc = plan.binding.document;
    for (change in [{key: "number", value: number.trim()}, {key: "use", value: use.trim()}]) {
      final current = try plan.binding.model.resolve(block.kind + ".id_" + id + "." + change.key);
      switch current {
        case Text(value): if (value.trim() == change.value) continue;
        default: return Err("Expected room text");
      }
      final target = doc.byId(id);
      if (target == null) return Err("Missing room");
      final field = target.field(change.key);
      if (field != null) {
        switch field.expression {
          case Text(_):
          default: return Err('Edit the ${change.key} expression in HXON');
        }
      }
      doc = switch doc.setField(target, change.key, Json.print(Text(change.value))) {
        case Ok(next): next;
        case Err(problem): return Err(problem.message);
      }
    }
    final binding = doc == plan.binding.document ? plan.binding : try Plan.bindSource(doc.source);
    if (name.trim() == block.labels[0]) return binding == plan.binding ? Ok(plan) : plan.resolveBinding(binding);
    final target = binding.document.byId(id);
    if (target == null) return Err("Missing room");
    return plan.resolveBinding(try binding.restructure([Rename(target, 0, name.trim())]));
  }
}
