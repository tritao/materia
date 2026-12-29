package materia.framing;

import materia.bim.core.Building;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;
import std.text.StringBuilder;

private typedef AnchorProbe = {
  final id:String;
  final track:String;
  final x:Float;
  final y:Float;
  final gauge:Float;
  final mode:String;
}

/** World X/Y at the wall datum. Both mating bores originate on this plane. */
struct BaseAnchor {
  public final id:String;
  public final run:ResolvedWallFraming;
  public final track:String;
  public final supportId:String;
  public final target:String;
  public final x:Float;
  public final y:Float;
  public final upper:Float;
  public final lower:Float;

  public static inline final edge = 60.0;
  public static inline final minimumDepth = 110.0;
  public static inline final embed = 80.0;
  public static inline final drillDepth = 90.0;
  public static inline final bit = 12.0;
  public static inline final shaft = 10.0;

  public function concrete():Bool return target == "concrete";
  public function diameter():Float return concrete() ? shaft : ConnectionPattern.diameter;
  public function grip():Float return upper + lower;
  public function key():String return "base/" + run.wall.steelBase + "/" + upper + "/" + lower;
  public function description():String return concrete() ? "Foundation anchor 10 mm embed 80 mm"
    : "Floor rivet 4.8 mm grip " + grip().roundTo(4) + " mm";

  public static function report(anchors:Array<BaseAnchor>, ?floors:Array<ResolvedFraming.ResolvedFloorFraming>,
      ?bearings:Array<FrameBearing>):String {
    final csv = StringBuilder();
    csv.append("fastener,storey,wall,track,panel,support,mode,x_mm,y_mm,z_mm,diameter_mm,hole_mm,drill_depth_mm,grip_mm\n");
    for (a in anchors) {
      final wall = a.run.wall;
      csv.append([for (s in [a.id, a.run.storey.id, wall.id, a.track, a.supportId, a.target, wall.steelBase])
        SteelFraming.quote(s)].join(","));
      csv.append("," + [
        a.x,
        a.y,
        a.run.storey.elevation,
        a.diameter(),
        a.concrete() ? bit : ConnectionPattern.hole,
        a.concrete() ? drillDepth : a.lower,
        a.grip()
      ].join(",") + "\n");
    }
    if (floors != null) {
      for (floor in floors) {
        for (a in floor.foundations) {
          final p = floor.panel;
          csv.append([for (s in [a.id, floor.storey.id, p.id, a.member, p.id, "concrete", "floor-foundation"])
            SteelFraming.quote(s)].join(","));
          csv.append("," + [
            p.part.x + a.x,
            p.part.y + a.y,
            floor.storey.elevation - p.thickness,
            shaft,
            bit,
            drillDepth,
            a.grip()
          ].join(",") + "\n");
        }
      }
    }
    if (floors != null && bearings != null) {
      for (a in bearings) {
        final run = floors.find(f -> f.panel.id == a.spec.frame) ?? throw Exception("Missing supported bay");
        csv.append([for (s in [
          a.id,
          run.storey.id,
          a.spec.frame,
          "rim/" + a.spec.rim,
          a.spec.target,
          a.member,
          a.spec.mode
        ])
          SteelFraming.quote(s)].join(","));
        csv.append("," + [a.x, a.y, a.z, a.diameter(), a.bit(), a.beam() ? drillDepth : a.other,
          a.grip()].join(",") + "\n");
      }
    }
    return csv.toString();
  }

  public static function present(building:Building):Bool
    return building.storeys.exists(l -> l.walls.exists(w -> w.steelBase != "none"));

  public static function resolve(result:ResolvedFraming):Void {
    for (level in result.building.storeys) {
      for (wall in level.walls) {
        if (wall.steelBase != "none") {
          _ = SteelFraming.preset(wall);
          final foundation = wall.steelBase != "floor";
          final direct = result.foundationSupport;
          if (foundation && wall.steelBase != "foundation" && (direct == null || direct.mode != wall.steelBase
            || direct.level != level.id || direct.top != level.elevation)) {
            throw Exception('Missing direct ${wall.steelBase} support at wall #${wall.id}');
          }
          if (foundation && result.building.storeys.exists(s -> s.elevation < level.elevation))
            throw Exception('Foundation anchors require the lowest storey on #${wall.id}');
          final run = result.walls.find(r -> r.wall.id == wall.id) ?? throw Exception("Missing base track");
          if (layout(result, run, wall.steelBase, result.anchors, true) is Err(problem)) {
            throw Exception(problem);
          }
        }
      }
    }
  }

  /** Probe complete rows without drilling either schedule. Reserve positions
      only when every bottom track has support. Never infer concrete upstairs. */
  public static function suggest(result:ResolvedFraming, run:ResolvedWallFraming,
      reserved:Array<BaseAnchor>):Result<String, String> {
    final level = run.storey;
    final lowest = !result.building.storeys.exists(l -> l.elevation < level.elevation);
    final modes:Array<String>= [];
    final direct = result.foundationSupport;
    if (lowest && direct != null && direct.level == level.id && direct.top == level.elevation) modes.push(direct.mode);
    if (level.slabs.exists(p -> p.floorProfile != "")) modes.push("floor");
    if (lowest && level.slabs.exists(p -> p.floorProfile == "" && p.assembly == null && p.thickness >= minimumDepth))
      modes.push("foundation");
    var reason = lowest ? "No steel floor or sufficiently deep plain slab" : "No steel floor at this storey";
    if (lowest && direct != null && direct.top != level.elevation)
      reason = 'The ${direct.mode} is ${level.elevation-direct.top} mm below the track. Check the intervening floor.';
    for (mode in modes) {
      final trial = reserved.copy();
      switch layout(result, run, mode, trial, false) {
        case Ok(_):
          for (i in reserved.length...trial.length) reserved.push(trial[i]);
          return Ok(mode);
        case Err(problem):
          reason = problem;
          if (direct != null && direct.level == level.id && direct.top < level.elevation)
            reason += ' The ${direct.mode} is ${level.elevation-direct.top} mm below the track.';
      }
    }
    return Err(reason);
  }

  static function layout(result:ResolvedFraming, run:ResolvedWallFraming, mode:String, reserved:Array<BaseAnchor>,
      apply:Bool):Result<Void, String> {
    final level = run.storey;
    final wall = run.wall;
    final system = SteelFraming.preset(wall);
    final foundation = mode != "floor";
    final drills:Array<{entry:MemberSchedule, op:MachiningOperation}>= [];
    final tracks = run.schedule.filter(e -> e.member.role == "bottom-track");
    if (tracks.length == 0) return Err('No bottom track on #${wall.id}');
    for (entry in tracks) {
      final m = entry.member;
      final slots = Math.max(2, Math.ceil(m.length / 600));
      final span = m.length / slots;
      for (i in 0...slots.toInt()) {
        final id = wall.id + "/base/" + m.component.id + "/" + (i + 1);
        var found = false;
        for (k in 0...Math.ceil(span / 5)) {
          final offset = Math.ceil(k / 2) * 5 * (k % 2 == 0 ? 1 : -1);
          final station = (i + 0.5) * span + offset;
          if (Math.abs(offset) > span / 2 - 35) continue;
          final along = m.component.along + station;
          if (run.schedule.exists(e -> e.member.role == "stud" && e.member.component.base < system.flange
            && along > e.member.component.along - 15
            && along < e.member.component.along + e.member.component.width + 15)) {
            continue;
          }
          if (entry.operations.exists(op -> op.kind == ServiceHole
            && Math.abs(op.station - station) < (op.diameter ?? 0) / 2 + 15)) {
            continue;
          }
          for (cross in [0, 20, -20]) {
            final x = wall.vertical ? wall.x - cross : wall.left() + along;
            final y = wall.vertical ? wall.bottom() + along : wall.y + cross;
            if (reserved.exists(a -> a.run.storey.id == level.id && Math.abs(x - a.x) < 35 && Math.abs(y - a.y) < 35))
              continue;
            final support = locate(result, run, {
              id: id,
              track: m.component.id,
              x: x,
              y: y,
              gauge: system.thickness,
              mode: mode
            }, drills);
            if (support == null) continue;
            drills.push({
              entry: entry,
              op: MachiningOperation(ConnectionHole, station,
                diameter: foundation ? bit : ConnectionPattern.hole,
                bore: Bore(id, cross, -m.component.height / 2, 0, 1))
            });
            reserved.push(support);
            found = true;
            break;
          }
          if (found) break;
        }
        if (!found) return Err('No clear ${mode} support for $id. Check panel edges, depth, studs and openings.');
      }
    }
    if (apply) {
      for (d in drills) d.entry.operations.push(d.op);
    }
    return Ok();
  }

  static function locate(result:ResolvedFraming, run:ResolvedWallFraming, probe:AnchorProbe,
      drills:Array<{entry:MemberSchedule, op:MachiningOperation}>):Null<BaseAnchor> {
    final id = probe.id;
    final track = probe.track;
    final x = probe.x;
    final y = probe.y;
    final gauge = probe.gauge;
    final mode = probe.mode;
    if (mode == "strip" || mode == "raft") {
      final support = result.foundationSupport;
      if (support == null || support.mode != mode || support.level != run.storey.id
        || support.top != run.storey.elevation
        || !support.covers(x, y)) {
        return null;
      }
      return BaseAnchor(id, run, track, support.id, "concrete", x, y, gauge, embed);
    }
    final foundation = mode == "foundation";
    for (panel in run.storey.slabs) {
      final p = panel.part;
      final u = panel.localX(x - p.x, y - p.y), v = panel.localY(x - p.x, y - p.y);
      final margin = foundation ? edge : 10;
      if (u < margin || v < margin || u > panel.across() - margin || v > panel.span() - margin) continue;
      if (panel.pockets.exists(c -> x - p.x >= c.x - margin && x - p.x <= c.x + c.width + margin
        && y - p.y >= c.y - margin && y - p.y <= c.y + c.depth + margin)) {
        continue;
      }
      if (foundation) {
        if (panel.floorProfile == "" && panel.assembly == null && panel.thickness >= minimumDepth)
          return BaseAnchor(id, run, track, panel.id, "concrete", x, y, gauge, embed);
        continue;
      }
      final floor = result.floors.find(f -> f.panel.id == panel.id);
      if (floor == null) continue;
      for (entry in floor.schedule) {
        final m = entry.member, item = m.component;
        final joist = m.role == "joist", lattice = m.lattice;
        if (!joist && m.role != "rim-track" && !(lattice && m.role == "top-track")) continue;
        final station = joist ? v - item.base : u - item.along;
        final transverse = if (joist) u - m.centerX() else v - (if (lattice) item.offset else m.centerZ());
        if (Math.abs(transverse) > (if (lattice) item.depth else if (joist) item.width else item.height) / 2 - 12)
          continue;
        final end = joist ? 60 : 15;
        if (station < end || station > m.length - end) continue;
        if (lattice && floor.schedule.exists(e -> e.member.panel == m.panel && e.member.role == "stud"
          && Math.abs(u - e.member.centerX()) < 65)) {
          continue;
        }
        if (m.role == "rim-track" && floor.schedule.exists(e -> e.member.role == "joist"
          && Math.abs(u - e.member.centerX()) < 35)) {
          continue;
        }
        final section = item.section ?? throw Exception("Missing floor steel section");
        drills.push({
          entry: entry,
          op: MachiningOperation(ConnectionHole, station, diameter: ConnectionPattern.hole,
            bore: Bore(id, transverse, (lattice ? item.height : item.depth) / 2, 0, 1))
        });
        return BaseAnchor(id, run, track, panel.id, item.id, x, y, gauge, section.thickness);
      }
    }
    return null;
  }
}
