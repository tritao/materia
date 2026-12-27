package framingkit.authoring;

import archkit.Plan;
import bimkit.core.Wall;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import framingkit.WallClash;
import framingkit.WallClash.JunctionPart;

typedef JunctionCheck = (ResolvedFraming, Map<String, String>) -> Array<WallClash>;

struct SteelRules {
  /** Empty system IDs mean leave this category alone. Empty level means all storeys. */
  public final exterior:String;
  public final interior:String;
  public final bearing:String;
  public final level:String = "";
  public final includeFramed:Bool = false;
  public final autoBase:Bool = false;
  public final floorProfile:String = "";
  public final joistAxis:String = "auto";
  public final joistSpacing:Int = 300;
  public final replaceFloors:Bool = false;
  public final roofPattern:String = "";
  public final cassetteSpacing:Int = 600;
  public final rimPanel:String = "";

  public function same(other:SteelRules):Bool return exterior == other.exterior && interior == other.interior
    && bearing == other.bearing && level == other.level && includeFramed == other.includeFramed
    && autoBase == other.autoBase && floorProfile == other.floorProfile && joistAxis == other.joistAxis
    && joistSpacing == other.joistSpacing && replaceFloors == other.replaceFloors
    && roofPattern == other.roofPattern && cassetteSpacing == other.cassetteSpacing && rimPanel == other.rimPanel;

  public function system(w:Wall):String return switch SteelLayout.category(w) {
    case "Bearing": bearing;
    case "Exterior": exterior;
    default: interior;
  }
}

/** A read-only proposal based on one plan revision. Quantities describe the
    proposed walls, floors and roofs, while the connection audit covers the complete building. */
class SteelLayout {

  public final base:Plan;
  public final candidate:Plan;
  public final rules:SteelRules;
  public final frame:ResolvedFraming;
  public final audit:ConnectionAudit;
  public final changed:Map<String, String>;
  public final skipped:Int;
  public final supports:SteelSupports;
  public final anchors:Array<framingkit.BaseAnchor>;
  public final bearings:Array<framingkit.FrameBearing>;
  public final members:Int;
  public final cuts:Map<String, Float> = [];
  public final finishes:Map<String, Float> = [];
  public final walls:Array<String> = [];
  public private(set) var clashes:Array<WallClash>= [];
  public private(set) var adjustments:Array<String>= [];

  public static function category(w:Wall):String {
    if (w.bearing == "yes") return "Bearing";
    return w.independent() || w.neighbor != "" ? "Interior" : "Exterior";
  }

  public static function preview(plan:Plan, rules:SteelRules, ?check:JunctionCheck):Result<SteelLayout, String>
    return build(plan, rules, check, null);

  static function build(plan:Plan, rules:SteelRules, check:Null<JunctionCheck>,
      alternative:Null<SteelRules>):Result<SteelLayout, String> {
    if (rules.rimPanel != "" && alternative == null) {
      final supports = new SteelSupports();
      final frame = new ResolvedFraming(plan.building);
      final panel = frame.floors.find(f -> f.panel.id == rules.rimPanel && f.panel.ceiling == null);
      if (panel == null || !rules.autoBase) return Err("Select an existing floor to connect.");
      final connected = try supports.seatFloors(plan, frame, panel.storey.id, rules.rimPanel);
      if (supports.reviews.length == 0 && supports.seats.length == 0) return Err("No eligible missing rim fixings.");
      final result = new SteelLayout(plan, connected, rules, [], 0, supports);
      return Ok(check == null ? result : result.resolve(check));
    }
    final systems = SteelTemplates.list(plan);
    for (id in [rules.exterior, rules.interior, rules.bearing]) {
      if (id != "" && !systems.exists(s -> s.id == id)) return Err('Missing framing system #$id');
    }
    if (rules.level != "" && !plan.levels.exists(l -> l.id == rules.level)) return Err("Choose a current storey");
    final changes = new Map<String, String>();
    final supports = new SteelSupports();
    var skipped = 0;
    for (level in plan.levels) {
      if (rules.level == "" || level.id == rules.level) {
        for (w in level.walls) {
          final id = rules.system(w);
          if (id == ""
            || (!rules.includeFramed && w.assembly.wallContribution == SteelFraming.ID)) {
            skipped++;
            continue;
          }
          if (rules.autoBase) supports.selected.set(w.id, id);
          if (w.assembly.id == id) skipped++;
          else changes.set(w.id, id);
        }
      }
    }
    final remap = changes.iterator().hasNext();
    if (alternative == null && !remap && !supports.selected.iterator().hasNext() && rules.floorProfile == ""
      && rules.roofPattern == "") {
      return Err("No walls would change. Check scope, systems and existing framing.");
    }
    final framed = remap ? (try SteelTemplates.assign(plan, changes, false)) : plan;
    try {
      final deck = if (rules.floorProfile != "") try SteelFloorLayout.stage(framed, rules, supports, alternative)
        else if (alternative != null) try SteelFloorLayout.stage(framed, alternative, supports)
        else framed;
      final supported = rules.autoBase ? (try supports.stage(deck)) : deck;
      final candidate = rules.roofPattern == "" ? supported : (try SteelRoofLayout.stage(supported, rules, supports));
      final affected = supports.supportedWalls.concat([for (id in supports.proposed.keys()) id]);
      for (id in affected) {
        if (!changes.exists(id)) {
          changes.set(id, supports.selected.get(id) ?? throw new Exception("Missing system"));
          skipped--;
        }
      }
      if (!changes.iterator().hasNext() && supports.floors.length == 0 && supports.roofs.length == 0
        && supports.reviews.length == 0) {
        return Err("No framing changes in scope. Check storey and available hosts.");
      }
      final result = new SteelLayout(plan, candidate, rules, changes, skipped, supports);
      for (id in changes.keys()) {
        if (!result.walls.contains(id)) return Err('Missing generated framing for #$id');
      }
      return Ok(check == null ? result : result.resolve(check));
    } catch (e:Exception) return Err(e.message);
  }

  function new(base:Plan, candidate:Plan, rules:SteelRules, changed:Map<String, String>, skipped:Int,
      supports:SteelSupports) {
    this.base = base;
    this.candidate = candidate;
    this.rules = rules;
    this.changed = changed;
    this.skipped = skipped;
    frame = new ResolvedFraming(candidate.building);
    this.supports = supports;
    bearings = frame.bearings.filter(b -> supports.seats.contains(b.spec.id));
    anchors = frame.anchors.filter(a -> supports.proposed.exists(a.run.wall.id));
    for (id in supports.proposed.keys()) {
      if (!anchors.exists(a -> a.run.wall.id == id))
        throw new Exception('Missing base attachments on #$id');
    }
    audit = new ConnectionAudit(frame);
    var count = 0;
    function include(schedule:Array<framingkit.FramingMachining.MemberSchedule>):Void {
      for (entry in schedule) {
        final m = entry.member;
        count++;
        cuts.set(m.profile, (cuts.get(m.profile) ?? 0.0) + m.length);
      }
    }
    for (run in frame.walls) {
      if (changed.exists(run.wall.id)) {
        walls.push(run.wall.id);
        include(run.schedule);
        for (piece in run.sheathing)
          finishes.set(piece.material, (finishes.get(piece.material) ?? 0.0) + piece.area());
      }
    }
    for (run in frame.floors) {
      if (supports.floors.contains(run.panel.id)) include(run.schedule);
    }
    for (unit in frame.cassettes) {
      if (supports.roofs.contains(unit.roof.spec.id)) include(unit.schedule);
    }
    members = count;
  }

  /** Run only with a geometry provider. Each accepted step removes at least one
      pair, preserves verified connections and never modifies a skipped wall. */
  function resolve(check:JunctionCheck):SteelLayout {
    var current = this;
    current.clashes = check(frame, changed);
    while (current.clashes.length > 0) {
      final next = current.improve(check);
      if (next == null) break;
      current = next;
    }
    return current;
  }

  function improve(check:JunctionCheck):Null<SteelLayout> {
    final parts:Array<JunctionPart>= [];
    for (hit in clashes) {
      for (part in [hit.a, hit.b]) {
        if (changed.exists(part.host)) parts.push(part);
      }
    }
    final tried:Map<String, Bool>= [];
    function trial(edit:Result<Plan, String>, note:String):Null<SteelLayout> {
      final plan = switch edit {
        case Ok(plan): plan;
        case Err(_): return null;
      };
      final next = try {
        new SteelLayout(base, plan, rules, changed, skipped, supports);
      } catch (_:Exception) {
        return null;
      };
      if (next.audit.errors > audit.errors || next.audit.reviews > audit.reviews
        || next.audit.verifiedPins < audit.verifiedPins) {
        return null;
      }
      for (id in supports.roofs) {
        if (SteelRoofLayout.check(id, next.frame, next.audit) != null) return null;
      }
      for (run in frame.walls) {
        final updated = next.frame.walls.find(r -> r.wall.id == run.wall.id);
        if (updated == null) return null;
        final pins = [for (p in updated.rivets) p.id => true];
        for (pin in run.rivets) {
          if (!pins.exists(pin.id)) return null;
        }
      }
      next.clashes = check(next.frame, changed);
      if (next.clashes.length >= clashes.length
        || next.clashes.exists(hit -> !clashes.exists(old -> old.key() == hit.key()))) {
        return null;
      }
      next.adjustments = adjustments.concat([note]);
      return next;
    }
    for (part in parts) {
      final id = part.host;
      if (!part.pin.startsWith(id + "/fastener/flange/") || tried.exists(id)) continue;
      tried.set(id, true);
      final block = candidate.wallBlock(id);
      if (block == null || block.field("steelFlangeSide") != null) continue;
      final run = frame.walls.find(r -> r.wall.id == id);
      if (run == null) continue;
      final side = run.wall.fastening?.flangeSide == "positive" ? "negative" : "positive";
      switch candidate.binding.document.setField(block, "steelFlangeSide", '"' + side + '"') {
        case Err(_): continue;
        case Ok(doc):
          final next = trial(FramingPipeline.load(doc.source), '#$id flange side → $side');
          if (next != null) return next;
      }
    }
    // Move only full-height intermediate studs with slack between both neighbours.
    for (part in parts) {
      final id = part.host, key = id + "/" + part.member;
      if (tried.exists(key)) continue;
      tried.set(key, true);
      final run = frame.walls.find(r -> r.wall.id == id);
      if (run == null || run.wall.studOverrides.exists(o -> o.member == part.member)) continue;
      final entry = run.schedule.find(e -> e.member.component.id == part.member);
      if (entry == null || entry.member.role != "stud" || entry.member.bayEnd == "") continue;
      final m = entry.member, start = m.component.along, w = run.wall;
      var left = Math.NEGATIVE_INFINITY, right = Math.POSITIVE_INFINITY;
      for (other in run.schedule) {
        final n = other.member;
        if (n.role != "stud" || n.panel != m.panel || n.component.height < m.component.height - 0.01) continue;
        final x = n.component.along;
        if (x < start) left = Math.max(left, x);
        if (x > start) right = Math.min(right, x);
      }
      if (!Math.isFinite(left) || !Math.isFinite(right)) continue;
      for (step in [10, -10, 25, -25, 50, -50]) {
        final along = Math.round(start + w.startTrim + step);
        final x = along - w.startTrim;
        if (x <= left || x >= right || right - x > w.studSpacing || x - left > w.studSpacing) continue;
        final next = trial(SteelEdit.move(candidate, id, part.member, m.bayEnd, along), '$key → $along mm');
        if (next != null) return next;
      }
    }
    return null;
  }

  /** Rebuild from the original revision. Only the affected storey's deck settings
      may change. The original proposal remains available for comparison. */
  public function repair(issue:framingkit.RimDiagnostic, axis:String, spacing:Int,
      ?check:JunctionCheck):Result<SteelLayout, String> {
    if (!supports.reviews.exists(r -> r.diagnostic == issue)) return Err("Select a current rim review.");
    final run = frame.floors.find(f -> f.panel.id == issue.panel && f.storey.id == issue.level);
    if (run == null || !rules.autoBase) return Err("Preview the deck with automatic anchors enabled.");
    final p = run.panel;
    if ((switch axis {
      case "x" | "y": false;
      default: true;
    }) || spacing > p.joistSpacing || spacing < 1
      || (axis == (p.turned ? "x" : "y")
      && spacing == p.joistSpacing)) {
      return Err("Choose a different direction or closer spacing.");
    }
    if (rules.floorProfile != ""
      && !supports.floors.contains(p.id)) {
      return Err("Existing floor retained by the current rules.");
    }
    final option = rules.with(level: issue.level, floorProfile: p.floorProfile, joistAxis: axis, joistSpacing: spacing,
      replaceFloors: true);
    final next = try build(base, rules, check, option);
    if (!next.supports.floors.contains(p.id))
      return Err("Cannot replace this floor. Check authored connections and formulas.");
    for (f in next.frame.floors) {
      if (f.storey.id == issue.level && f.panel.ceiling == null) {
        for (rim in ["start", "end"]) {
          if (!next.frame.bearings.exists(a -> a.spec.frame == f.panel.id && a.spec.rim == rim)) {
            final reason = next.supports.reviews.find(r -> r.diagnostic?.panel == f.panel.id);
            return Err(reason?.reason ?? "Both rims must be connected on every bay.");
          }
        }
      }
    }
    if (next.clashes.length > 0 || next.audit.errors > 0 || next.audit.reviews > audit.reviews)
      return Err("Alternative introduces a clash, connection error or additional audit reviews.");
    for (id in supports.roofs) {
      if (!next.supports.roofs.contains(id))
        return Err("Alternative loses a roof connection.");
    }
    for (id in supports.floors) {
      if (!next.supports.floors.contains(id)) return Err("Alternative loses a floor bay.");
    }
    for (a in frame.anchors) {
      if (!next.frame.anchors.exists(b -> b.run.wall.id == a.run.wall.id && b.track == a.track))
        return Err("Alternative loses a wall attachment.");
    }
    for (wallRun in frame.walls) {
      for (entry in wallRun.schedule) {
        final key = wallRun.wall.id + "/" + entry.member.component.id;
        if (audit.steps(key).length > 0
          && next.audit.steps(key).length == 0) {
          return Err('Alternative loses the foundation route for $key.');
        }
      }
    }
    return Ok(next);
  }

  public function accept(current:Plan, selection:SteelRules):Result<Plan, String> {
    if (current != base || !selection.same(rules)) return Err("The plan or framing rules changed. Preview again.");
    if (walls.length == 0 && supports.seats.length == 0 && supports.floors.length == 0
      && supports.roofs.length == 0) {
      return Err("No framing changes to apply.");
    }
    if (clashes.length > 0) return Err("Resolve the wall junction clashes before applying the layout.");
    if (audit.errors > 0) return Err("Resolve the connection errors before applying the layout.");
    return Ok(candidate);
  }
}
