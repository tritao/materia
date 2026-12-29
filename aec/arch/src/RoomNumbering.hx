package materia.arch;

import materia.arch.RoomSchedule.RoomQuery;
import std.expression.Value;
import std.json.Json;

struct RoomCheck {
  public final problem:String;
  public final proposal:String;
}

/** A preview belongs to one immutable building snapshot. Filters limit edits,
    but all storeys participate in numbering and duplicate detection. */
class RoomNumbering {
  final base:Plan;
  final checks = Map<String, RoomCheck>();
  final changes:Array<String> = [];
  public private(set) var count = 0;
  public var proposed:Int {
    get return changes.length;
  }

  public function check(id:String):Null<RoomCheck> return checks.get(id);

  public function new(plan:Plan, query:RoomQuery) {
    base = plan;
    final used = Map<String, Int>();
    var ground = 0;
    for (level in plan.levels) {
      if (level.elevation < 0) ground++;
      for (room in level.spaces) {
        final key = plan.roomNumber(room.id).toLowerCase();
        if (key != "") used.set(key, (used.get(key) ?? 0) + 1);
      }
    }
    for (i in 0...plan.levels.length) {
      final level = plan.levels[i];
      if (query.level != "" && query.level != level.id) continue;
      final floor = i - ground;
      final prefix = if (floor < 0) "B" + (-floor) + "-" else if (floor == 0) "G" else '${floor}';
      var next = 1;
      for (room in level.spaces) {
        if (query.use != "" && query.use != room.use) continue;
        final issues:Array<String> = [];
        final number = plan.roomNumber(room.id);
        var proposal = "";
        if (number == "") {
          final block = plan.binding.document.byId(room.id);
          final field = block?.field("number");
          final editable = field == null || switch field.expression {
            case Text(_): true;
            default: false;
          };
          if (block == null || !editable) {
            issues.push("Missing number (edit in HXON)");
          }
          else {
            issues.push("Missing number");
            do {
              proposal = prefix + (next < 10 ? "0" : "") + next;
              next++;
            } while (used.exists(proposal.toLowerCase()));
            used.set(proposal.toLowerCase(), 1);
            changes.push(room.id);
          }
        } else if ((used.get(number.toLowerCase()) ?? 0) > 1) issues.push("Duplicate " + number);
        final use = room.use.trim().toLowerCase();
        if (use == "" || use == "room" || use == "unclassified") issues.push("Unclassified use");
        if (issues.length > 0) {
          checks.set(room.id, RoomCheck(issues.join(" · "), proposal));
          count++;
        }
      }
    }
  }

  public function apply(plan:Plan):Result<Plan, String> {
    if (plan != base) return Err("Building changed. Preview the numbers again.");
    if (changes.length == 0) return Err("No missing numbers to assign");
    var doc = plan.binding.document;
    for (id in changes) {
      final block = doc.byId(id);
      final item = checks.get(id);
      if (block == null || item == null) return Err("Missing room #" + id);
      doc = switch doc.setField(block, "number", Json.print(Text(item.proposal))) {
        case Ok(next): next;
        case Err(problem): return Err(problem.message);
      }
    }
    final result = try plan.reload(doc.source);
    // A reference can change another room's number without changing its source.
    for (level in base.levels) {
      for (room in level.spaces) {
        final item = checks.get(room.id);
        final expected = item != null && item.proposal != "" ? item.proposal : base.roomNumber(room.id);
        if (result.roomNumber(room.id) != expected)
          return Err("Numbering would change a dependent number on #" + room.id + ". Review the expression in HXON.");
      }
    }
    return Ok(result);
  }
}
