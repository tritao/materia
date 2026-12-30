package materia.bim.ui;

import app.core.editor.viewport.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;
import materia.arch.FloorMeasure.FloorSpan;
import materia.arch.PlanDrawing;
import materia.bim.ui.FloorPlanRenderer.PlanPresentation;

/**
 * What a floor plan shows over or under its rooms and walls: the site, foundations, structural members, cabinets and
 * warning badges. `FloorPlanRenderer` decides when each is drawn and in which order.
 */
class FloorPlanOverlays {

  public function new(final surface:DrawingSurface, final canvas:Canvas, final fonts:Null<FontCollection>,
      final t:ThemeTokens,
      final view:PlanPresentation) {}

  // Site

  /** Surveyed ground: contours, boundary, breaklines and parcel, with its points and runoff while `editing`. */
  public function drawTerrain(site:materia.terrain.Terrain, editing:Bool):Void {
    final frame = view.frame;
    final ink = contourInk(editing ? 0.95 : 0.8);
    if (editing && site.faces.length <= 150) {
      final mesh = PathBuilder();
      for (f in site.faces) {
        final a = site.vertices[f.a];
        final b = site.vertices[f.b];
        final c = site.vertices[f.c];
        mesh.moveTo(frame.x(a.x), frame.y(a.y));
        mesh.lineTo(frame.x(b.x), frame.y(b.y));
        mesh.lineTo(frame.x(c.x), frame.y(c.y));
        mesh.lineTo(frame.x(a.x), frame.y(a.y));
      }
      canvas.strokeTransient(mesh.build(), contourInk(0.25), 1);
    }
    if (site.contours.length > 0) {
      final path = PathBuilder();
      final labelled:Map<Int, Bool> = [];
      for (s in site.contours) {
        final x = frame.x(s.a.x);
        final y = frame.y(s.a.y);
        final u = frame.x(s.b.x);
        final v = frame.y(s.b.y);
        path.moveTo(x, y);
        path.lineTo(u, v);
        final elevation = Math.round(s.a.z + site.frame.datum);
        if (editing && !labelled.exists(elevation) && Math.abs(x - u) + Math.abs(y - v) > 85) {
          labelled.set(elevation, true);
          surface.label(canvas, fonts, (elevation / 1000) + " m", {
            cx: (x + u) / 2,
            cy: (y + v) / 2 - 9,
            max: 90,
            color: ink,
            size: 11
          });
        }
      }
      canvas.strokeTransient(path.build(), ink, editing ? 1.4 : 1);
    }
    function traceLine(ids:Array<Int>, closed:Bool, color:Color, weight:Float):Void {
      if (ids.length < 2) return;
      final line = PathBuilder();
      final first = site.vertices[ids[0]];
      line.moveTo(frame.x(first.x), frame.y(first.y));
      for (j in 1...ids.length) {
        final b = site.vertices[ids[j]];
        line.lineTo(frame.x(b.x), frame.y(b.y));
      }
      if (closed && ids.length > 2) line.close();
      canvas.strokeTransient(line.build(), color, weight);
    }
    if (site.meshLimits.length > 0) {
      final limits = PathBuilder();
      for (edge in site.meshLimits) {
        limits.moveTo(frame.x(edge.a.x), frame.y(edge.a.y));
        limits.lineTo(frame.x(edge.b.x), frame.y(edge.b.y));
      }
      canvas.strokeTransient(limits.build(), Color.rgba(0.06, 0.42, 0.4, 1), 2);
    }
    if (!editing || view.lineIndex != -1) traceLine(site.boundary, true, Color.rgba(0.06, 0.42, 0.4, 1), 2.5);
    for (i in 0...site.breaklines.length) {
      if (!editing || view.editingExclusion || view.lineIndex != i)
        traceLine(site.breaklines[i], false, Color.rgba(0.49, 0.29, 0.75, 1), 2);
    }
    final propertyLabels:Array<Rect> = [];
    final plot = site.parcel;
    if (plot != null && !view.editingParcel) {
      final border = Color.rgba(0.65, 0.31, 0.08, 0.95);
      final property = PathBuilder();
      final inset = PathBuilder();
      for (i in 0...plot.boundary.edges.length) {
        final e = plot.boundary.edges[i];
        final b = plot.buildable.edges[i];
        final x = frame.x(e.a.x);
        final y = frame.y(e.a.y);
        if (i == 0) {
          property.moveTo(x, y);
          inset.moveTo(frame.x(b.a.x), frame.y(b.a.y));
        } else {
          property.lineTo(x, y);
          inset.lineTo(frame.x(b.a.x), frame.y(b.a.y));
        }
      }
      property.close();
      inset.close();
      final envelope = inset.build();
      canvas.fillTransient(envelope, Color.rgba(0.04, 0.63, 0.45, editing ? 0.11 : 0.05));
      if (plot.setbacks.exists(d -> d > 0))
        canvas.strokeTransient(envelope, Color.rgba(0.02, 0.55, 0.39, 0.95), 2);
      canvas.strokeTransient(property.build(), border, 2);
      if (editing) {
        for (i in 0...plot.boundary.edges.length) {
          final e = plot.boundary.edges[i];
          final x = frame.x((e.a.x + e.b.x) / 2);
          final y = frame.y((e.a.y + e.b.y) / 2);
          final dx = frame.x(e.a.x) - frame.x(e.b.x);
          final dy = frame.y(e.a.y) - frame.y(e.b.y);
          final wide = dx * dx + dy * dy > 120 * 120;
          final w = wide ? 102 : 26;
          final label = Rect(x - w / 2, y - 9, w, 18);
          propertyLabels.push(label);
          canvas.fillRoundedRect(label, 4, t.surfaceRaised);
          final a = e.b.x - e.a.x;
          final b = e.b.y - e.a.y;
          surface.label(canvas, fonts,
            '${i+1}' + (wide ? " · " + Math.fround(Math.sqrt(a * a + b * b)) / 1000 + " m" : ""), {
              cx: x,
              cy: y,
              max: w,
              color: border,
              size: 11
            });
        }
      }
    }
    if (!editing || view.controls != null) return;
    final drain = view.drainEdit;
    final flow = (drain?.preview ?? view.plan).building.drainage;
    if (flow != null) drawRunoff(flow);
    traceLine(view.lineDraft, view.editingExclusion || view.lineIndex == -1, t.accent, 2.5);
    for (i in 0...site.points.length) {
      final p = site.points[i];
      final v = site.vertices[i];
      final x = frame.x(v.x);
      final y = frame.y(v.y);
      if (x < -10 || y < -10 || x > frame.width + 10 || y > frame.height + 10) continue;
      if (drain != null && drain.next.contains(p.id))
        canvas.drawRectBorder(Rect(x - 10, y - 10, 20, 20), 2, t.success);
      final active = if (drain != null) drain.ids.contains(p.id) else if (view.lineIndex == -2) view.selectedId
        == "hxon:" + p.id else view.lineDraft.contains(i);
      final radius = active ? 7 : 5;
      canvas.fillRoundedRect(Rect(x - radius, y - radius, radius * 2, radius * 2), radius, t.surfaceRaised);
      canvas.fillRoundedRect(Rect(x - radius + 1, y - radius + 1, radius * 2 - 2, radius * 2 - 2), radius - 1,
        active ? t.accent : ink);
      if (active || site.points.length <= 40) {
        // Keep edge numbers legible. A selected point always shows its elevation.
        if (!active && propertyLabels.exists(r -> x + 49 > r.x && x - 49 < r.x + r.width
          && y + 25 > r.y && y + 8 < r.y + r.height)) {
          continue;
        }
        canvas.fillRoundedRect(Rect(x - 49, y + 8, 98, 17), 4, t.surfaceRaised);
        surface.label(canvas, fonts, p.label + " · " + p.elevation / 1000 + " m", {
          cx: x,
          cy: y + 16,
          max: 96,
          color: active ? t.accent : t.textPrimary,
          size: 11
        });
      }
    }
  }

  /** Forest green on a light plan and pale mint on a dark one. */
  function contourInk(alpha:Float):Color return t.surface.red < 0.5
    ? Color.rgba(0.56, 0.86, 0.62, alpha) : Color.rgba(0.08, 0.36, 0.14, alpha);

  function drawRunoff(flow:materia.terrain.Drainage):Void {
    final frame = view.frame;
    final blue = Color.rgba(0.03, 0.36, 0.8, 1);
    for (channel in [false, true]) {
      final path = PathBuilder();
      var any = false;
      for (node in flow.nodes) {
        if (node.next >= 0 && node.channel == channel) {
          final a = node.point;
          final b = flow.nodes[node.next].point;
          final x = frame.x(a.x);
          final y = frame.y(a.y);
          final dx = frame.x(b.x) - x;
          final dy = frame.y(b.y) - y;
          final len = Math.sqrt(dx * dx + dy * dy);
          if (len < 2) continue;
          any = true;
          path.moveTo(x, y);
          path.lineTo(x + dx, y + dy);
          if (len < 24) continue;
          final u = x + dx * 0.55;
          final v = y + dy * 0.55;
          final h = dx / len;
          final k = dy / len;
          path.moveTo(u - 7 * h - 4 * k, v - 7 * k + 4 * h);
          path.lineTo(u, v);
          path.lineTo(u - 7 * h + 4 * k, v - 7 * k - 4 * h);
        }
      }
      if (any) {
        canvas.strokeTransient(path.build(), channel ? blue : Color.rgba(0.04, 0.49, 0.78, 0.85),
          channel ? 3.5 : 1.6);
      }
    }
    for (roof in (view.drainEdit?.preview ?? view.plan).building.roofs) {
      for (part in roof.trim) {
        for (run in part.runs) {
          final drop = run.discharge;
          if (drop == null) continue;
          final x = frame.x(drop.foot.x);
          final y = frame.y(drop.foot.y);
          final path = PathBuilder();
          path.moveTo(x, y);
          for (node in drop.route) path.lineTo(frame.x(node.point.x), frame.y(node.point.y));
          final reached = drop.route.length > 0 && drop.route[drop.route.length - 1].outlet;
          final ink = reached ? Color.rgba(0.0, 0.52, 0.46, 1) : Color.rgba(0.85, 0.22, 0.06, 1);
          if (drop.route.length > 0) canvas.strokeTransient(path.build(), ink, 3);
          canvas.fillRoundedRect(Rect(x - 5, y - 5, 10, 10), 2, ink);
        }
      }
    }
    final dark = t.surface.red < 0.5;
    final outletInk = dark ? Color.rgba(0.42, 0.74, 1.0, 1) : blue;
    final lowInk = dark ? Color.rgba(1.0, 0.44, 0.32, 1) : Color.rgba(0.85, 0.22, 0.06, 1);
    for (node in flow.nodes) {
      if (node.next < 0) {
        final x = frame.x(node.point.x);
        final y = frame.y(node.point.y);
        final ink = node.outlet ? outletInk : lowInk;
        canvas.fillRoundedRect(Rect(x - 9, y - 9, 18, 18), 9, ink);
        canvas.fillRoundedRect(Rect(x - 6, y - 6, 12, 12), 6, t.surfaceRaised);
        if (flow.outlets.length + flow.lows.length <= 20) {
          canvas.fillRoundedRect(Rect(x - 54, y - 30, 108, 18), 4, t.surfaceRaised);
          surface.label(canvas, fonts, (node.outlet ? "Out " : "Low ") + node.areaM2.roundTo(1) + " m²", {
            cx: x,
            cy: y - 21,
            max: 106,
            color: ink,
            size: 11
          });
        }
      }
    }
  }

  /** Edges of the cut and fill, and the retaining walls along them. */
  public function drawEarthworks(work:materia.terrain.Earthworks, survey:Bool):Void {
    final frame = view.frame;
    final path = PathBuilder();
    for (s in work.edges) {
      path.moveTo(frame.x(s.a.x), frame.y(s.a.y));
      path.lineTo(frame.x(s.b.x), frame.y(s.b.y));
    }
    canvas.strokeTransient(path.build(), Color.rgba(0.75, 0.35, 0.12, 0.9), survey ? 2 : 1);
    if (work.wallLines.length > 0) {
      final wall = PathBuilder();
      for (s in work.wallLines) {
        wall.moveTo(frame.x(s.a.x), frame.y(s.a.y));
        wall.lineTo(frame.x(s.b.x), frame.y(s.b.y));
      }
      canvas.strokeTransient(wall.build(), t.textSecondary, 3);
    }
  }

  /** Edges of the selected platform, or of the whole footprint, by how each meets the ground. */
  public function drawPlatformEdges(work:materia.terrain.Earthworks):Void {
    final frame = view.frame;
    final selectedPad = view.platformId == "" ? null : work.platforms.find(p -> p.id == view.platformId);
    final outline:Null<materia.terrain.GradeFootprint> = selectedPad == null ? work.footprint : selectedPad.shape;
    if ((!view.editingEdges && selectedPad == null) || outline == null) return;
    final fallback = selectedPad == null ? view.plan.binding.value.terrain[0].platformEdge : selectedPad.spec.edge;
    for (i in 0...outline.edges.length) {
      final e = outline.edges[i];
      final picked = view.pickedEdge == i || (view.wholeRing && view.pickedEdge >= 0
        && view.pickedEdge < outline.edges.length && outline.owners[view.pickedEdge] == outline.owners[i]);
      final color = switch outline.treatment(i, fallback) {
        case "retained": Color.rgba(0.35, 0.22, 0.61, 1);
        case "batter": Color.rgba(0.05, 0.52, 0.32, 1);
        default: Color.rgba(0.81, 0.37, 0.1, 1);
      };
      final edge = PathBuilder();
      edge.moveTo(frame.x(e.a.x), frame.y(e.a.y));
      edge.lineTo(frame.x(e.b.x), frame.y(e.b.y));
      canvas.strokeTransient(edge.build(), picked || !view.editingEdges ? t.accent : color, picked ? 6 : 3);
    }
  }

  /** The corners picked so far for a platform. */
  public function drawRingDraft():Void {
    if (view.ringIndex < 0 || view.ringDraft.length == 0) return;
    final frame = view.frame;
    final draft = PathBuilder();
    final first = view.ringDraft[0];
    draft.moveTo(frame.x(first.x), frame.y(first.y));
    for (i in 0...view.ringDraft.length) {
      final p = view.ringDraft[i];
      if (i > 0) draft.lineTo(frame.x(p.x), frame.y(p.y));
      final size = i == 0 ? 7 : 4;
      canvas.fillRoundedRect(Rect(frame.x(p.x) - size, frame.y(p.y) - size, size * 2, size * 2), size, t.accent);
    }
    if (view.ringDraft.length > 2) draft.close();
    if (view.ringDraft.length > 1) canvas.strokeTransient(draft.build(), t.accent, 2.5);
  }

  /** Check points, coloured by how far the surveyed ground is from them. */
  public function drawSurveyControls(controls:materia.arch.SurveyCheck, width:Float, height:Float):Void {
    final frame = view.frame;
    // Draw the selected point last so its label stays readable in dense surveys.
    for (pass in 0...2) {
      for (i in 0...controls.samples.length) {
        final grabbed = view.controlIndex == i;
        if (grabbed != (pass == 1)) continue;
        final p = controls.samples[i];
        final x = frame.x(p.x);
        final y = frame.y(p.y);
        if (x < -10 || y < -10 || x > width + 10 || y > height + 10) continue;
        final d = p.delta;
        final color = if (d == null) t.textSecondary else if (Math.fround(d * 10) == 0) t.success else if (d > 0)
          Color.rgba(0.82, 0.31, 0.05, 1) else t.accent;
        final radius = grabbed ? 9 : 6;
        canvas.fillRoundedRect(Rect(x - radius - 2, y - radius - 2, 2 * radius + 4, 2 * radius + 4), radius + 2,
          t.surfaceRaised);
        canvas.fillRoundedRect(Rect(x - radius, y - radius, 2 * radius, 2 * radius), radius, color);
        if (grabbed || controls.samples.length <= 30 || i == controls.worst) {
          final u = Math.max(75, Math.min(width - 75, x));
          final v = y < 38 ? y + 22 : y - 22;
          canvas.fillRoundedRect(Rect(u - 74, v - 10, 148, 20), 4, t.surfaceRaised);
          surface.label(canvas, fonts, p.label + " · " + materia.arch.SurveyCheck.difference(d), {
            cx: u,
            cy: v,
            max: 144,
            color: color,
            size: 12
          });
        }
      }
    }
  }

  /** Where drains clash with each other or with foundations; the selected issue is outlined. */
  public function drawDrainageIssues(width:Float, height:Float):Void {
    final frame = view.frame;
    final issues = (view.drainEdit?.preview ?? view.plan).building.drainageIssues;
    // Show the actual overlap, including banks that miss the centreline.
    for (concrete in [false, true]) {
      for (i in 0...issues.length) {
        final issue = issues[i];
        if (issue.volumes.length == 0 || (issue.kind == "channelFoundation") != concrete) continue;
        final color = concrete ? t.danger : t.warning;
        final issueInk = Color.rgba(color.red, color.green, color.blue, i == view.drainageIssue ? 0.85 : 0.55);
        for (piece in issue.volumes) {
          final path = PathBuilder();
          path.moveTo(frame.x(piece.poly[0].x), frame.y(piece.poly[0].y));
          for (j in 1...piece.poly.length) path.lineTo(frame.x(piece.poly[j].x), frame.y(piece.poly[j].y));
          canvas.fillTransient(path.close().build(), issueInk);
        }
      }
    }
    for (i in 0...issues.length) {
      final issue = issues[i];
      final x = frame.x(issue.x);
      final y = frame.y(issue.y);
      if (i == view.drainageIssue) {
        if (issue.from.x != issue.to.x || issue.from.y != issue.to.y) {
          final path = PathBuilder();
          path.moveTo(frame.x(issue.from.x), frame.y(issue.from.y));
          path.lineTo(frame.x(issue.to.x), frame.y(issue.to.y));
          canvas.strokeTransient(path.build(), t.warning, 4);
        }
        canvas.drawRectBorder(Rect(x - 12, y - 12, 24, 24), 2, t.warning);
      }
      if (x >= -20 && x < width && y >= 0 && y <= height - 10) badge(x + 14, y - 14);
    }
  }

  /** The building's origin on its site, with its two axes. */
  public function drawOrigin():Void {
    final frame = view.frame;
    final x = frame.x(0);
    final y = frame.y(0);
    canvas.fillRoundedRect(Rect(x - 7, y - 7, 14, 14), 7, t.surfaceRaised);
    canvas.fillRoundedRect(Rect(x - 5, y - 5, 10, 10), 5, t.accent);
    canvas.fillRect(Rect(x + 6, y - 1, 21, 2), t.accent);
    canvas.fillRect(Rect(x - 1, y - 20, 2, 14), t.accent);
  }

  // Structure

  /** Pads, raft and strip footings drawn as rectangles, under the walls. */
  public function drawFootings():Void {
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final selectedId = view.selectedId;
    final scale = frame.view.scale;
    final batch = surface.rectangles;
    for (pad in plan.building.pads) {
      if (pad.column.base == level.id) {
        final p = pad.footprint;
        final r = Rect(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale, (p.north - p.south) * scale);
        final active = selectedId == "hxon:" + pad.id || selectedId == "hxon:" + pad.column.id;
        canvas.fillRect(r, Color.rgba(0.34, 0.4, 0.47, 0.22));
        canvas.drawRectBorder(r, active ? 2 : 1, active ? t.accent : t.borderStrong);
      }
    }
    final raft = plan.building.raft;
    if (raft != null && raft.spec.level == level.id) {
      final active = selectedId == "hxon:" + raft.id;
      for (p in raft.footprint) {
        batch.add(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale,
          (p.north - p.south) * scale);
      }
      batch.flush(canvas,
        active ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.18) : Color.rgba(0.34, 0.4, 0.47, 0.10));
      for (p in raft.edges) {
        batch.add(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale,
          (p.north - p.south) * scale);
      }
      batch.flush(canvas,
        active ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.30) : Color.rgba(0.34, 0.4, 0.47, 0.22));
    }
    final strip = plan.building.foundation;
    if (strip != null && strip.spec.level == level.id) {
      for (p in strip.parts) {
        batch.add(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale,
          (p.north - p.south) * scale);
      }
      batch.flush(canvas,
        selectedId == "hxon:" + strip.id ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.42)
        : Color.rgba(0.34, 0.4, 0.47, 0.22));
      if (strip.risers.length > 0) {
        final steps = PathBuilder();
        for (r in strip.risers) {
          steps.moveTo(frame.x(r.west), frame.y(r.south));
          steps.lineTo(frame.x(r.east), frame.y(r.north));
        }
        canvas.strokeTransient(steps.build(), selectedId == "hxon:" + strip.id ? t.accent : t.textSecondary, 1.8);
      }
    }
  }

  /** Raft and strip footings that follow walls at an angle. */
  public function drawAngledFootings():Void {
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final strip = plan.building.foundation;
    final raft = plan.building.raft;
    if (raft != null && raft.spec.level == level.id && raft.polygon != null) {
      final activeMat = view.selectedId == "hxon:" + raft.id;
      for (shape in [raft.polygon.deck, raft.polygon.rim]) {
        if (shape != null) {
          final path = PathBuilder();
          for (ring in shape.rings) {
            path.moveTo(frame.x(ring[0].x), frame.y(ring[0].y));
            for (i in 1...ring.length) path.lineTo(frame.x(ring[i].x), frame.y(ring[i].y));
            path.close();
          }
          final alpha = shape == raft.polygon.deck ? 0.12 : 0.28;
          canvas.fillTransient(path.build(), activeMat ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, alpha)
            : Color.rgba(0.34, 0.4, 0.47, alpha));
        }
      }
    }
    if (strip != null && strip.spec.level == level.id && strip.profiles.length > 0) {
      final paths = PathBuilder();
      for (ring in strip.profiles) {
        paths.moveTo(frame.x(ring[0].x), frame.y(ring[0].y));
        for (i in 1...ring.length) paths.lineTo(frame.x(ring[i].x), frame.y(ring[i].y));
        paths.close();
      }
      canvas.fillTransient(paths.build(), view.selectedId == "hxon:" + strip.id
        ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.42) : Color.rgba(0.34, 0.4, 0.47, 0.22));
    }
  }

  /** Beams over this level and columns through it. */
  public function drawFrame():Void {
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    for (b in plan.building.beams) {
      if (b.spec.level == level.id) {
        final r = Rect(frame.x(b.left), frame.y(b.south + b.sizeY()),
          b.sizeX() * frame.view.scale, b.sizeY() * frame.view.scale);
        // Overhead members may cross the centre of a room label.
        canvas.fillRect(r, view.selectedId == "hxon:" + b.spec.id
          ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.6) : Color.rgba(0.24, 0.39, 0.5, 0.36));
      }
    }
    for (c in plan.building.columns) {
      if (c.crosses(level)) {
        final w = Math.max(2, c.width * frame.view.scale);
        final h = Math.max(2, c.depth * frame.view.scale);
        final r = Rect(frame.x(c.x) - w / 2, frame.y(c.y) - h / 2, w, h);
        canvas.fillRect(r, view.selectedId == "hxon:" + c.id ? t.accent : Color.rgba(0.71, 0.46, 0.25, 1));
        canvas.drawRectBorder(r, 1, t.textPrimary);
        if (view.beamStart == c.id) canvas.drawRectBorder(Rect(r.x - 3, r.y - 3, w + 6, h + 6), 2, t.accent);
      }
    }
  }

  /** Wall lines that carry load, dashed where one is left out. */
  public function drawBearingLines():Void {
    final frame = view.frame;
    for (s in materia.arch.BearingPlan.lines(view.level)) {
      final x = frame.x(s.x);
      final y = frame.y(s.y);
      final dx = frame.x(s.endX) - x;
      final dy = frame.y(s.endY) - y;
      final length = Math.sqrt(dx * dx + dy * dy);
      if (length < 1) continue;
      final line = PathBuilder();
      final count = s.included ? 1 : (Math.max(1, Math.floor(length / 12))).toInt();
      for (i in 0...count) {
        line.moveTo(x + dx * i / count, y + dy * i / count);
        final end = (i + (s.included ? 1 : 0.6)) / count;
        line.lineTo(x + dx * end, y + dy * end);
      }
      final color = s.included ? Color.rgba(0.10, 0.77, 0.66, 1) : Color.rgba(1, 0.62, 0.18, 1);
      canvas.strokeTransient(line.build(), color, 4);
      for (p in [0, 1])
        canvas.fillRoundedRect(Rect(x + dx * p - 3, y + dy * p - 3, 6, 6), 3, t.surfaceRaised);
    }
  }

  // Cabinets

  /** Base/tall cabinets (solid with per-slot widths and subtle sink/hob cues) and upper wall runs (dashed overhead). */
  public function drawCabinets(width:Float, height:Float):Void {
    final frame = view.frame;
    final scale = frame.view.scale;
    for (w in view.level.walls) {
      final baseRun = w.cabinetRun;
      if (baseRun != null) {
        final area = PlanDrawing.cabinetFootprint(w, baseRun);
        final x = frame.x(area.west);
        final y = frame.y(area.north);
        final dx = (area.east - area.west) * scale;
        final dy = (area.north - area.south) * scale;
        if (!(x > width || y > height || x + dx < 0 || y + dy < 0)) {
          final box = Rect(x, y, dx, dy);
          final picked = view.selectedId == "hxon:" + w.id
            || view.selectedId.startsWith("hxon:" + w.id + ":derived:" + baseRun.id + "/");
          final active = picked || view.hotId == w.id;
          canvas.fillRect(box, t.surface);
          if (picked) canvas.fillRect(box, Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.16));
          final line = picked ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.55) : t.border;
          final slots = PlanDrawing.cabinetSlots(w, baseRun);
          for (i in 0...slots.length) {
            final slot = slots[i];
            final sb = slot.footprint;
            final sx = frame.x(sb.west);
            final sy = frame.y(sb.north);
            final sdx = (sb.east - sb.west) * scale;
            final sdy = (sb.north - sb.south) * scale;
            if (i > 0 && slot.widthMm * scale >= 4) {
              canvas.fillRect(w.vertical ? Rect(x, sy + sdy - 0.5, dx, 1) : Rect(sx - 0.5, y, 1, dy), line);
            }
            if (sdx >= 10 && sdy >= 10) {
              switch slot.kind {
                case Sink:
                  final insetX = sdx * 0.18;
                  final insetY = sdy * 0.2;
                  canvas.drawRectBorder(Rect(sx + insetX, sy + insetY, sdx - insetX * 2, sdy - insetY * 2), 1, line);
                case Hob:
                  final insetX = sdx * 0.16;
                  final insetY = sdy * 0.18;
                  final hobRect = Rect(sx + insetX, sy + insetY, sdx - insetX * 2, sdy - insetY * 2);
                  canvas.drawRectBorder(hobRect, 1, line);
                  final r = Math.min(hobRect.width, hobRect.height) * 0.14;
                  if (r >= 1.5) {
                    for (bx in [0.3, 0.7]) {
                      for (by in [0.3, 0.7]) {
                        canvas.fillRoundedRect(Rect(hobRect.x + hobRect.width * bx - r,
                          hobRect.y + hobRect.height * by - r, r * 2, r * 2),
                          r, line);
                      }
                    }
                  }
                case Tall:
                  final cross = PathBuilder();
                  cross.moveTo(sx, sy);
                  cross.lineTo(sx + sdx, sy + sdy);
                  cross.moveTo(sx + sdx, sy);
                  cross.lineTo(sx, sy + sdy);
                  canvas.strokeTransient(cross.build(), line, 1);
                case Base | Drawer | Wall:
              }
            }
          }
          canvas.drawRectBorder(box, picked ? 2 : 1, active ? t.accent : t.textSecondary);
        }
      }

      for (wallRun in w.wallCabinetRuns) {
        final area = PlanDrawing.cabinetFootprint(w, wallRun);
        final x = frame.x(area.west);
        final y = frame.y(area.north);
        final dx = (area.east - area.west) * scale;
        final dy = (area.north - area.south) * scale;
        if (x > width || y > height || x + dx < 0 || y + dy < 0) continue;
        final picked = view.selectedId == "hxon:" + w.id
          || view.selectedId.startsWith("hxon:" + w.id + ":derived:" + wallRun.id + "/");
        final active = picked || view.hotId == w.id;
        final stroke = active ? t.accent : t.textSecondary;
        drawDashedRect(x, y, dx, dy, stroke, picked ? 1.5 : 1.0);
        final slots = PlanDrawing.cabinetSlots(w, wallRun);
        for (i in 1...slots.length) {
          final sb = slots[i].footprint;
          if (slots[i].widthMm * scale < 4) continue;
          final sx = frame.x(sb.west);
          final sy = frame.y(sb.north);
          final sdy = (sb.north - sb.south) * scale;
          if (w.vertical) drawDashedLine(x, sy + sdy, x + dx, sy + sdy, stroke, 1.0);
          else drawDashedLine(sx, y, sx, y + dy, stroke, 1.0);
        }
      }
    }
  }

  function drawDashedRect(x:Float, y:Float, dx:Float, dy:Float, color:Color, strokeWidth:Float):Void {
    drawDashedLine(x, y, x + dx, y, color, strokeWidth);
    drawDashedLine(x + dx, y, x + dx, y + dy, color, strokeWidth);
    drawDashedLine(x + dx, y + dy, x, y + dy, color, strokeWidth);
    drawDashedLine(x, y + dy, x, y, color, strokeWidth);
  }

  function drawDashedLine(x1:Float, y1:Float, x2:Float, y2:Float, color:Color, strokeWidth:Float):Void {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length < 1) return;
    final line = PathBuilder();
    final count = Math.max(1, Math.floor(length / 8)).toInt();
    for (i in 0...count) {
      line.moveTo(x1 + dx * i / count, y1 + dy * i / count);
      line.lineTo(x1 + dx * (i + 0.55) / count, y1 + dy * (i + 0.55) / count);
    }
    canvas.strokeTransient(line.build(), color, strokeWidth);
  }

  // Warnings

  /** A room's warning, in the top right corner of its clear floor: moved out over the walls as far as `label` needs. */
  public function roomBadge(floor:FloorSpan, label:Null<Rect>):Void {
    final east = view.frame.x(floor.east);
    final north = view.frame.y(floor.north);
    var inset = 12.0;
    if (label != null) {
      while (inset > 0 && east - inset - 9 < label.x + label.width
        && north + inset + 9 > label.y) {
        inset -= 3;
      }
    }
    badge(east - inset, north + inset);
  }

  public function badge(x:Float, y:Float):Void {
    canvas.fillRoundedRect(Rect(x - 9, y - 9, 18, 18), 9, t.surfaceRaised);
    canvas.fillRoundedRect(Rect(x - 7, y - 7, 14, 14), 7, t.warning);
    surface.label(canvas, fonts, "!", {cx: x, cy: y, max: 14, color: t.textPrimary, size: 12});
  }

  // Snap guides, lock-reason pills, and live stair HUD

  /** Crisp alignment guide line and provenance / lock-reason pill. */
  public function drawSnapGuide(guide:PlanSnaps.SnapGuide, width:Float, height:Float):Void {
    final frame = view.frame;
    final blocked = guide.kind == LockBlocked;
    final color = switch guide.kind {
      case WallFace, RoomEdge, Opening: t.success;
      case Axis: t.accent;
      case Grid: t.textSecondary;
      case LockBlocked: t.danger;
    };
    final pos = guide.horizontal ? frame.x(guide.coordinateMm) : frame.y(guide.coordinateMm);
    final limit = guide.horizontal ? width : height;
    if (pos >= -4 && pos <= limit + 4) {
      if (blocked) {
        final bar = guide.horizontal ? Rect(pos - 1.5, 0, 3, height) : Rect(0, pos - 1.5, width, 3);
        canvas.fillRect(bar, Color.rgba(color.red, color.green, color.blue, 0.35));
      }
      final path = PathBuilder();
      final span = guide.horizontal ? height : width;
      var cursor = 0.0;
      final dash = blocked ? 7.0 : 5.0;
      final step = blocked ? 11.0 : 9.0;
      while (cursor < span) {
        if (guide.horizontal) path.moveTo(pos, cursor).lineTo(pos, Math.min(span, cursor + dash));
        else path.moveTo(cursor, pos).lineTo(Math.min(span, cursor + dash), pos);
        cursor += step;
      }
      canvas.strokeTransient(path.build(), color, blocked ? 2.0 : 1.5);
    }
    if (guide.label == "") return;
    final iconSpace = blocked ? 16.0 : 0.0;
    final pillW = Math.min(Math.max(48.0, width - 24), 18.0 + iconSpace + guide.label.codePointCount() * 6.8);
    final pillH = 22.0;
    final cx = guide.horizontal
      ? pos.clamp(pillW / 2 + 8, Math.max(pillW / 2 + 8, width - pillW / 2 - 8))
      : Math.min(width - pillW / 2 - 10, Math.max(pillW / 2 + 10, width * 0.5));
    final cy = guide.horizontal ? 18.0
      : (pos - 18.0).clamp(pillH / 2 + 8, Math.max(pillH / 2 + 8, height - pillH / 2 - 8));
    final pill = Rect(cx - pillW / 2, cy - pillH / 2, pillW, pillH);
    canvas.fillRoundedRect(pill, 6, t.surfaceRaised);
    canvas.drawRectBorder(pill, 1.5, color);
    if (blocked) {
      final lx = pill.x + 11.0;
      final ly = cy;
      canvas.fillRoundedRect(Rect(lx - 3.5, ly - 5.5, 7, 8), 3.5, color);
      canvas.fillRoundedRect(Rect(lx - 2, ly - 4, 4, 5), 2, t.surfaceRaised);
      canvas.fillRoundedRect(Rect(lx - 5, ly - 0.5, 10, 6.5), 1.5, color);
    }
    surface.label(canvas, fonts, guide.label, {
      cx: cx + iconSpace / 2,
      cy: cy,
      max: pillW - iconSpace - 10,
      color: color,
      size: 11
    });
  }

  /** Floating stair drag HUD with live metrics and compliance tint (green compliant, amber warning, red error). */
  public function drawStairHud(stair:materia.bim.core.Stair, metrics:materia.arch.StairEdit.StairMetrics,
      headline:String,
      problem:String, width:Float, height:Float):Void {
    final frame = view.frame;
    var left = Math.POSITIVE_INFINITY;
    var right = Math.NEGATIVE_INFINITY;
    var top = Math.POSITIVE_INFINITY;
    var bottom = Math.NEGATIVE_INFINITY;
    for (p in stair.footprint) {
      left = Math.min(left, frame.x(p.x));
      right = Math.max(right, frame.x(p.east()));
      top = Math.min(top, frame.y(p.north()));
      bottom = Math.max(bottom, frame.y(p.y));
    }
    if (!Math.isFinite(left)) return;
    final tone = if (problem != "") t.danger else if (metrics.compliant) t.success else t.warning;
    final sub = if (problem != "") problem else if (!metrics.compliant && metrics.issues.length > 0) metrics.issues[0]
      else "";
    final chars = Math.max(headline.codePointCount(), sub.codePointCount());
    final boxW = Math.min(Math.max(120.0, width - 24), 26.0 + chars * 6.8);
    final boxH = sub == "" ? 24.0 : 40.0;
    final cx = ((left + right) / 2).clamp(boxW / 2 + 8, Math.max(boxW / 2 + 8, width - boxW / 2 - 8));
    final above = top - boxH / 2 - 14;
    final cy = above >= boxH / 2 + 8 ? above
      : (bottom + boxH / 2 + 14).clamp(boxH / 2 + 8, Math.max(boxH / 2 + 8, height - boxH / 2 - 8));
    final box = Rect(cx - boxW / 2, cy - boxH / 2, boxW, boxH);
    canvas.fillRoundedRect(box, 6, t.surfaceRaised);
    canvas.drawRectBorder(box, 1.5, tone);
    canvas.fillRoundedRect(Rect(box.x + 8, box.y + (sub == "" ? 8 : 7), 8, 8), 4, tone);
    surface.label(canvas, fonts, headline, {
      cx: cx + 7,
      cy: sub == "" ? cy : box.y + 11,
      max: boxW - 24,
      color: tone,
      size: 11
    });
    if (sub != "") {
      surface.label(canvas, fonts, sub, {
        cx: cx + 7,
        cy: box.y + 28,
        max: boxW - 24,
        color: problem != "" ? t.danger : t.textSecondary,
        size: 10
      });
    }
  }
}
