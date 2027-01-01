package materia.framing.authoring;

import materia.arch.Plan;
import materia.framing.ConnectionAudit;
import materia.framing.LatticeJoist;
import materia.framing.ResolvedFraming;
import materia.framing.SteelPreset;
import materia.framing.authoring.SteelLayout.SteelRules;
import materia.framing.authoring.SteelSupports.SupportReview;

/** Only attach cassettes to authored roofs after wall and floor supports resolve. */
class SteelRoofLayout {

  public static function stage(plan:Plan, rules:SteelRules, supports:SteelSupports):Result<Plan, String> {
    if (!LatticeJoist.patterns().contains(rules.roofPattern)) return Err("Unknown roof lattice pattern");
    if (rules.cassetteSpacing < SteelPreset.DEFAULT.web) return Err("Insufficient roof joist spacing");
    var current = plan;
    for (roof in plan.building.roofs) {
      final s = roof.spec;
      if (rules.level != "" && s.level != rules.level) continue;
      final result = try {
        trial(current, s.id, rules);
      } catch (e:Exception) {
        Err(e.message);
      };
      switch result {
        case Err(reason): supports.reviews.push(SupportReview(s.id, reason));
        case Ok(next):
          supports.roofs.push(s.id);
          current = next;
      }
    }
    return Ok(current);
  }

  static function trial(plan:Plan, id:String, rules:SteelRules):Result<Plan, String> {
    var doc = plan.binding.document;
    for (item in [
      {name: "cassettePattern", value: '"${rules.roofPattern}"'},
      {name: "cassetteSpacing", value: rules.cassetteSpacing + "mm"}
    ]) {
      final block = doc.byId(id) ?? throw Exception("Missing roof");
      if (block.field(item.name) != null) return Err("Existing roof cassette settings retained");
      doc = switch doc.setField(block, item.name, item.value) {
        case Ok(next): next;
        case Err(problem): return Err(problem.message);
      };
    }
    final staged = try FramingPipeline.load(doc.source, plan.extensions);
    final frame = ResolvedFraming(staged.building);
    final problem = check(id, frame, ConnectionAudit(frame));
    return problem == null ? Ok(staged) : Err(problem);
  }

  public static function check(id:String, frame:ResolvedFraming, audit:ConnectionAudit):Null<String> {
    final units = frame.cassettes.filter(u -> u.roof.spec.id == id);
    if (units.length == 0 || units.length != units[0].roof.surface.faces.length) return "Incomplete roof framing";
    for (unit in units) {
      if (!unit.supported()) return "Both eaves need supporting steel walls";
      for (seat in unit.bearings) {
        if (seat.wall.bearing == "no") return 'Nonbearing wall #${seat.wall.id} at eave';
        // The ridge seam can connect both slopes to just one anchored wall.
        // Check the supporting tracks independently of the cassette routes.
        final run = frame.walls.find(r -> r.wall.id == seat.wall.id);
        if (run == null) return 'Missing support wall #${seat.wall.id}';
        for (entry in run.schedule) {
          if (entry.member.role == "top-track"
            && audit.steps(seat.wall.id + "/" + entry.member.component.id).length == 0) {
            return 'No verified foundation path below eave wall #${seat.wall.id}';
          }
        }
        if (seat.tieStations.length != seat.stations.length) return 'Incomplete uplift ties at #${seat.wall.id}';
      }
      for (entry in unit.schedule) {
        final key = unit.id + "/" + entry.member.component.id;
        if (audit.steps(key).length == 0) return 'No verified foundation path for $key';
      }
    }
    return null;
  }
}
