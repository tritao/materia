package materia.bim.ui;

import materia.arch.PlanDrawing;
import materia.bim.core.Opening;
import materia.bim.core.Wall;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import materia.project.drawing.DrawingSnap.SnapTarget;

/** Measurements relative to the host baseline, including an uncommitted pointer position. */
struct PlanOpening {
  public final wall:Wall;
  public final along:Float;
  public final width:Float;
  public final problem:String;
  public final mark:Null<SnapTarget>;
  public final offsets:Array<Int>;

  public function remaining():Float return wall.length - along - width;

  public function labelOffset(frame:PlanFrame):Float {
    final cross = wall.vertical ? frame.x(wall.x) : frame.y(wall.y);
    final extent = wall.vertical ? frame.width : frame.height;
    final margin = Math.max(1, wall.assembly.thickness * frame.view.scale / 2) + 22;
    final positive = cross > extent / 2 ? cross + margin < extent - 10 : cross - margin < 10;
    return positive ? margin : -margin;
  }

  /** Keep the ghost stationary while crossing from the wall to either label. */
  public function nearLabels(frame:PlanFrame, x:Float, y:Float):Bool {
    if (problem != "" || offsets.length > 0) return false;
    final dx = x - frame.x(wall.x);
    final dy = y - frame.y(wall.y);
    final at = wall.vertical ? -dy : dx;
    final cross = wall.vertical ? dx : dy;
    final offset = labelOffset(frame);
    return at >= 0 && at <= wall.length * frame.view.scale
      && (offset < 0 ? -cross : cross) >= Math.abs(offset) - 19 && Math.abs(cross) <= Math.abs(offset) + 12;
  }

  public function pickOffset(editor:ArchitectureSession, frame:PlanFrame, x:Float, y:Float):Null<DimensionEdit> {
    if (!nearLabels(frame, x, y)) return null;
    final spec = switch editor.openingSpec() {
      case Ok(value): value;
      case Err(_): return null;
    };
    final offset = labelOffset(frame);
    final p = materia.arch.OpeningPosition(wall.length, spec.width, (along).toInt());
    final first = PlanDimension(editor.plan, editor.floorIndex, {
      horizontal: !wall.vertical,
      length: along,
      kind: "offset",
      target: wall.id,
      x: frame.x(wall.x) + (wall.vertical ? offset : 0),
      y: frame.y(wall.y) + (wall.vertical ? 0 : offset),
      reverse: offset > 0,
      selected: ""
    }, {
      position: p,
      placement: spec
    });
    final scale = frame.view.scale;
    for (item in [first, first.oppositeOffset(scale)]) {
      if (item.hit(x, y, scale)) {
        final entry = DimensionEdit(item, scale);
        entry.refresh();
        return entry;
      }
    }
    return null;
  }

  public static function placement(frame:PlanFrame, x:Float, y:Float, door:Bool, snap:Bool,
      ?choice:materia.arch.OpeningSpec, count:Int = 1):Null<PlanOpening> {
    final level = frame.level;
    final id = PlanDrawing.element(level, x, y, 5 / frame.view.scale);
    if (id == null) return null;
    final host = level.walls.find(w -> w.id == id || w.openings.exists(o -> o.id == id));
    if (host == null) return null;
    final spec = choice ?? materia.arch.OpeningSpec.individual(door);
    final width = spec.width;
    if (count < 1) return PlanOpening(host, 0, host.length, "Enter a positive whole quantity", null, []);
    if (count > 1) {
      return switch materia.arch.OpeningArray.preview(level, host, spec, count) {
        case Ok(offsets): PlanOpening(host, offsets[0], width, "", null, offsets);
        case Err(reason): PlanOpening(host, 0, host.length, reason, null, []);
      };
    }
    final start = host.vertical ? host.y : host.x;
    final raw = (host.vertical ? y : x) - width / 2;
    final mark = snap ? PlanSnaps.opening(level, host, width, null, frame.reference, null, frame.guides)
      .pick(raw, host.vertical ? x : y, frame.view.scale, 0, PlanSnaps.openingRadius(frame.view.scale)) : null;
    final step = snap ? 100 : 1;
    final along = mark == null ? Math.round((raw - start) / step) * step : Math.round(mark.at - start);
    final cut = Opening("", "", spec.kind, along, width, spec.height, spec.sill);
    final problem = if (spec.sill > level.clearHeight - spec.height) "Above clear height" else if (!cut.fits(host,
      level.clearHeight)) "Outside wall" else if (host.openings.exists(o -> cut.overlaps(o))) "Overlaps another opening"
      else if (cut.intersectsJunction(host, materia.bim.core.WallNetwork(level.walls).along(host.id)))
      "Intersects wall junction" else "";
    return PlanOpening(host, along, width, problem, mark, []);
  }

  public static function selected(level:materia.bim.core.Storey, id:String,
      drag:Null<FloorPlanEdit>):Null<PlanOpening> {
    if (drag != null) {
      switch drag.feature {
        case Aperture(wall, cut, finish):
          final delta = drag.target * 1.0 - drag.origin;
          final along = cut.along + (finish == true ? 0.0 : delta);
          final width = cut.width + (if (finish == null) 0.0 else if (finish) delta else -delta);
          return PlanOpening(wall, along, width, drag.problem, drag.snap, []);
        default: return null;
      }
    }
    for (wall in level.walls) {
      for (cut in wall.openings) {
        if (id == "hxon:" + cut.id)
          return PlanOpening(wall, cut.along, cut.width, "", null, []);
      }
    }
    return null;
  }
}
