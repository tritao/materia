package materia.framing.authoring;

import materia.arch.Plan;
import materia.framing.ResolvedFraming;
import materia.framing.SteelPreset;
import materia.framing.authoring.SteelLayout.SteelRules;
import materia.framing.authoring.SteelSupports.SupportReview;
import std.json.Json;

private typedef FloorTrial = {
  plan:Plan, supports:SteelSupports, bays:Array<String>, seated:Int, span:Int
}

/** Each upper level has a single profile and direction. Resolve complete
    trial models so cuts, beam elevations and actual fixing rows count. */
class SteelFloorLayout {

  public static function stage(plan:Plan, rules:SteelRules, supports:SteelSupports,
      ?alternative:SteelRules):Result<Plan, String> {
    final profile = SteelPreset.floors().find(s -> s.profile == rules.floorProfile);
    if (profile == null || rules.joistSpacing < 2 * profile.flange || (switch rules.joistAxis {
      case "auto" | "x" | "y": false;
      default: true;
    })) {
      return Err("Check floor profile, joist spacing and span direction.");
    }
    var current = plan;
    for (level in plan.levels) {
      final id = level.id;
      if ((rules.level != "" && rules.level != id) || !plan.levels.exists(l -> l.elevation < level.elevation)) continue;
      if (level.spaces.length == 0) {
        supports.reviews.push(SupportReview(id, "No upper space for a floor"));
        continue;
      }
      final existing = level.slabs.exists(p -> p.ceiling == null);
      if ((existing && !rules.replaceFloors) || level.polygons.length > 0
        || level.slabs.exists(p -> p.assembly != null || p.latticePattern != "" || p.floorFoundation > 0)
        || level.frameFixings.exists(f -> f.mode != "hanger")) {
        supports.reviews.push(SupportReview(id, "Existing or unsupported floor retained"));
        continue;
      }
      var best:Null<FloorTrial> = null;
      var reason = "";
      final options = alternative != null && alternative.level == id ? alternative : rules;
      for (axis in (options.joistAxis == "auto" ? ["y", "x"] : [options.joistAxis])) {
        final candidate = try {
          trial(current, id, axis, options);
        } catch (e:Exception) {
          reason = e.message;
          continue;
        };
        switch candidate {
          case Err(problem): reason = problem;
          case Ok(next):
            if (best == null || better(next, best)) best = next;
        }
      }
      if (best == null) {
        supports.reviews.push(SupportReview(id, reason));
        continue;
      }
      current = best.plan;
      for (bay in best.bays) supports.floors.push(bay);
      if (rules.autoBase) {
        for (seat in best.supports.seats) supports.seats.push(seat);
        for (issue in best.supports.reviews) supports.reviews.push(issue);
      }
    }
    return Ok(current);
  }

  static function better(a:FloorTrial, b:FloorTrial):Bool {
    final coverage = a.seated * b.bays.length - b.seated * a.bays.length;
    return coverage != 0 ? coverage > 0 : a.span < b.span;
  }

  static function trial(plan:Plan, id:String, axis:String, rules:SteelRules):Result<FloorTrial, String> {
    var doc = plan.binding.document;
    final fields = [
      {name: "floorProfile", value: Json.print(Text(rules.floorProfile))},
      {name: "joistAxis", value: Json.print(Text(axis))},
      {name: "joistSpacing", value: rules.joistSpacing + "mm"}
    ];
    if (doc.byId(id)?.field("slab") != null) fields.push({name: "slab", value: "0mm"});
    for (item in fields) {
      final block = doc.byId(id) ?? throw Exception("Missing floor level");
      final field = block.field(item.name);
      if (field != null) {
        switch field.expression {
          case Text(_), Decimal(_, _):
          default: return Err('Preserve formula for ${item.name} on #$id');
        }
      }
      doc = switch doc.setField(block, item.name, item.value) {
        case Ok(next): next;
        case Err(problem): return Err(problem.message);
      };
    }
    final staged = try FramingPipeline.load(doc.source, plan.extensions);
    final frame = ResolvedFraming(staged.building);
    final bays:Array<String> = [];
    var span = 0;
    for (run in frame.floors) {
      if (run.storey.id == id && run.panel.ceiling == null) {
        bays.push(run.panel.id);
        span = span.max(run.panel.span());
      }
    }
    if (bays.length == 0) return Err("No frameable floor bays");
    final seats = SteelSupports();
    final connected = try seats.seatFloors(staged, frame, id);
    // Compare fully connected bays, independent of how many targets each rim crosses.
    final level = connected.levels.find(l -> l.id == id) ?? throw Exception("Missing floor level");
    final seated = bays.filter(bay -> level.frameFixings.exists(f -> f.frame == bay && f.rim == "start")
      && level.frameFixings.exists(f -> f.frame == bay && f.rim == "end"));
    return Ok({
      plan: rules.autoBase ? connected : staged,
      supports: seats,
      bays: bays,
      seated: seated.length,
      span: span
    });
  }
}
