package materia.framing.authoring;

import materia.arch.AssemblyEdit;
import materia.arch.Authoring;
import materia.arch.Plan;
import materia.bim.core.Wall;
import materia.framing.SteelFraming;
import materia.framing.SteelPreset;
import std.document.StructureEdit;
import std.json.Json;

/** All selected walls are published in one validated document revision. */
class SteelEdit {

  static function wall(plan:Plan, id:String):Result<Wall, String> {
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id == id) return Ok(w);
      }
    }
    return Err('Choose a wall in this project');
  }

  public static function frame(plan:Plan, ids:Array<String>, profile:String, spacing:Int):Result<Plan, String> {
    final preset = SteelPreset.studs().find(s -> s.profile == profile);
    if (preset == null || ids.length == 0) return Err("Choose a wall and a steel profile");
    if (spacing < 2 * preset.flange) return Err("Stud spacing must allow two flanges");
    var next = plan;
    var assembly = "";
    for (id in ids) {
      final w = try wall(next, id);
      if (w.assembly.wallContribution != SteelFraming.ID) {
        if (assembly == "") {
          final fresh = Authoring.allocator(next);
          assembly = fresh();
          final layer = fresh();
          final text =
            'assembly "LGS ${preset.web} mm" #$assembly { wallContribution = "${SteelFraming.ID}" layer "Steel core" #$layer { thickness = ${preset.web}mm } }';
          next = try
            FramingPipeline.resolve(try next.binding.restructure([Insert(next.binding.document.roots[0], text)]),
            extensions: plan.extensions);
        }
        next = try AssemblyEdit.assign(next, id, assembly);
      }
      if (next.wallBlock(id) == null) next = try AssemblyEdit.defineBoundary(next, id);
      final block = next.wallBlock(id);
      if (block == null || block.id == null) return Err("Missing wall definition");
      final key = block.id;
      var doc = next.binding.document;
      for (item in [
        {name: "steelPreset", value: Json.print(Text(profile))},
        {name: "studSpacing", value: spacing + "mm"}
      ]) {
        final target = doc.byId(key) ?? throw Exception("Missing framing target");
        final field = target.field(item.name);
        if (field != null) {
          switch field.expression {
            case Text(_), Decimal(_, _):
            default: return Err('Edit the ${item.name} formula in HXON');
          }
        }
        doc = switch doc.setField(target, item.name, item.value) {
          case Ok(updated): updated;
          case Err(error): return Err(error.message);
        };
      }
      next = try FramingPipeline.load(doc.source, plan.extensions);
    }
    return keepsStuds(plan, next);
  }

  /** Refuses an edit that changes the spacing under a wall's stud overrides, whose slots would then mean other studs. */
  internal static function keepsStuds(before:Plan, after:Plan):Result<Plan, String> {
    for (level in before.levels) {
      for (old in level.walls) {
        if (old.studOverrides.length > 0) {
          final next = try wall(after, old.id);
          if (next.studSpacing != old.studSpacing) {
            return Err('Wall #${old.id} has stud overrides set at ${old.studSpacing} mm spacing ('
              + [for (change in old.studOverrides) "#" + change.id].join(", ")
              + "). Remove them before changing the spacing");
          }
        }
      }
    }
    return Ok(after);
  }

  public static function move(plan:Plan, id:String, member:String, bayEnd:String, along:Int):Result<Plan, String> {
    final w = try wall(plan, id);
    final target = plan.wallBlock(id) == null ? try AssemblyEdit.defineBoundary(plan, id) : plan;
    final block = target.wallBlock(id);
    if (block == null || w.assembly.wallContribution != SteelFraming.ID
      || bayEnd == "") {
      return Err("Select an intermediate stud");
    }
    final existing = w.studOverrides.find(o -> o.member == member);
    if (existing != null) {
      if (existing.bayEnd != bayEnd || existing.along == null) return Err("Select a current stud");
      final moved = try plan.setLength(existing.id, "along", along);
      if (existing.spacing != null) return Ok(moved);
      // Placing the stud again confirms which one an older override means.
      final placed = moved.binding.document.byId(existing.id) ?? throw Exception("Missing adjustment");
      return switch moved.binding.document.setField(placed, "spacing", w.studSpacing + "mm") {
        case Ok(doc): FramingPipeline.load(doc.source, plan.extensions);
        case Err(problem): Err(problem.message);
      };
    }
    final key = Authoring.allocator(target)();
    final text =
      'moveStud "Adjusted stud" #$key { member = ${Json.print(Text(member))} bayEnd = ${Json.print(Text(bayEnd))} spacing = ${w.studSpacing}mm along = ${along}mm }';
    return FramingPipeline.resolve(try target.binding.restructure([Insert(block, text)]), extensions: plan.extensions);
  }

  public static function reset(plan:Plan, id:String, member:String):Result<Plan, String> {
    final w = try wall(plan, id);
    final change = w.studOverrides.find(o -> o.member == member && o.along != null);
    if (change == null) return Err("Stud already follows the layout");
    final block = plan.binding.document.byId(change.id) ?? throw Exception("Missing adjustment");
    return FramingPipeline.resolve(try plan.binding.restructure([Delete(block)]), extensions: plan.extensions);
  }
}
