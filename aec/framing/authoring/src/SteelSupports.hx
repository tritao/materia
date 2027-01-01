package materia.framing.authoring;

import materia.arch.AssemblyEdit;
import materia.arch.Authoring;
import materia.arch.Plan;
import materia.framing.BaseAnchor;
import materia.framing.ResolvedFraming;
import materia.framing.ResolvedFraming.ResolvedWallFraming;
import std.document.StructureEdit;
import std.json.Json;

struct SupportReview {
  public final wall:String;
  public final reason:String;
  public final diagnostic:Null<materia.framing.RimDiagnostic> = null;
}

/** Base attachments are wall options. They are never inherited from a system. */
class SteelSupports {

  public final proposed:Map<String, String> = [];
  public final reviews:Array<SupportReview> = [];
  public final selected:Map<String, String> = [];
  public final seats:Array<String> = [];
  public final floors:Array<String> = [];
  public final roofs:Array<String> = [];
  public final supportedWalls:Array<String> = [];

  public function new() {}

  /** Find aligned elements under a floor for review. Alignment alone cannot
      create a verified connection or a route to the foundation. */
  static function below(frame:ResolvedFraming, run:ResolvedWallFraming):String {
    final level = run.storey;
    final w = run.wall;
    function overlaps(x:Float, y:Float, right:Float, top:Float):Bool
      return x < w.right() && right > w.left() && y < w.top() && top > w.bottom();
    final ids:Array<String>= [];
    for (lower in frame.building.storeys) {
      if (lower.elevation + lower.height == level.elevation) {
        for (peer in lower.walls) {
          if (overlaps(peer.left(), peer.bottom(), peer.right(), peer.top()))
            ids.push("wall #" + peer.id);
        }
      }
    }
    for (beam in frame.building.beams) {
      if (frame.building.storeys.exists(l -> l.id == beam.spec.level && l.elevation + l.height == level.elevation)
        && overlaps(beam.left, beam.south, beam.left + beam.sizeX(), beam.south + beam.sizeY())) {
        ids.push("beam #" + beam.spec.id);
      }
    }
    return ids.length == 0 ? "" : ". Check connection above " + ids.join(", ");
  }

  public function stage(plan:Plan):Result<Plan, String> {
    final frame = ResolvedFraming(plan.building);
    final reserved = frame.anchors.copy();
    final inserts:Array<StructureEdit>= [];
    final fresh = Authoring.allocator(plan);
    final root = plan.binding.document.roots[0];
    final fields:Array<{key:String, mode:String}>= [];
    for (run in frame.walls) {
      final w = run.wall;
      if (!selected.exists(w.id) || w.steelBase != "none") continue;
      final block = plan.wallBlock(w.id);
      if (block?.field("steelBase") != null) {
        reviews.push(SupportReview(w.id, "Explicit base setting retained"));
        continue;
      }
      switch BaseAnchor.suggest(frame, run, reserved) {
        case Err(reason): reviews.push(SupportReview(w.id, reason + below(frame, run)));
        case Ok(mode):
          final key = block?.id ?? fresh();
          if (key == null) return Err('Missing wall definition for #${w.id}');
          if (block == null) inserts.push(Insert(root, AssemblyEdit.boundaryText(w, key, "")));
          fields.push({key: key, mode: mode});
          proposed.set(w.id, mode);
      }
    }
    if (fields.length == 0) return seatFloors(plan, frame);
    var doc = inserts.length == 0 ? plan.binding.document : (try plan.binding.restructure(inserts)).document;
    for (item in fields) {
      final block = doc.byId(item.key);
      if (block == null || block.field("steelBase") != null) return Err('Check base setting for #${item.key}');
      doc = switch doc.setField(block, "steelBase", Json.print(Text(item.mode))) {
        case Ok(next): next;
        case Err(error): return Err(error.message);
      };
    }
    final staged = try FramingPipeline.load(doc.source, plan.extensions);
    if (frame.floors.length == 0) return Ok(staged);
    return seatFloors(staged, ResolvedFraming(staged.building));
  }

  /** Only propose a complete pair. The regular frameFixing resolver checks
      actual top tracks, both flange schedules and every fastener station.
      A rejected trial leaves the floor and all schedules untouched. */
  internal function seatFloors(plan:Plan, frame:ResolvedFraming, floorLevel:String = "",
      onlyPanel:String = ""):Result<Plan, String> {
    var current = plan;
    final fresh = Authoring.allocator(plan);
    for (run in frame.floors) {
      final level = run.storey;
      final p = run.panel;
      if (onlyPanel != "" && onlyPanel != p.id) continue;
      if (p.ceiling != null || p.floorFoundation != 0 || p.latticePattern != ""
        || !frame.building.storeys.exists(l -> l.elevation < level.elevation)) {
        continue;
      }
      final attached = frame.anchors.filter(a -> a.supportId == p.id && selected.exists(a.run.wall.id));
      final proposedFloor = floorLevel != "";
      if (proposedFloor ? level.id != floorLevel : attached.length == 0 || floors.contains(p.id)) continue;
      final edits:Array<StructureEdit> = [];
      final ids:Array<String> = [];
      final block = current.binding.document.byId(level.id) ?? throw Exception("Missing floor level");
      var problem = "";
      var failed = false;
      for (rim in ["start", "end"]) {
        if (level.frameFixings.exists(f -> f.frame == p.id && f.rim == rim)) continue;
        final targets = materia.framing.RimLayout.supports(frame, run, rim, proposedFloor ? null : selected);
        final diagnostic = materia.framing.RimDiagnostic.inspect(frame, run, rim, targets);
        if (diagnostic != null) {
          reviews.push(SupportReview(proposedFloor ? p.id : attached[0].run.wall.id,
            'Floor #${p.id}: ' + diagnostic.issue.reason, diagnostic));
          failed = true;
          continue;
        }
        for (support in targets) {
          final target = support.target;
          final mode = support.mode;
          final id = fresh();
          ids.push(id);
          edits.push(Insert(block,
            'frameFixing "Floor $rim" #$id { frame = "${p.id}" rim = "$rim" target = "$target" mode = "$mode" }'));
        }
      }
      if (!failed && edits.length > 0) {
        switch current.binding.restructure(edits) {
          case Err(reason): return Err(reason);
          case Ok(binding):
            switch FramingPipeline.resolve(binding, extensions: current.extensions) {
              case Err(reason): problem = reason;
              case Ok(next):
                current = next;
                for (id in ids) seats.push(id);
                for (a in attached) {
                  if (!supportedWalls.contains(a.run.wall.id)) supportedWalls.push(a.run.wall.id);
                }
            }
        }
      }
      if (problem != "") {
        reviews.push(SupportReview(proposedFloor ? p.id : attached[0].run.wall.id,
          'Floor #${p.id}: $problem'));
      }
    }
    return Ok(current);
  }
}
