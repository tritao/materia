package materia.framing;

import materia.bim.core.Storey.FrameFixing;
import materia.framing.ConnectionPattern.Bore;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedFloorFraming;

/** World coordinates at the outside face of the supported rim flange. */
struct FrameBearing {
  public final id:String;
  public final spec:FrameFixing;
  public final member:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final gauge:Float;
  public final other:Float;
  public final drop:Float;

  public function beam():Bool return spec.mode == "concreteBeam" || spec.mode == "dowelledBeam";
  public function hanger():Bool return spec.mode == "hanger";
  public function bit():Float return beam() || hanger() ? BaseAnchor.bit : ConnectionPattern.hole;
  public function diameter():Float return beam() || hanger() ? BaseAnchor.shaft : ConnectionPattern.diameter;
  public function grip():Float return gauge + other + drop;
  public function key():String return 'bearing/${spec.mode}/$gauge/$other/$drop';
  public function description():String return if (beam()) "Beam anchor 10 mm embed 80 mm" else if (hanger())
    'Suspension rod 10 mm drop $drop mm' else 'Bearing rivet 4.8 mm grip ${grip()} mm';

  public static function stations(width:Float):Int return Math.ceil(width / RimLayout.pitch).max(2);
  public static function fixingId(spec:FrameFixing, index:Int):String
    return spec.frame + "/bearing/" + spec.id + "/" + (index + 1);

  public static function resolve(frame:ResolvedFraming):Void {
    for (level in frame.building.storeys) {
      for (spec in level.frameFixings) {
        final specs = level.frameFixings.filter(f -> f.frame == spec.frame && f.rim == spec.rim);
        if (specs[0].id != spec.id) continue;
        final run = frame.floors.find(f -> f.storey.id == level.id && f.panel.id == spec.frame)
          ?? throw Exception('Unknown horizontal frame on #${spec.id}');
        if (run.panel.floorFoundation != 0 || run.panel.latticePattern != "" || (switch spec.rim {
          case "start" | "end": false;
          default: true;
        })
          || specs.exists(f -> (switch f.mode {
          case "wall" | "concreteBeam" | "dowelledBeam" | "hanger": false;
          default: true;
        })
          || (run.panel.ceiling != null) != (f.mode == "hanger"))
          || (spec.mode == "hanger" && specs.length != 1)
          || frame.bearings.exists(a -> a.spec.frame == spec.frame && a.spec.rim == spec.rim)) {
          throw Exception('Invalid or duplicate rim fixing #${spec.id}');
        }
        final edge = run.schedule.find(e -> e.member.component.id == "rim/" + spec.rim)
          ?? throw Exception("Missing bearing rim");
        if (spec.mode != "hanger") {
          final row = RimLayout.plan(frame, run, specs);
          final gauge = edge.member.component.section?.thickness ?? throw Exception("Missing rim gauge");
          for (pt in row) {
            final fix = specs.find(f -> f.target == pt.target) ?? throw Exception("Missing rim target");
            final index = frame.bearingCounts.get(fix.id) ?? 0;
            final id = fixingId(fix, index);
            final rail = pt.rail;
            final a = FrameBearing(id, fix, rail?.member?.component?.id ?? "concrete",
              pt.x, pt.y, run.panel.base(level.elevation), gauge,
              rail == null ? BaseAnchor.embed : (rail.member.component.section?.thickness ?? 0), 0);
            if (rail != null) drill(rail, id, pt.station, pt.across, rail.member.component.height / 2, a.bit());
            drill(edge, id, pt.u, 0, -run.panel.thickness / 2, a.bit());
            frame.bearings.push(a);
            frame.bearingCounts.set(fix.id, index + 1);
          }
          continue;
        }
        final count = stations(edge.member.length);
        frame.bearingCounts.set(spec.id, count);
        final step = edge.member.length / count;
        for (i in 0...count) {
          final id = fixingId(spec, i);
          var found = false;
          for (k in 0...Math.ceil(step / 5)) {
            final shift = Math.ceil(k / 2) * 5 * (k % 2 == 0 ? 1 : -1);
            if (Math.abs(shift) > step / 2 - 20) continue;
            final u = (i + 0.5) * step + shift;
            if (run.schedule.exists(e -> e.member.role == "joist" && Math.abs(e.member.centerX() - u) < 36)
              || !clear(edge, u)) {
              continue;
            }
            final v = edge.member.centerZ();
            final p = run.panel;
            final x = p.part.x + p.planX(u, v);
            final y = p.part.y + p.planY(u, v);
            final z = p.base(level.elevation) + p.thickness;
            final gauge = edge.member.component.section?.thickness ?? throw Exception("Missing rim gauge");
            final anchor = locateHanger(frame, FrameBearing(id, spec, "", x, y, z, gauge, 0, 0), run);
            if (anchor == null) continue;
            drill(edge, id, u, 0, p.thickness / 2, anchor.bit());
            frame.bearings.push(anchor);
            found = true;
            break;
          }
          if (!found)
            throw Exception('No clear contact for $id on #${spec.target}. Check alignment, level, material and flange clearances.');
        }
      }
    }
  }

  internal static function clear(e:MemberSchedule, s:Float):Bool
    return s >= 20 && s <= e.member.length - 20 && !e.operations.exists(o -> (o.bore != null || o.kind == ServiceHole)
      && Math.abs(o.station - s) < 20 + (o.diameter ?? 0) / 2);

  static function drill(e:MemberSchedule, id:String, s:Float, y:Float, z:Float, d:Float):Void
    e.operations.push(MachiningOperation(ConnectionHole, s, diameter: d, bore: Bore(id, y, z, 0, 1)));

  static function locateHanger(frame:ResolvedFraming, a:FrameBearing, run:ResolvedFloorFraming):Null<FrameBearing> {
    final x = a.x;
    final y = a.y;
    final z = a.z;
    final target = a.spec.target;
    final top = frame.floors.find(f -> f.panel.id == target && f.panel.ceiling == null);
    if (top == null || top.panel.latticePattern != "" || top.panel.floorFoundation > 0) return null;
    final p = top.panel;
    final gap = p.base(top.storey.elevation) - z;
    if (gap <= 0 || p.base(top.storey.elevation) != run.storey.elevation + run.storey.clearHeight) return null;
    if (run.storey.walls.exists(w -> x >= w.left() - 12 && x <= w.right() + 12 && y >= w.bottom() - 12
      && y <= w.top() + 12)
      || frame.building.columns.exists(c -> c.crosses(run.storey) && x >= c.left() - 12 && x <= c.left() + c.width + 12
      && y >= c.south() - 12 && y <= c.south() + c.depth + 12)) {
      return null;
    }
    if (frame.building.beams.exists(b -> b.bottom < z + gap && b.bottom + b.spec.depth > z
      && x >= b.left - 12 && x <= b.left + b.sizeX() + 12 && y >= b.south - 12 && y <= b.south + b.sizeY() + 12)) {
      return null;
    }
    final u = p.localX(x - p.part.x, y - p.part.y);
    final v = p.localY(x - p.part.x, y - p.part.y);
    for (e in top.schedule) {
      if (e.member.role == "joist") {
        final m = e.member;
        final s = v - m.component.base;
        final offset = u - m.centerX();
        if (Math.abs(offset) > m.component.width / 2 - 14 || s < 70 || s > m.length - 70 || !clear(e, s)) continue;
        drill(e, a.id, s, offset, -p.thickness / 2, a.bit());
        return a.with(member: m.component.id, other: m.component.section?.thickness ?? 0, drop: gap);
      }
    }
    return null;
  }
}
