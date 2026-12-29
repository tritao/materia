package materia.bim.ui;

import app.core.editor.viewport.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;
import materia.arch.DimensionLock;
import materia.arch.FloorMeasure.FloorSpan;
import materia.arch.WallDimensions;
import materia.bim.core.Storey;
import materia.bim.ui.DimensionEdit.DimensionLayout;
import materia.bim.ui.FloorPlanRenderer.PlanPresentation;
import materia.bim.ui.PlanCreation.CabinetGhost;
import materia.drawing.ui.DrawingOverlayHelpers;

/** Shared transient dimension visual styling options. */
typedef TempDimStyle = {
  final alongWall:Bool;
  final active:Bool;
  final input:String;
  final invalid:Bool;
}

/** Shared per-frame drawing context used by `FloorPlanRenderer` collaborators. */
final class FloorPlanRenderContext {
  public final occupied:Array<Rect> = [];
  public final labelBounds:Array<Rect> = [];
  /** Where each room's name and area are drawn, by room id, for its warning badge to keep clear of. */
  public final roomLabelBounds = Map<String, Rect>();

  public function new(public final surface:DrawingSurface, public final canvas:Canvas,
      public final fonts:Null<FontCollection>, public final t:ThemeTokens, public final view:PlanPresentation) {}
}

/** Internal floor-plan annotation, dimension, marker, guide, and snap-overlay renderer. */
class FloorPlanAnnotations {
  public function new(final ctx:FloorPlanRenderContext) {}

  public function drawGuide(line:materia.arch.PlanGuide, color:Color, preview:Bool = false):Void {
    final frame = ctx.view.frame;
    final pos = line.vertical ? frame.x(line.at) : frame.y(line.at);
    if (pos < 0 || pos > (line.vertical ? frame.width : frame.height)) return;
    DrawingOverlayHelpers.guide(ctx.canvas, frame.view,
      materia.project.drawing.DrawingSnap.SnapTarget(line.at, 0, Guide),
      line.vertical, {
        width: frame.width,
        height: frame.height,
        color: color,
        marker: false,
        labels: preview ? null : ctx.labelBounds
      });
  }

  public function snapMarker(x:Float, y:Float, label:String, ink:Color):Void {
    final path = PathBuilder();
    switch label {
      case "Midpoint":
        path.moveTo(x, y - 7);
        path.lineTo(x + 7, y + 5);
        path.lineTo(x - 7, y + 5);
        path.lineTo(x, y - 7);
      case "Intersection":
        path.moveTo(x - 6, y - 6);
        path.lineTo(x + 6, y + 6);
        path.moveTo(x - 6, y + 6);
        path.lineTo(x + 6, y - 6);
      case "Perpendicular":
        path.moveTo(x - 7, y + 5);
        path.lineTo(x + 7, y + 5);
        path.moveTo(x, y + 5);
        path.lineTo(x, y - 8);
        path.moveTo(x, y);
        path.lineTo(x + 5, y);
        path.lineTo(x + 5, y + 5);
      case "Endpoint", "Corner":
        path.moveTo(x - 6, y - 6);
        path.lineTo(x + 6, y - 6);
        path.lineTo(x + 6, y + 6);
        path.lineTo(x - 6, y + 6);
        path.close();
      default:
        ctx.canvas.drawRectBorder(Rect(x - 6, y - 6, 12, 12), 2, ink);
        return;
    }
    final marker = path.build();
    ctx.canvas.strokeTransient(marker, ctx.t.surfaceRaised, 4);
    ctx.canvas.strokeTransient(marker, ink, 2);
  }

  public function drawConstraints(level:Storey):Void {
    final frame = ctx.view.frame;
    final index = ctx.view.plan.constraints();
    function mark(id:String, x:Float, y:Float, dx:Float, dy:Float):Void {
      final labels:Array<String> = [];
      for (item in index.entries(id)) {
        final label = switch item.role {
          case Locked(_, _): "Lock";
          case EqualSpacing(_): "Equal";
          case Follows(_, _, _): "Follows";
          case Drives(_, _, _): "Drives";
        };
        if (!labels.contains(label)) labels.push(label);
      }
      if (labels.length == 0) return;
      final text = labels.join(" · ");
      final size = 10 + 7 * text.codePointCount();
      // Try the opposite side before hiding a crowded badge. Tags stay put.
      for (side in [1, -1]) {
        final cx = x + side * dx;
        final cy = y + side * dy;
        final left = cx - size / 2;
        final top = cy - 8;
        if (ctx.occupied.exists(r -> left < r.x + r.width + 2 && left + size + 2 > r.x
          && top < r.y + r.height + 2 && top + 18 > r.y)) {
          continue;
        }
        final box = Rect(left, top, size, 16);
        ctx.occupied.push(box);
        ctx.canvas.fillRoundedRect(box, 4, ctx.t.surfaceRaised);
        ctx.surface.label(ctx.canvas, ctx.fonts, text, {cx: cx, cy: cy, max: size, color: ctx.t.success, size: 11});
        return;
      }
    }
    for (room in level.spaces) {
      final span = ctx.view.plan.roomMeasure(level, room).anchor;
      if (span != null) mark(room.id, frame.x(span.centreX()), frame.y(span.centreY()), 0, 28);
    }
    for (wall in level.walls) {
      function at(id:String, distance:Float):Void {
        final offset = wall.assembly.thickness * frame.view.scale / 2 + (wall.vertical ? 34 : 14);
        mark(id, frame.x(wall.x + (wall.vertical ? 0.0 : distance)),
          frame.y(wall.y + (wall.vertical ? distance : 0.0)), wall.vertical ? offset : 0.0,
          wall.vertical ? 0.0 : offset);
      }
      at(wall.id, wall.length / 2);
      for (cut in wall.openings) at(cut.id, cut.along + cut.width / 2);
    }
  }

  public function drawDimensions(_width:Float, _height:Float, measured:Null<materia.arch.FloorMeasure>,
      bounds:FloorSpan):Void {
    final view = ctx.view;
    final frame = view.frame;
    final scale = frame.view.scale;
    final active = view.active;
    final spans = measured?.clear;
    final anchor = measured?.anchor;
    final dim = active == null ? ctx.t.textSecondary : ctx.t.accent;
    if (spans != null && anchor != null) {
      // Mark the section endpoints without drawing through the label or the room point.
      final cx = frame.x(anchor.centreX());
      final cy = frame.y(anchor.centreY());
      final length = Math.min(13, Math.min(spans.width(), spans.depth()) * scale / 3);
      ctx.canvas.fillRect(Rect(frame.x(spans.west), cy - 1, length, 2), ctx.t.accent);
      ctx.canvas.fillRect(Rect(frame.x(spans.east) - length, cy - 1, length, 2), ctx.t.accent);
      ctx.canvas.fillRect(Rect(cx - 1, frame.y(spans.north), 2, length), ctx.t.accent);
      ctx.canvas.fillRect(Rect(cx - 1, frame.y(spans.south) - length, 2, length), ctx.t.accent);
    }
    if (view.clearMode ? spans == null : view.level.spaces.length == 0 && view.level.walls.length == 0) return;
    final section = spans ?? bounds;
    final layout = DimensionLayout.place(frame, view.level, section);
    final widthLock = spans != null && active != null && DimensionLock.has(view.plan, active.id, true);
    final depthLock = spans != null && active != null && DimensionLock.has(view.plan, active.id, false);
    final dx = section.width();
    final dy = section.depth();
    final fmt = view.plan.dimensions;
    ctx.canvas.save();
    ctx.canvas.translate(frame.x(section.west), layout.widthY);
    ctx.surface.dimension(ctx.canvas, ctx.fonts, dx * scale, fmt.value(dx) + (widthLock ? " L" : ""), {
      ink: dim,
      paper: ctx.t.surfaceSunken
    });
    ctx.canvas.restore();
    ctx.canvas.save();
    ctx.canvas.translate(layout.depthX, frame.y(section.south));
    ctx.canvas.rotate(-Math.PI / 2);
    ctx.surface.dimension(ctx.canvas, ctx.fonts, dy * scale, fmt.value(dy) + (depthLock ? " L" : ""), {
      ink: dim,
      paper: ctx.t.surfaceSunken,
      reverseWitness: layout.onRight
    });
    ctx.canvas.restore();
  }

  public function drawChain(chain:Array<PlanDimension>):Void {
    final fmt = ctx.view.plan.dimensions;
    for (item in chain) {
      ctx.canvas.save();
      ctx.canvas.translate(item.x, item.y);
      if (!item.horizontal) ctx.canvas.rotate(-Math.PI / 2);
      final locked = item.locked();
      final editing = ctx.view.entry?.dimension;
      final span = item.length * ctx.view.frame.view.scale;
      final hide = editing != null && editing.target == item.target && editing.kind == item.kind;
      final suffix = !locked ? "" : switch item.positionLock() {
        case "centred": " M";
        case "centreOffset", "centreEnd": " C";
        default: " L";
      };
      final label = if (hide) "" else fmt.value(item.length) + (if (locked && span >= 42) suffix else "");
      ctx.surface.dimension(ctx.canvas, ctx.fonts, span, label, {
        ink: locked ? ctx.t.success : ctx.t.accent,
        paper: ctx.t.surfaceSunken,
        reverseWitness: item.reverse,
        chain: true
      });
      ctx.canvas.restore();
    }
  }

  public function drawPinnedWallDimensions(activeChain:Array<PlanDimension>):Void {
    final view = ctx.view;
    final plan = view.plan;
    final level = view.level;
    final frame = view.frame;
    final scale = frame.view.scale;
    final fmt = plan.dimensions;
    final pinned = FloorPlanRenderer.pinnedWallIds(plan, level.id);
    if (pinned.length == 0) return;
    final ink = ctx.t.textSecondary;
    for (wallId in pinned) {
      if (activeChain.exists(c -> c.target == wallId)) continue;
      final wall = level.walls.find(w -> w.id == wallId);
      if (wall == null) continue;
      final pin = WallDimensions.find(plan, level.id, wallId);
      final customOffset = pin == null ? 0.0 : pin.offset.amount;
      final ext = WallDimensions.exterior(plan, view.floorIndex, wall);
      final sideSign = if (customOffset != 0)(if (customOffset > 0) 1 else -1) else if (ext == 0) 1 else ext;
      final margin = customOffset != 0 ? Math.abs(customOffset) * scale
        : Math.max(1.0, wall.assembly.thickness * scale / 2.0) + 22.0;
      final horizontal = !wall.vertical;
      final x = frame.x(wall.x);
      final y = frame.y(wall.y);
      final dx = horizontal ? 0.0 : sideSign * margin;
      final dy = horizontal ? -sideSign * margin : 0.0;
      final reverse = horizontal ? sideSign < 0 : sideSign > 0;
      ctx.canvas.save();
      ctx.canvas.translate(x + dx, y + dy);
      if (!horizontal) ctx.canvas.rotate(-Math.PI / 2);
      final cuts = wall.openings.copy();
      cuts.sort((a, b) -> std.Comparison.compare(a.along, b.along));
      if (cuts.length == 0) {
        ctx.surface.dimension(ctx.canvas, ctx.fonts, wall.length * scale, fmt.value(wall.length), {
          ink: ink,
          paper: ctx.t.surfaceSunken,
          reverseWitness: reverse,
          chain: true
        });
      } else {
        var cursor = 0.0;
        for (cut in cuts) {
          final before = cut.along - cursor;
          if (before > 0) {
            ctx.surface.dimension(ctx.canvas, ctx.fonts, before * scale, fmt.value(before), {
              ink: ink,
              paper: ctx.t.surfaceSunken,
              reverseWitness: reverse,
              chain: true
            });
            ctx.canvas.translate(before * scale, 0);
          }
          ctx.surface.dimension(ctx.canvas, ctx.fonts, cut.width * scale, fmt.value(cut.width), {
            ink: ink,
            paper: ctx.t.surfaceSunken,
            reverseWitness: reverse,
            chain: true
          });
          ctx.canvas.translate(cut.width * scale, 0);
          cursor = cut.along + cut.width;
        }
        final tail = wall.length - cursor;
        if (tail > 0) {
          ctx.surface.dimension(ctx.canvas, ctx.fonts, tail * scale, fmt.value(tail), {
            ink: ink,
            paper: ctx.t.surfaceSunken,
            reverseWitness: reverse,
            chain: true
          });
        }
      }
      ctx.canvas.restore();
    }
  }

  public function drawElevationMarkers(width:Float, height:Float):Void {
    final frame = ctx.view.frame;
    final markers = FloorPlanRenderer.elevationMarkersFor(ctx.view.plan, frame);
    if (markers.length == 0) return;
    final r = 10.0;
    for (marker in markers) {
      final cx = frame.x(marker.x);
      final cy = frame.y(marker.y);
      if (cx < -24 || cx > width + 24 || cy < -24 || cy > height + 24) continue;
      final ptr = marker.pointer(cx, cy, r);
      final tri = PathBuilder();
      tri.moveTo(ptr[0].x, ptr[0].y);
      for (i in 1...ptr.length) tri.lineTo(ptr[i].x, ptr[i].y);
      ctx.canvas.fillTransient(tri.close().build(), ctx.t.accent);
      ctx.canvas.fillRoundedRect(Rect(cx - r, cy - r, r * 2, r * 2), r, ctx.t.accent);
      ctx.canvas.fillRoundedRect(Rect(cx - r + 1.5, cy - r + 1.5, (r - 1.5) * 2, (r - 1.5) * 2), r - 1.5,
        ctx.t.surfaceRaised);
      ctx.surface.label(ctx.canvas, ctx.fonts, marker.code, {
        cx: cx,
        cy: cy,
        max: r * 1.8,
        color: ctx.t.accent,
        size: 11
      });
    }
  }

  public function drawPlanNotes(width:Float, height:Float):Void {
    final frame = ctx.view.frame;
    final notes = FloorPlanRenderer.planNotesFor(ctx.view.plan, ctx.view.level);
    if (notes.length == 0) return;
    final textSize = 11.0;
    for (note in notes) {
      final cx = frame.x(note.x);
      final cy = frame.y(note.y);
      final boxW = Math.max(36.0, note.width(textSize));
      final boxH = 20.0;
      if (cx + boxW / 2 < -20 || cx - boxW / 2 > width + 20 || cy + boxH / 2 < -20 || cy - boxH / 2 > height + 20)
        continue;
      final active = ctx.view.selectedId == "hxon:" + note.id || ctx.view.hotId == note.id;
      final ink = active ? ctx.t.accent : ctx.t.textSecondary;
      final tip = note.tip;
      if (tip != null) {
        final tx = frame.x(tip.x);
        final ty = frame.y(tip.y);
        final leader = PathBuilder();
        if (note.elbow) {
          final bx = note.bendX(cx, tx, textSize);
          leader.moveTo(cx, cy);
          leader.lineTo(bx, cy);
          leader.lineTo(tx, ty);
        } else {
          leader.moveTo(cx, cy);
          leader.lineTo(tx, ty);
        }
        ctx.canvas.strokeTransient(leader.build(), ink, 1.2);
        ctx.canvas.fillRoundedRect(Rect(tx - 3, ty - 3, 6, 6), 3, ink);
      }
      final box = Rect(cx - boxW / 2, cy - boxH / 2, boxW, boxH);
      ctx.canvas.fillRoundedRect(box, 4, ctx.t.surfaceRaised);
      ctx.canvas.drawRectBorder(box, active ? 1.5 : 1.0, active ? ctx.t.accent : ctx.t.borderStrong);
      ctx.surface.label(ctx.canvas, ctx.fonts, note.text, {
        cx: cx,
        cy: cy,
        max: boxW - 6,
        color: active ? ctx.t.accent : ctx.t.textPrimary,
        size: textSize
      });
    }
  }

  /** The clearance of the cabinets at the pointer from sockets, pipes and boxes, beside their ghost. */
  public function drawClearance(ghost:CabinetGhost, ink:Color):Void {
    final area = materia.arch.PlanDrawing.cabinets(ghost.placed);
    if (area == null || ghost.problem != "") return;
    final frame = ctx.view.frame;
    final text = CabinetToolState.clearance(ghost.issues).label;
    final width = 16.0 + 7 * text.codePointCount();
    final cx = frame.x((area.west + area.east) / 2).clamp(width / 2 + 2, Math.max(width / 2 + 2,
      frame.width - width / 2 - 2));
    final above = frame.y(area.north) - 16;
    final cy = above > 12 ? above : frame.y(area.south) + 16;
    final box = Rect(cx - width / 2, cy - 10, width, 20);
    ctx.canvas.fillRoundedRect(box, 5, ctx.t.surfaceRaised);
    ctx.canvas.drawRectBorder(box, 1.5, ink);
    ctx.surface.label(ctx.canvas, ctx.fonts, text, {cx: cx, cy: cy, max: width - 6, color: ink, size: 11});
  }

  /** Green when clear, amber when tight, and red on a clash or where the cabinets do not fit. */
  public function clearanceInk(ghost:CabinetGhost):Color {
    if (ghost.problem != "") return ctx.t.danger;
    return switch CabinetToolState.clearance(ghost.issues).level {
      case Clear: ctx.t.success;
      case Tight: ctx.t.warning;
      case Clash: ctx.t.danger;
    };
  }

  public function drawNorthArrow(width:Float, height:Float, placing:Bool):Void {
    if (width < 160 || height < 120) return;
    final cx = width - 28.0;
    final cy = 28.0;
    final r = 13.0;
    ctx.canvas.fillRoundedRect(Rect(cx - r - 5, cy - r - 5, (r + 5) * 2, (r + 5) * 2), r + 5,
      Color.rgba(ctx.t.surfaceRaised.red, ctx.t.surfaceRaised.green, ctx.t.surfaceRaised.blue, 0.9));
    final pts = FloorPlanRenderer.northArrowGeometry(ctx.view.plan, placing, cx, cy, r);
    final arrow = PathBuilder();
    arrow.moveTo(pts[0].x, pts[0].y);
    for (i in 1...pts.length) arrow.lineTo(pts[i].x, pts[i].y);
    ctx.canvas.fillTransient(arrow.close().build(), ctx.t.textPrimary);
    ctx.surface.label(ctx.canvas, ctx.fonts, "N", {
      cx: cx,
      cy: cy + r + 11,
      max: 24,
      color: ctx.t.textSecondary,
      size: 10
    });
  }

  public function drawScaleBar(width:Float, height:Float):Void {
    if (width < 180 || height < 100) return;
    final bar = FloorPlanRenderer.scaleBarFor(ctx.view.frame.view.scale, Math.min(140.0, width * 0.25));
    if (bar == null || bar.span < 20) return;
    final left = 14.0;
    final top = height - 48.0;
    final barHeight = 6.0;
    final half = bar.span / 2.0;
    ctx.canvas.fillRoundedRect(Rect(left - 6, top - 16, bar.span + 34, 28), 4,
      Color.rgba(ctx.t.surfaceRaised.red, ctx.t.surfaceRaised.green, ctx.t.surfaceRaised.blue, 0.88));
    ctx.canvas.fillRect(Rect(left, top, half, barHeight), ctx.t.textPrimary);
    ctx.canvas.fillRect(Rect(left + half, top, half, barHeight), ctx.t.surfaceRaised);
    ctx.canvas.drawRectBorder(Rect(left, top, bar.span, barHeight), 1.0, ctx.t.textPrimary);
    ctx.surface.label(ctx.canvas, ctx.fonts, "0", {
      cx: left + 2,
      cy: top - 8,
      max: 24,
      color: ctx.t.textSecondary,
      size: 10
    });
    ctx.surface.label(ctx.canvas, ctx.fonts, bar.label(), {
      cx: left + bar.span,
      cy: top - 8,
      max: 60,
      color: ctx.t.textPrimary,
      size: 10
    });
  }

  public function drawPolygonLabel(item:PlanDimension):Void {
    final angle = item.polygon;
    if (angle == null) return;
    final frame = ctx.view.frame;
    final locked = item.locked();
    final ink = locked ? ctx.t.success : ctx.t.accent;
    if (item.kind == "wallAngle") {
      final radius = Math.min(34.0, angle.reach * frame.view.scale * 0.32);
      final x = frame.x(angle.wall.start.x);
      final y = frame.y(angle.wall.start.y);
      final arc = PathBuilder();
      arc.moveTo(x + radius * Math.cos(angle.reference), y - radius * Math.sin(angle.reference));
      for (i in 1...49) {
        final a = angle.reference + angle.sweep * i / 48;
        arc.lineTo(x + radius * Math.cos(a), y - radius * Math.sin(a));
      }
      ctx.canvas.strokeTransient(arc.build(), ink, 1.5);
    }
    final activeEntry = ctx.view.entry;
    if (activeEntry != null && activeEntry.dimension.kind == item.kind) return;
    final width = item.labelWidth();
    ctx.canvas.fillRoundedRect(Rect(item.x - width / 2, item.y - 11, width, 22), 5, ctx.t.surfaceRaised);
    if (locked) {
      final x = item.x - width / 2 + 11;
      final y = item.y;
      ctx.canvas.fillRoundedRect(Rect(x - 3.5, y - 6, 7, 9), 3.5, ink);
      ctx.canvas.fillRoundedRect(Rect(x - 2, y - 4.5, 4, 6), 2, ctx.t.surfaceRaised);
      ctx.canvas.fillRoundedRect(Rect(x - 5, y - 1, 10, 7), 1.5, ink);
    }
    ctx.surface.label(ctx.canvas, ctx.fonts, '${item.length}' + item.unit(), {
      cx: item.x + (locked ? 8 : 0),
      cy: item.y,
      max: width - (locked ? 20 : 4),
      color: ink,
      size: 12
    });
  }

  /** Keep the value upright even when the dimension line runs north. */
  public function temporaryDimension(horizontal:Bool, a:Int, b:Int, across:Float, style:TempDimStyle):Void {
    final frame = ctx.view.frame;
    final mm = Math.abs(b * 1.0 - a);
    final span = mm * frame.view.scale;
    if (span < 1 && style.input == "") return;
    final low = Math.min(a, b);
    final lift = style.alongWall ? 26.0 : 0.0;
    final x = horizontal ? frame.x(low) : frame.x(across) - lift;
    final y = horizontal ? frame.y(across) - lift : frame.y(low);
    final color = if (style.invalid) ctx.t.danger else if (style.active) ctx.t.accent else ctx.t.textSecondary;
    ctx.canvas.save();
    ctx.canvas.translate(x, y);
    if (!horizontal) ctx.canvas.rotate(-Math.PI / 2);
    ctx.surface.dimension(ctx.canvas, ctx.fonts, span, "", {
      ink: color,
      paper: ctx.t.surfaceSunken,
      reverseWitness: false,
      chain: true
    });
    ctx.canvas.restore();
    final text = style.input == "" ? mm + " mm" : style.input;
    final size = 16 + text.codePointCount() * 7;
    // At overview zoom omit secondary values that would overlap the wall.
    if (!style.active && span < (horizontal ? size + 8 : 30)) return;
    final cx = horizontal ? x + span / 2 : x;
    final cy = horizontal ? y : y - span / 2;
    final bx = Math.max(size / 2 + 2, Math.min(frame.width - size / 2 - 2, cx));
    final by = Math.max(12, Math.min(frame.height - 12, cy));
    ctx.canvas.fillRoundedRect(Rect(bx - size / 2, by - 10, size, 20), 4, style.active ? color : ctx.t.surfaceRaised);
    ctx.surface.label(ctx.canvas, ctx.fonts, text, {
      cx: bx,
      cy: by,
      max: size - 4,
      color: style.active ? ctx.t.textOnAccent : color,
      size: 12
    });
  }

  public function drawEntry(entry:DimensionEdit, width:Float, height:Float):Void {
    final item = entry.dimension;
    final scale = ctx.view.frame.view.scale;
    var axis = item.axis(scale);
    var lift = 0.0;
    if (item.position != null) {
      final mm = (entry.input == ""
        || entry.problem != "") ? entry.distance() : Float.parse(entry.input).unwrapOr(Math.NaN);
      axis = axis.resized(mm * scale, item.kind == "end");
      ctx.canvas.save();
      ctx.canvas.translate(axis.x, axis.y);
      if (!axis.horizontal) ctx.canvas.rotate(-Math.PI / 2);
      ctx.surface.dimension(ctx.canvas, ctx.fonts, axis.span, "", {
        ink: ctx.t.accent,
        paper: ctx.t.surfaceSunken,
        reverseWitness: item.reverse,
        chain: true
      });
      ctx.canvas.restore();
      lift = (item.reverse ? 1 : -1) * (axis.horizontal ? 22 : 56);
    }
    final x = Math.max(50, Math.min(width - 50, axis.centreX() + (axis.horizontal ? 0 : lift)));
    final y = Math.max(14, Math.min(height - 44, axis.centreY() + (axis.horizontal ? lift : 0)));
    final value = entry.input == "" ? '${entry.distance()}' : entry.input;
    ctx.canvas.fillRoundedRect(Rect(x - 48, y - 12, 96, 24), 4, entry.problem == "" ? ctx.t.accent : ctx.t.danger);
    ctx.surface.label(ctx.canvas, ctx.fonts, value + item.unit() + (entry.locked ? " L" : ""), {
      cx: x,
      cy: y,
      max: 92,
      color: ctx.t.textOnAccent,
      size: 12
    });
  }
}
