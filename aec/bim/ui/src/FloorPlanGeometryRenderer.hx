package materia.bim.ui;

import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import materia.arch.FloorMeasure.FloorSpan;
import materia.arch.PlanDrawing;
import materia.bim.ui.FloorPlanAnnotations.FloorPlanRenderContext;
import materia.bim.ui.FloorPlanRenderer.RoomLabel;
import materia.bim.ui.PlanCreation.CabinetGhost;
import materia.drawing.ui.DrawingOverlayHelpers;

/** Internal renderer for floor-plan enclosures, rooms, decks, stairs, walls, openings, and selection grips. */
class FloorPlanGeometryRenderer {
  /** About the width of a letter of a room's name, in pixels; it errs on the wide side. */
  static inline final NAME_ADVANCE = 8.0;

  public function new(final ctx:FloorPlanRenderContext, final overlays:FloorPlanOverlays) {}

  public function drawEnclosures(enclosures:Array<materia.arch.Enclosure>, editingWall:Bool):Void {
    final frame = ctx.view.frame;
    final plan = ctx.view.plan;
    final level = ctx.view.level;
    final clearMode = ctx.view.clearMode;
    final t = ctx.t;
    final tint = Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.06).compositeOver(t.surfaceRaised);
    for (i in 0...enclosures.length) {
      final face = enclosures[i];
      for (p in face.parts) {
        ctx.canvas.fillRect(Rect(frame.x(p.west), frame.y(p.north),
          frame.x(p.east) - frame.x(p.west), frame.y(p.south) - frame.y(p.north)), tint);
      }
      if (editingWall) continue;
      final measure = clearMode ? plan.enclosureMeasure(level, face) : null;
      final area = measure == null ? face.areaM2 : measure.areaM2;
      final perimeter = measure == null ? face.perimeterM : measure.perimeterM;
      final p = face.labelPart;
      final cx = (frame.x(p.west) + frame.x(p.east)) / 2;
      final cy = (frame.y(p.north) + frame.y(p.south)) / 2;
      final w = frame.x(p.east) - frame.x(p.west);
      final h = frame.y(p.south) - frame.y(p.north);
      if (w < 56 || h < 32) continue;
      final full = w >= 110 && h >= 72;
      if (frame.guides.length > 0) {
        ctx.labelBounds.push(Rect(cx - (full ? 54 : 31), cy - (full ? 26 : 10),
          full ? 108 : 62, full ? 52 : 20));
      }
      if (full) {
        ctx.surface.label(ctx.canvas, ctx.fonts, "Enclosure " + (i + 1), {
          cx: cx,
          cy: cy - 17,
          max: w - 12,
          color: t.textPrimary,
          size: 13
        });
      }
      ctx.surface.label(ctx.canvas, ctx.fonts, area.roundTo(2) + " m²", {
        cx: cx,
        cy: cy,
        max: w - 10,
        color: t.accent,
        size: 12
      });
      if (full) {
        ctx.surface.label(ctx.canvas, ctx.fonts, perimeter.roundTo(2) + " m perimeter", {
          cx: cx,
          cy: cy + 17,
          max: w - 12,
          color: t.textSecondary,
          size: 11
        });
      }
    }
  }

  public function drawFinish(id:String):Void {
    final parts = ctx.view.plan.building.floorFinishes.get(id);
    if (parts == null) return;
    final layers = parts[0].assembly?.layers;
    if (layers == null || layers.length == 0) return;
    final material = layers[layers.length - 1].definition;
    if (material == null) return;
    final rgb = materia.material.MaterialProperties.rgb(material);
    final tint = Color.rgba(((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255, 0.42);
    final frame = ctx.view.frame;
    for (part in parts) {
      final path = PathBuilder();
      path.moveTo(frame.x(part.path[0].x), frame.y(part.path[0].y));
      for (i in 1...part.path.length) path.lineTo(frame.x(part.path[i].x), frame.y(part.path[i].y));
      path.close();
      ctx.canvas.fillTransient(path.build(), tint);
    }
  }

  public function drawRooms(width:Float, height:Float, editingWall:Bool):Void {
    final view = ctx.view;
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final clearMode = view.clearMode;
    final drag = view.drag;
    final active = view.active;
    final t = ctx.t;
    final scale = frame.view.scale;
    final selectedFill = Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.16).compositeOver(t.surfaceRaised);
    for (deck in level.decks) {
      final picked = view.selectedId == "hxon:" + deck.id
        || view.selectedId.startsWith("hxon:" + deck.id + ":derived:");
      final ink = picked ? t.accent : t.textSecondary;
      final x = frame.x(deck.west);
      final y = frame.y(deck.north);
      final w = (deck.east - deck.west) * scale;
      final h = (deck.north - deck.south) * scale;
      ctx.canvas.fillRect(Rect(x, y, w, h), ink);
      if (w > 2 && h > 2) {
        ctx.canvas.fillRect(Rect(x + 1, y + 1, w - 2, h - 2), picked ? selectedFill : t.surfaceRaised);
      }
      for (p in deck.planParts()) {
        if (p.id.contains(":derived:guard-")) {
          final a = p.path[0];
          final b = p.path[2];
          ctx.canvas.fillRect(Rect(frame.x(a.x), frame.y(b.y), (b.x - a.x) * scale, (b.y - a.y) * scale), ink);
        }
      }
      if (w > 60 && h > 25) {
        ctx.surface.label(ctx.canvas, ctx.fonts, deck.label, {
          cx: x + w / 2,
          cy: y + h / 2,
          max: w - 12,
          color: ink,
          size: 12
        });
      }
    }
    for (s in level.spaces) {
      // Preserve label and marker clearance at the clip edge.
      if (frame.x(s.east()) < -32 || frame.x(s.x) > width + 32
        || frame.y(s.y) < -32 || frame.y(s.north()) > height + 32) {
        continue;
      }
      final anchor = s.labelPart;
      final measure = clearMode ? plan.roomMeasure(level, s) : null;
      final strip = measure?.anchor ?? FloorSpan(anchor.x, anchor.east(), anchor.y, anchor.north());
      final labelWidth = strip.width() * scale;
      final measuring = drag != null && drag.boundary && drag.connected.exists(s.id);
      final picked = measuring || (active != null && s.id == active.id);
      for (part in s.parts) {
        ctx.canvas.fillRect(Rect(frame.x(part.x), frame.y(part.north()),
          part.width * scale, part.depth * scale), picked ? selectedFill : t.surfaceRaised);
      }
      if (!picked) drawFinish(s.id);
      final cx = frame.x(strip.centreX());
      var pointY:Null<Float> = null;
      if (picked && plan.followsWalls(s.id)) {
        for (input in plan.binding.value.level) {
          for (r in input.room) {
            if (r.header.id == s.id) {
              final x = frame.x(r.x.amount);
              final y = frame.y(r.y.amount);
              ctx.canvas.fillRoundedRect(Rect(x - 5, y - 5, 10, 10), 5, t.surfaceRaised);
              ctx.canvas.fillRoundedRect(Rect(x - 3, y - 3, 6, 6), 3, t.accent);
              if (r.x.amount >= strip.west && r.x.amount <= strip.east
                && r.y.amount >= strip.south && r.y.amount <= strip.north) {
                pointY = r.y.amount;
              }
            }
          }
        }
      }
      for (item in s.furniture) {
        final b = item.bounds;
        final x = frame.x(b.x);
        final y = frame.y(b.north());
        final w = b.width * scale;
        final h = b.depth * scale;
        ctx.canvas.fillRect(Rect(x, y, w, h), t.textSecondary);
        if (w > 2 && h > 2) ctx.canvas.fillRect(Rect(x + 1, y + 1, w - 2, h - 2), t.surfaceRaised);
        if (w > 24 && h > 15) {
          ctx.surface.label(ctx.canvas, ctx.fonts, item.label, {
            cx: x + w / 2,
            cy: y + h / 2,
            max: w - 4,
            color: t.textPrimary,
            size: 11
          });
        }
      }
      if (editingWall || (s.furniture.length > 0 && !clearMode && !picked)) continue;
      final label = RoomLabel.place(frame, strip, pointY);
      final cy = label.y;
      final area = label.showArea;
      if (frame.guides.length > 0 && label.showName) {
        final half = Math.min(labelWidth / 2, 80);
        ctx.labelBounds.push(Rect(cx - half, cy - (area ? 20 : 10), half * 2, area ? 40 : 20));
      }
      if (label.showName) {
        final name = plan.roomTag(s.id, plan.roomLabel(level, s));
        // A narrow room takes a smaller name before a shortened one.
        final nameCount = name.codePointCount();
        final tight = nameCount * NAME_ADVANCE > labelWidth - 12;
        final space = labelWidth - (tight ? 6 : 12);
        final half = Math.min(nameCount * NAME_ADVANCE, space) / 2;
        ctx.roomLabelBounds.set(s.id, Rect(cx - half, cy - (area ? 18 : 9), half * 2, area ? 37 : 18));
        ctx.surface.label(ctx.canvas, ctx.fonts, name, {
          cx: cx,
          cy: cy - (area ? 9 : 0),
          max: space,
          color: picked ? t.accent : t.textPrimary,
          size: tight ? 11 : 13
        });
      }
      if (area) {
        ctx.surface.label(ctx.canvas, ctx.fonts,
          (measure == null ? s.areaM2() : measure.areaM2).roundTo(2) + " m²", {
            cx: cx,
            cy: cy + 10,
            max: labelWidth - 10,
            color: t.textSecondary,
            size: 12
          });
      }
    }
  }

  public function drawStair(s:materia.bim.core.Stair, upper:Bool, ink:Color):Void {
    final frame = ctx.view.frame;
    final edges = PathBuilder();
    final steps = PathBuilder();
    materia.arch.StairDrawing.lines(s, upper, (x, y, u, v, heavy) -> {
      final path = heavy ? edges : steps;
      path.moveTo(frame.x(x), frame.y(y));
      path.lineTo(frame.x(u), frame.y(v));
    });
    ctx.canvas.strokeTransient(steps.build(), ink, 0.8);
    ctx.canvas.strokeTransient(edges.build(), ink, 1.7);
  }

  public function drawCut(o:materia.bim.core.Opening, symbol:materia.arch.PlanDrawing.OpeningSymbol, depth:Float,
      breadth:Float, rotation:Float, editable:Bool):Void {
    final view = ctx.view;
    final frame = view.frame;
    final scale = frame.view.scale;
    final selectedId = view.selectedId;
    final t = ctx.t;
    final size = o.width * scale;
    final mark = selectedId == "hxon:" + o.id || view.hotId == o.id ? t.accent : t.textSecondary;
    ctx.canvas.save();
    ctx.canvas.translate(frame.x(symbol.x), frame.y(symbol.y));
    if (rotation != 0) ctx.canvas.rotate(rotation);
    ctx.canvas.fillRect(Rect(0, -breadth / 2, size, breadth), t.surfaceRaised);
    if (o.trim != null) {
      o.trim.plan(o, depth, (u, v, b, d, strip) -> {
        final box = Rect(u * scale, -(v + d) * scale, b * scale, d * scale);
        if (strip) ctx.canvas.drawRectBorder(box, 1, mark);
        else ctx.canvas.fillRect(box, mark);
      });
    }
    final frameBreadth = o.depthIn(depth) * scale;
    if (o.sillThickness > 0) {
      final y = o.inside * (breadth / 2 + o.sillProjection * scale);
      ctx.canvas.fillRect(Rect(0, y - 0.5, size, 1), mark);
    }
    ctx.canvas.save();
    ctx.canvas.translate(0, -o.frameCentre(depth) * scale);
    if (o.hinged()) {
      final path = PathBuilder();
      o.sashLine(o.depthIn(depth), (x, y, u, v) -> {
        path.moveTo(x * scale, -y * scale);
        path.lineTo(u * scale, -v * scale);
      });
      ctx.canvas.strokeTransient(path.build(), mark, 2);
    } else if (o.sliding()) {
      for (i in 0...2) {
        ctx.canvas.drawRectBorder(Rect(o.trackStart(i) * scale,
          (i == 0 ? 0.1 : -0.4) * frameBreadth, o.clearWidth() * scale / 2, frameBreadth * 0.3), 1, mark);
      }
    } else if (o.kind == "door") {
      for (dir in o.swings(symbol.direction)) {
        final side = symbol.side;
        final hinge = o.hingeOffset(dir) * scale;
        final radius = o.swingRadius() * scale;
        final arc = PathBuilder();
        arc.moveTo(hinge + dir * radius, 0);
        for (i in 1...17) {
          final angle = Math.PI * i / 32;
          arc.lineTo(hinge + dir * radius * Math.cos(angle), side * radius * Math.sin(angle));
        }
        ctx.canvas.strokeTransient(arc.build(), mark, 1);
        ctx.canvas.fillRect(Rect(hinge - 1, side < 0 ? -radius : 0, 2, radius), mark);
      }
    } else {
      ctx.canvas.drawRectBorder(Rect(0, -frameBreadth / 2, size, frameBreadth), 1, mark);
      ctx.canvas.fillRect(Rect(0, -1, size, 2), mark);
    }
    for (u in o.uprights())
      ctx.canvas.drawRectBorder(Rect(u * scale, -frameBreadth / 2, o.frame() * scale, frameBreadth), 1, mark);
    ctx.canvas.restore();
    if (selectedId == "hxon:" + o.id || view.hotId == o.id) {
      ctx.canvas.drawRectBorder(Rect(-2, -breadth / 2 - 2, size + 4, breadth + 4), 2, t.accent);
      if (editable && selectedId == "hxon:" + o.id) {
        final inset = Math.max(0, (24 - size) / 2);
        for (end in [-inset, size + inset]) {
          ctx.canvas.fillRoundedRect(Rect(end - 6, -6, 12, 12), 3, t.surfaceRaised);
          ctx.canvas.fillRoundedRect(Rect(end - 4, -4, 8, 8), 2, t.accent);
        }
      }
    }
    ctx.canvas.restore();
  }

  public function drawWalls(width:Float, height:Float):Void {
    final view = ctx.view;
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final selectedId = view.selectedId;
    final editable = view.editable;
    final t = ctx.t;
    final scale = frame.view.scale;
    final batch = ctx.surface.rectangles;
    overlays.drawFootings();
    final reference = frame.reference;
    if (reference != null) {
      for (wall in reference.walls) {
        final x = frame.x(wall.x);
        final y = frame.y(wall.endY());
        final dx = wall.vertical ? 0 : wall.length * scale;
        final dy = wall.vertical ? wall.length * scale : 0;
        if (x > width || y > height || x + dx < -1 || y + dy < -1) continue;
        batch.add(x - 1, y - 1, dx + 2, dy + 2);
      }
      batch.flush(ctx.canvas, Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.38));
    }
    for (edge in level.boundaries) {
      final dx = (edge.x2 - edge.x1) * scale;
      final dy = (edge.y2 - edge.y1) * scale;
      final x = frame.x(edge.x1);
      final y = frame.y(edge.y2);
      if (x > width || y > height || x + dx < -1 || y + dy < -1) continue;
      batch.add(x, y, Math.max(dx, 1), Math.max(dy, 1));
    }
    batch.flush(ctx.canvas, t.borderStrong);
    overlays.drawCabinets(width, height);
    for (w in level.walls) {
      // Cover the antialiased edge where a trimmed end abuts another wall.
      // Keep free ends and the model coordinates of openings exact.
      final start = Math.min(1, Math.max(0, w.startTrim * scale));
      final end = Math.min(1, Math.max(0, w.endTrim * scale));
      final x = frame.x(w.left()) - (w.vertical ? 0 : start);
      final y = frame.y(w.top()) - (w.vertical ? end : 0);
      final breadth = Math.max(2, w.assembly.thickness * scale);
      final length = w.span() * scale + start + end;
      final dx = w.vertical ? breadth : length;
      final dy = w.vertical ? length : breadth;
      // Door swings may extend into the clip even when the host is outside.
      if (w.openings.length == 0 && (x > width || y > height || x + dx < 0 || y + dy < 0)) continue;
      if (selectedId == "hxon:" + w.id || view.hotId == w.id) {
        batch.flush(ctx.canvas, t.textPrimary);
        final ink = selectedId == "hxon:" + w.id ? t.accent
          : Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.6).compositeOver(t.textPrimary);
        ctx.canvas.fillRect(Rect(x, y, dx, dy), ink);
      } else {
        batch.add(x, y, dx, dy);
      }
      if (w.openings.length > 0) batch.flush(ctx.canvas, t.textPrimary);
      for (o in w.openings) {
        final symbol = PlanDrawing.symbol(w, o, plan);
        drawCut(o, symbol, w.assembly.thickness, breadth, w.vertical ? -Math.PI / 2 : 0, editable);
      }
    }
    batch.flush(ctx.canvas, t.textPrimary);
    if (view.showTags && view.tool == "Select" && view.drag == null) {
      for (tag in materia.arch.OpeningTag.layout(plan, level, frame.x(0), frame.y(0), scale)) {
        final moving = view.movingTag == tag.id && Math.abs(view.tagDx) + Math.abs(view.tagDy) > 4;
        final cx = tag.x + (moving ? view.tagDx : 0);
        final cy = tag.y + (moving ? view.tagDy : 0);
        if (tag.leader || moving) {
          final path = PathBuilder();
          path.moveTo(tag.anchorX, tag.anchorY);
          path.lineTo(cx, cy);
          ctx.canvas.strokeTransient(path.build(), t.textSecondary, 1);
        }
        if (cx < -tag.width || cx > width + tag.width || cy < -tag.height || cy > height + tag.height) continue;
        final active = selectedId == "hxon:" + tag.id || view.hotId == tag.id;
        final left = cx - tag.width / 2;
        final top = cy - tag.height / 2;
        if (view.showConstraints) ctx.occupied.push(Rect(left, top, tag.width, tag.height));
        ctx.canvas.fillRoundedRect(Rect(left, top, tag.width, tag.height), 4, active ? t.accent : t.borderStrong);
        if (!active) {
          ctx.canvas.fillRoundedRect(Rect(left + 1, top + 1, tag.width - 2, tag.height - 2), 3, t.surfaceRaised);
        }
        ctx.surface.label(ctx.canvas, ctx.fonts, tag.text, {
          cx: cx,
          cy: cy,
          max: tag.width - 2,
          color: active ? t.textOnAccent : t.textSecondary,
          size: 11
        });
      }
    }
  }

  public function drawOpeningAlignment(width:Float, height:Float):Void {
    final view = ctx.view;
    final frame = view.frame;
    final reference = frame.reference;
    if (reference == null || !view.selectedId.startsWith("hxon:")) return;
    final link = materia.arch.OpeningAlignment.find(view.plan, view.selectedId.removePrefix("hxon:"));
    if (link == null) return;
    for (wall in reference.walls) {
      for (cut in wall.openings) {
        if (cut.id == link.driver) {
          final side = materia.arch.OpeningAlignment.driverSide(link);
          final start = (wall.vertical ? wall.y : wall.x) * 1.0 + cut.along;
          final cross = wall.vertical ? wall.x : wall.y;
          final at = start + materia.arch.OpeningAlignment.inset(side, cut.width) + link.offset.amount;
          final mark = materia.project.drawing.DrawingSnap.SnapTarget(at, cross, Alignment);
          DrawingOverlayHelpers.guide(ctx.canvas, frame.view, mark, !wall.vertical, {
            width: width,
            height: height,
            color: ctx.t.success
          });
          final span = cut.width * frame.view.scale;
          final rect = wall.vertical ? Rect(frame.x(cross) - 1, frame.y(start + cut.width), 2, span)
            : Rect(frame.x(start), frame.y(cross) - 1, span, 2);
          ctx.canvas.fillRect(rect, ctx.t.success);
          return;
        }
      }
    }
  }

  public function drawOpening(opening:PlanOpening, width:Float, height:Float):Void {
    final view = ctx.view;
    final frame = view.frame;
    final wall = opening.wall;
    final scale = frame.view.scale;
    final t = ctx.t;
    final ink = opening.problem == "" ? t.accent : t.danger;
    final mark = opening.mark;
    if (mark != null && view.drag == null) {
      DrawingOverlayHelpers.guide(ctx.canvas, frame.view, mark, !wall.vertical, {
        width: width,
        height: height,
        color: opening.problem == "" ? t.success : t.danger
      });
    }
    final x = frame.x(wall.x);
    final y = frame.y(wall.y);
    final half = Math.max(1, wall.assembly.thickness * scale / 2);
    final cross = wall.vertical ? x : y;
    final extent = wall.vertical ? width : height;
    var outside = opening.labelOffset(frame) > 0;
    if (view.tool == "Select") {
      for (cut in wall.openings) {
        if (cut.kind != "door" || view.selectedId != "hxon:" + cut.id) continue;
        final positive = PlanDrawing.symbol(wall, cut, view.plan).side < 0;
        if (positive ? cross + half + 32 < extent : cross - half - 32 > 0) outside = positive;
      }
    }
    final offset = (outside ? 1 : -1) * (half + 22);
    ctx.canvas.save();
    ctx.canvas.translate(x, y);
    if (wall.vertical) ctx.canvas.rotate(-Math.PI / 2);
    final positions:Array<Float> = opening.offsets.length == 0
      ? [opening.along] : [for (at in opening.offsets) at * 1.0];
    if (view.tool != "Select" || opening.problem != "") {
      for (at in positions) {
        final left = Math.min(at, at + opening.width) * scale;
        final r = Rect(left, -half, Math.max(3, Math.abs(opening.width) * scale), half * 2);
        ctx.canvas.fillRect(r, Color.rgba(ink.red, ink.green, ink.blue, 0.45));
        ctx.canvas.drawRectBorder(r, 2, ink);
      }
    }
    if (opening.problem == "") {
      final fmt = view.plan.dimensions;
      ctx.canvas.translate(0, offset);
      var start = 0.0;
      for (at in positions) {
        for (mm in [at - start, opening.width]) {
          ctx.surface.dimension(ctx.canvas, ctx.fonts, mm * scale, fmt.value(mm), {
            ink: ink,
            paper: t.surfaceSunken,
            reverseWitness: outside,
            chain: true
          });
          ctx.canvas.translate(mm * scale, 0);
        }
        start = at + opening.width;
      }
      ctx.surface.dimension(ctx.canvas, ctx.fonts, (wall.length - start) * scale, fmt.value(wall.length - start), {
        ink: ink,
        paper: t.surfaceSunken,
        reverseWitness: outside,
        chain: true
      });
    }
    ctx.canvas.restore();
  }

  /** The pipes, ducts and cables of the storey in the colours of their systems, with a node at each point. */
  public function drawServices(routes:materia.arch.ServiceLayout.ServiceRoutes, width:Float, height:Float):Void {
    final view = ctx.view;
    final frame = view.frame;
    final t = ctx.t;
    final picked = ArchitectureGeometry.sourceId(view.selectedId);
    final editable = view.tool == "Select" && view.editable && view.entry == null;
    for (s in routes.segments) {
      if (s.a.level != frame.level.id || s.vertical()) continue;
      final ax = frame.x(s.a.x);
      final ay = frame.y(s.a.y);
      final bx = frame.x(s.b.x);
      final by = frame.y(s.b.y);
      if (Math.max(ax, bx) < 0 || Math.min(ax, bx) > width || Math.max(ay, by) < 0 || Math.min(ay, by) > height)
        continue;
      final path = PathBuilder();
      path.moveTo(ax, ay);
      path.lineTo(bx, by);
      final active = s.id == picked;
      final line = path.build();
      if (active) ctx.canvas.strokeTransient(line, t.accent, 6);
      ctx.canvas.strokeTransient(line, systemInk(s.color(), active ? 1.0 : 0.8), active ? 3 : 2);
    }
    for (p in routes.points) {
      if (p.level != frame.level.id) continue;
      final x = frame.x(p.x);
      final y = frame.y(p.y);
      if (x < -8 || x > width + 8 || y < -8 || y > height + 8) continue;
      final segment = routes.at(p);
      final ink = segment == null ? t.textSecondary : systemInk(segment.color(), 1);
      final active = p.id == picked;
      final r = if (active) 6.0 else if (segment != null && segment.id == picked) 5.0 else 3.5;
      if (active) ctx.canvas.fillRoundedRect(Rect(x - r - 2, y - r - 2, 2 * r + 4, 2 * r + 4), r + 2, t.accent);
      ctx.canvas.fillRoundedRect(Rect(x - r, y - r, 2 * r, 2 * r), r, ink);
      if (editable) {
        ctx.canvas.fillRoundedRect(Rect(x - r + 1.5, y - r + 1.5, 2 * r - 3, 2 * r - 3), r - 1.5,
          t.surfaceRaised);
      }
    }
    if (!editable || view.drag != null) return;
    for (grip in PlanHandles.midpoints(view.plan, routes, frame, view.selectedId)) {
      final r = grip.rect;
      ctx.canvas.fillRoundedRect(r, 7, t.accent);
      ctx.canvas.fillRect(Rect(r.x + 3, r.y + 6, 8, 2), t.textOnAccent);
      ctx.canvas.fillRect(Rect(r.x + 6, r.y + 3, 2, 8), t.textOnAccent);
    }
  }

  static function systemInk(rgb:Int, alpha:Float):Color
    return Color.rgba(((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255, alpha);

  /** The open route of the Services tool, up to the pointer. */
  public function drawServiceDraft(points:Array<{x:Int, y:Int}>, target:Null<materia.arch.PolygonSnap>):Void {
    if (points.length == 0) return;
    final frame = ctx.view.frame;
    final path = PathBuilder();
    path.moveTo(frame.x(points[0].x), frame.y(points[0].y));
    for (i in 1...points.length) path.lineTo(frame.x(points[i].x), frame.y(points[i].y));
    if (target != null) path.lineTo(frame.x(target.x), frame.y(target.y));
    if (points.length > 1 || target != null) ctx.canvas.strokeTransient(path.build(), ctx.t.accent, 2.5);
    for (p in points)
      ctx.canvas.fillRoundedRect(Rect(frame.x(p.x) - 4, frame.y(p.y) - 4, 8, 8), 4, ctx.t.accent);
  }

  /** The cabinets that a click places, in the colour of their clearance. */
  public function drawCabinetGhost(ghost:CabinetGhost, ink:Color):Void {
    final area = PlanDrawing.cabinets(ghost.placed);
    final run = ghost.placed.cabinetRun;
    if (area == null || run == null) return;
    final frame = ctx.view.frame;
    final box = Rect(frame.x(area.west), frame.y(area.north), frame.x(area.east) - frame.x(area.west),
      frame.y(area.south) - frame.y(area.north));
    ctx.canvas.fillRect(box, Color.rgba(ink.red, ink.green, ink.blue, 0.28));
    final step = PlanDrawing.CABINET_WIDTH * frame.view.scale;
    if (step >= 4) {
      for (i in 1...run.count) {
        ctx.canvas.fillRect(ghost.placed.vertical ? Rect(box.x, box.y + box.height - i * step - 0.5, box.width, 1)
          : Rect(box.x + i * step - 0.5, box.y, 1, box.height), ink);
      }
    }
    ctx.canvas.drawRectBorder(box, 2, ink);
  }

  public function drawGrip(r:Rect, linked:Bool):Void {
    final t = ctx.t;
    ctx.canvas.fillRoundedRect(r, 5, t.surfaceRaised);
    ctx.canvas.fillRoundedRect(Rect(r.x + 1, r.y + 1, r.width - 2, r.height - 2), 4, linked ? t.success : t.accent);
    final cx = r.x + r.width / 2;
    final cy = r.y + r.height / 2;
    for (offset in [-2, 2]) {
      final line = r.width > r.height ? Rect(cx - 5, cy + offset - 1, 10, 2)
        : Rect(cx + offset - 1, cy - 5, 2, 10);
      ctx.canvas.fillRect(line, t.textOnAccent);
    }
  }
}
