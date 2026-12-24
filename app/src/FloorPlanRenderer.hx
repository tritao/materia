package app;

import app.DimensionEdit.DimensionLayout;
import app.FloorPlanEdit.PlanFrame;
import app.drawing.DrawingSurface;
import archkit.DimensionLock;
import archkit.FloorMeasure.FloorSpan;
import archkit.PlanDrawing;
import bimkit.core.Space;
import bimkit.core.Storey;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;

/** Room annotations use model coordinates for placement and pixels for text clearance. */
struct RoomLabel {
  public final y:Float;
  public final showName:Bool;
  public final showArea:Bool;

  public static function place(frame:PlanFrame, span:FloorSpan, pointY:Null<Float>):RoomLabel {
    final scale = frame.view.scale;
    final centre = span.centreY();
    final height = span.depth() * scale;
    var y = frame.y(centre);
    var available = height;
    final wide = span.width() * scale > 54;
    if (pointY != null) {
      // Model Y increases upwards. A centred marker always puts the label above it.
      final above = pointY <= centre;
      final gap = 7.0;
      final distance = Math.abs(pointY - centre) * scale;
      available = height / 2 + distance - gap;
      final halfText = available > 48 && wide ? 18 : 9;
      final shift = Math.max(0, halfText + gap - distance);
      y += above ? -shift : shift;
    }
    return new RoomLabel(y, available > 20, available > 48 && wide);
  }
}

/** The preview storey can differ from the frozen drag frame. */
typedef PlanPresentation = {
  plan:archkit.Plan,
  level:Storey,
  frame:PlanFrame,
  active:Null<Space>,
  drag:Null<FloorPlanEdit>,
  entry:Null<DimensionEdit>,
  selectedId:String,
  compareTerrain:Bool,
  drainEdit:Null<archkit.DrainageEdit>,
  drainageIssue:Int,
  platformId:String,
  editingEdges:Bool,
  pickedEdge:Int,
  wholeRing:Bool,
  editingParcel:Bool,
  ringIndex:Int,
  ringDraft:Array<terrainkit.Terrain.Vertex>,
  controls:Null<archkit.SurveyCheck>,
  controlIndex:Int,
  lineDraft:Array<Int>,
  lineIndex:Int,
  editingExclusion:Bool,
  opening:Null<PlanOpening>,
  hotId:Null<String>,
  hotHandle:Null<Rect>,
  editable:Bool,
  clearMode:Bool,
  showConstraints:Bool,
  showTags:Bool,
  movingTag:String,
  tagDx:Float,
  tagDy:Float,
  grid:Bool,
  stairInset:Bool,
  floorIndex:Int,
  tool:String,
  roofPlacement:String,
  beamStart:Null<String>,
  polygonDraft:Array<{x:Int, y:Int}>,
  polygonTarget:Null<archkit.PolygonSnap>,
  objectTarget:Null<archkit.ObjectSnap>,
  transform:Null<archkit.PlanTransform>,
  wallTools:WallTools,
  guideTarget:Null<archkit.PlanGuide>,
  removingGuide:Bool,
  selectionBox:Null<archkit.TransformBox>,
  transformSnap:Null<archkit.TransformSnap.TransformOffset>,
  wallStart:Null<{x:Int, y:Int}>,
  creation:Null<PlanCreation>,
  message:String
}

/** One paint pass, independent of the editor session and input handlers. */
class FloorPlanRenderer {
  final occupied:Array<Rect> = [];
  final view:PlanPresentation;
  final surface:DrawingSurface;
  final canvas:Canvas;
  final fonts:Null<FontCollection>;
  final t:ThemeTokens;

  public function new(surface:DrawingSurface, canvas:Canvas, fonts:Null<FontCollection>, t:ThemeTokens,
      view:PlanPresentation) {
    this.surface = surface;
    this.canvas = canvas;
    this.fonts = fonts;
    this.t = t;
    this.view = view;
  }

  /** About the width of a letter of a room's name, in pixels; it errs on the wide side. */
  static inline var NAME_ADVANCE = 8.0;

  final labelBounds:Array<Rect> = [];
  /** Where each room's name and area are drawn, by room id, for its warning badge to keep clear of. */
  final roomLabelBounds = new Map<String, Rect>();

  function drawGuide(line:archkit.PlanGuide, color:Color, preview:Bool = false):Void {
    final frame = view.frame;
    final pos = line.vertical ? frame.x(line.at) : frame.y(line.at);
    if (pos < 0 || pos > (line.vertical ? frame.width : frame.height)) return;
    surface.guide(canvas, frame.view, new app.drawing.DrawingSnap.SnapTarget(line.at, 0, Guide),
      line.vertical, frame.width, frame.height, color, false, preview ? null : labelBounds);
  }

  function snapMarker(x:Float, y:Float, label:String, ink:Color):Void {
    final path = new PathBuilder();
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
        canvas.drawRectBorder(new Rect(x - 6, y - 6, 12, 12), 2, ink);
        return;
    }
    final marker = path.build();
    canvas.strokeTransient(marker, t.surfaceRaised, 4);
    canvas.strokeTransient(marker, ink, 2);
  }

  function drawEnclosures(enclosures:Array<archkit.Enclosure>, editingWall:Bool):Void {
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final clearMode = view.clearMode;
    final tint = Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.06).compositeOver(t.surfaceRaised);
    for (i in 0...enclosures.length) {
      final face = enclosures[i];
      for (p in face.parts) canvas.fillRect(new Rect(frame.x(p.west), frame.y(p.north),
        frame.x(p.east) - frame.x(p.west), frame.y(p.south) - frame.y(p.north)), tint);
      if (editingWall) continue;
      final measure = clearMode ? plan.enclosureMeasure(level, face) : null;
      final area = measure == null ? face.areaM2 : measure.areaM2;
      final perimeter = measure == null ? face.perimeterM : measure.perimeterM;
      final p = face.labelPart;
      final cx = (frame.x(p.west) + frame.x(p.east)) / 2;
      final cy = (frame.y(p.north) + frame.y(p.south)) / 2;
      final w = frame.x(p.east) - frame.x(p.west), h = frame.y(p.south) - frame.y(p.north);
      if (w < 56 || h < 32) continue;
      final full = w >= 110 && h >= 72;
      if (frame.guides.length > 0) labelBounds.push(new Rect(cx - (full ? 54 : 31), cy - (full ? 26 : 10),
        full ? 108 : 62, full ? 52 : 20));
      if (full) surface.label(canvas, fonts, "Enclosure " + (i + 1), cx, cy - 17, w - 12, t.textPrimary, 13);
      surface.label(canvas, fonts, Math.round(area * 100) / 100 + " m²", cx, cy, w - 10, t.accent, 12);
      if (full) surface.label(canvas, fonts, Math.round(perimeter * 100) / 100 + " m perimeter",
        cx, cy + 17, w - 12, t.textSecondary, 11);
    }
  }

  function drawFinish(id:String):Void {
    final parts = view.plan.building.floorFinishes.get(id);
    if (parts == null) return;
    final layers = parts[0].assembly?.layers;
    if (layers == null || layers.length == 0) return;
    final material = layers[layers.length - 1].definition;
    if (material == null) return;
    final rgb = materialkit.MaterialProperties.rgb(material);
    final tint = Color.rgba(((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255, 0.42);
    final frame = view.frame;
    for (part in parts) {
      final path = new PathBuilder();
      path.moveTo(frame.x(part.path[0].x), frame.y(part.path[0].y));
      for (i in 1...part.path.length) path.lineTo(frame.x(part.path[i].x), frame.y(part.path[i].y));
      path.close();
      canvas.fillTransient(path.build(), tint);
    }
  }

  function drawRooms(width:Float, height:Float, editingWall:Bool):Void {
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final clearMode = view.clearMode;
    final drag = view.drag;
    final active = view.active;
    final scale = frame.view.scale;
    final selectedFill = Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.16).compositeOver(t.surfaceRaised);
    for (deck in level.decks) {
      final picked = view.selectedId == "hxon:" + deck.id
        || view.selectedId.startsWith("hxon:" + deck.id + ":derived:");
      final ink = picked ? t.accent : t.textSecondary;
      final x = frame.x(deck.west), y = frame.y(deck.north);
      final w = (deck.east - deck.west) * scale, h = (deck.north - deck.south) * scale;
      canvas.fillRect(new Rect(x, y, w, h), ink);
      if (w > 2 && h > 2) canvas.fillRect(new Rect(x + 1, y + 1, w - 2, h - 2),
        picked ? selectedFill : t.surfaceRaised);
      for (p in deck.planParts()) if (p.id.contains(":derived:guard-")) {
        final a = p.path[0], b = p.path[2];
        canvas.fillRect(new Rect(frame.x(a.x), frame.y(b.y), (b.x - a.x) * scale, (b.y - a.y) * scale), ink);
      }
      if (w > 60 && h > 25) surface.label(canvas, fonts, deck.label, x + w / 2, y + h / 2, w - 12, ink, 12);
    }
    for (s in level.spaces) {
      // Preserve label and marker clearance at the clip edge.
      if (frame.x(s.east()) < -32 || frame.x(s.x) > width + 32
        || frame.y(s.y) < -32 || frame.y(s.north()) > height + 32) continue;
      final anchor = s.labelPart;
      final measure = clearMode ? plan.roomMeasure(level, s) : null;
      final strip = measure?.anchor ?? new FloorSpan(anchor.x, anchor.east(), anchor.y, anchor.north());
      final labelWidth = strip.width() * scale;
      final measuring = drag != null && drag.boundary && drag.connected.exists(s.id);
      final picked = measuring || (active != null && s.id == active.id);
      for (part in s.parts) canvas.fillRect(new Rect(frame.x(part.x), frame.y(part.north()),
        part.width * scale, part.depth * scale), picked ? selectedFill : t.surfaceRaised);
      if (!picked) drawFinish(s.id);
      final cx = frame.x(strip.centreX());
      var pointY:Null<Float> = null;
      if (picked && plan.followsWalls(s.id)) for (input in plan.binding.value.level) for (r in input.room)
        if (r.header.id == s.id) {
        final x = frame.x(r.x.amount), y = frame.y(r.y.amount);
        canvas.fillRoundedRect(new Rect(x - 5, y - 5, 10, 10), 5, t.surfaceRaised);
        canvas.fillRoundedRect(new Rect(x - 3, y - 3, 6, 6), 3, t.accent);
        if (r.x.amount >= strip.west && r.x.amount <= strip.east
          && r.y.amount >= strip.south && r.y.amount <= strip.north) pointY = r.y.amount;
      }
      for (item in s.furniture) {
        final b = item.bounds;
        final x = frame.x(b.x), y = frame.y(b.north()), w = b.width * scale, h = b.depth * scale;
        canvas.fillRect(new Rect(x, y, w, h), t.textSecondary);
        if (w > 2 && h > 2) canvas.fillRect(new Rect(x + 1, y + 1, w - 2, h - 2), t.surfaceRaised);
        if (w > 24 && h > 15) surface.label(canvas, fonts, item.label, x + w / 2, y + h / 2, w - 4, t.textPrimary, 11);
      }
      if (editingWall || (s.furniture.length > 0 && !clearMode && !picked)) continue;
      final label = RoomLabel.place(frame, strip, pointY);
      final cy = label.y, area = label.showArea;
      if (frame.guides.length > 0 && label.showName) {
        final half = Math.min(labelWidth / 2, 80);
        labelBounds.push(new Rect(cx - half, cy - (area ? 20 : 10), half * 2, area ? 40 : 20));
      }
      if (label.showName) {
        final name = plan.roomTag(s.id, plan.roomLabel(level, s));
        // A narrow room takes a smaller name before a shortened one.
        final tight = name.length * NAME_ADVANCE > labelWidth - 12;
        final space = labelWidth - (tight ? 6 : 12);
        final half = Math.min(name.length * NAME_ADVANCE, space) / 2;
        roomLabelBounds.set(s.id, new Rect(cx - half, cy - (area ? 18 : 9), half * 2, area ? 37 : 18));
        surface.label(canvas, fonts, name, cx, cy - (area ? 9 : 0), space, picked ? t.accent : t.textPrimary,
          tight ? 11 : 13);
      }
      if (area) surface.label(canvas, fonts,
        Math.round((measure == null ? s.areaM2() : measure.areaM2) * 100) / 100 + " m²", cx, cy + 10,
        labelWidth - 10, t.textSecondary, 12);
    }
  }

  function drawStair(s:bimkit.core.Stair, upper:Bool, ink:Color):Void {
    final frame = view.frame;
    final edges = new PathBuilder(), steps = new PathBuilder();
    archkit.StairDrawing.lines(s, upper, (x, y, u, v, heavy) -> {
      final path = heavy ? edges : steps;
      path.moveTo(frame.x(x), frame.y(y));
      path.lineTo(frame.x(u), frame.y(v));
    });
    canvas.strokeTransient(steps.build(), ink, 0.8);
    canvas.strokeTransient(edges.build(), ink, 1.7);
  }

  function drawRunoff(flow:terrainkit.Drainage):Void {
    final frame = view.frame;
    final blue = Color.rgba(0.03, 0.36, 0.8, 1);
    for (channel in [false, true]) {
      final path = new PathBuilder();
      var any = false;
      for (node in flow.nodes) if (node.next >= 0 && node.channel == channel) {
        final a = node.point, b = flow.nodes[node.next].point;
        final x = frame.x(a.x), y = frame.y(a.y);
        final dx = frame.x(b.x) - x, dy = frame.y(b.y) - y;
        final len = Math.sqrt(dx * dx + dy * dy);
        if (len < 2) continue;
        any = true;
        path.moveTo(x, y);
        path.lineTo(x + dx, y + dy);
        if (len < 24) continue;
        final u = x + dx * 0.55, v = y + dy * 0.55;
        final h = dx / len, k = dy / len;
        path.moveTo(u - 7 * h - 4 * k, v - 7 * k + 4 * h);
        path.lineTo(u, v);
        path.lineTo(u - 7 * h + 4 * k, v - 7 * k - 4 * h);
      }
      if (any) canvas.strokeTransient(path.build(), channel ? blue : Color.rgba(0.04, 0.49, 0.78, 0.85),
        channel ? 3.5 : 1.6);
    }
    for (roof in (view.drainEdit?.preview ?? view.plan).building.roofs) for (part in roof.trim) for (run in part.runs) {
      final drop = run.discharge;
      if (drop == null) continue;
      final x = frame.x(drop.foot.x), y = frame.y(drop.foot.y);
      final path = new PathBuilder();
      path.moveTo(x, y);
      for (node in drop.route) path.lineTo(frame.x(node.point.x), frame.y(node.point.y));
      final reached = drop.route.length > 0 && drop.route[drop.route.length - 1].outlet;
      final ink = reached ? Color.rgba(0.0, 0.52, 0.46, 1) : Color.rgba(0.85, 0.22, 0.06, 1);
      if (drop.route.length > 0) canvas.strokeTransient(path.build(), ink, 3);
      canvas.fillRoundedRect(new Rect(x - 5, y - 5, 10, 10), 2, ink);
    }
    for (node in flow.nodes) if (node.next < 0) {
      final x = frame.x(node.point.x), y = frame.y(node.point.y);
      final ink = node.outlet ? blue : Color.rgba(0.85, 0.22, 0.06, 1);
      canvas.fillRoundedRect(new Rect(x - 9, y - 9, 18, 18), 9, ink);
      canvas.fillRoundedRect(new Rect(x - 6, y - 6, 12, 12), 6, t.surfaceRaised);
      if (flow.outlets.length + flow.lows.length <= 20) {
        canvas.fillRoundedRect(new Rect(x - 54, y - 30, 108, 18), 4, t.surfaceRaised);
        surface.label(canvas, fonts, (node.outlet ? "Out " : "Low ") + Math.round(node.areaM2 * 10) / 10 + " m²", x,
          y - 21, 106, ink, 11);
      }
    }
  }

  /** Forest green on a light plan and pale mint on a dark one. */
  function contourInk(alpha:Float):Color return t.surface.red < 0.5
    ? Color.rgba(0.56, 0.86, 0.62, alpha) : Color.rgba(0.08, 0.36, 0.14, alpha);

  function drawTerrain(site:terrainkit.Terrain, editing:Bool):Void {
    final frame = view.frame;
    final ink = contourInk(editing ? 0.95 : 0.8);
    if (editing && site.faces.length <= 150) {
      final mesh = new PathBuilder();
      for (f in site.faces) {
        final a = site.vertices[f.a], b = site.vertices[f.b], c = site.vertices[f.c];
        mesh.moveTo(frame.x(a.x), frame.y(a.y));
        mesh.lineTo(frame.x(b.x), frame.y(b.y));
        mesh.lineTo(frame.x(c.x), frame.y(c.y));
        mesh.lineTo(frame.x(a.x), frame.y(a.y));
      }
      canvas.strokeTransient(mesh.build(), contourInk(0.25), 1);
    }
    if (site.contours.length > 0) {
      final path = new PathBuilder();
      final labelled:Map<Int, Bool> = [];
      for (s in site.contours) {
        final x = frame.x(s.a.x), y = frame.y(s.a.y), u = frame.x(s.b.x), v = frame.y(s.b.y);
        path.moveTo(x, y);
        path.lineTo(u, v);
        final elevation = Math.round(s.a.z + site.frame.datum);
        if (editing && !labelled.exists(elevation) && Math.abs(x - u) + Math.abs(y - v) > 85) {
          labelled.set(elevation, true);
          surface.label(canvas, fonts, (elevation / 1000) + " m", (x + u) / 2, (y + v) / 2 - 9, 90, ink, 11);
        }
      }
      canvas.strokeTransient(path.build(), ink, editing ? 1.4 : 1);
    }
    function traceLine(ids:Array<Int>, closed:Bool, color:Color, weight:Float):Void {
      if (ids.length < 2) return;
      final line = new PathBuilder();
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
      final limits = new PathBuilder();
      for (edge in site.meshLimits) {
        limits.moveTo(frame.x(edge.a.x), frame.y(edge.a.y));
        limits.lineTo(frame.x(edge.b.x), frame.y(edge.b.y));
      }
      canvas.strokeTransient(limits.build(), Color.rgba(0.06, 0.42, 0.4, 1), 2);
    }
    if (!editing || view.lineIndex != -1) traceLine(site.boundary, true, Color.rgba(0.06, 0.42, 0.4, 1), 2.5);
    for (i in 0...site.breaklines.length) if (!editing || view.editingExclusion || view.lineIndex != i)
      traceLine(site.breaklines[i], false, Color.rgba(0.49, 0.29, 0.75, 1), 2);
    final propertyLabels:Array<Rect> = [];
    final plot = site.parcel;
    if (plot != null && !view.editingParcel) {
      final border = Color.rgba(0.65, 0.31, 0.08, 0.95);
      final property = new PathBuilder(), inset = new PathBuilder();
      for (i in 0...plot.boundary.edges.length) {
        final e = plot.boundary.edges[i], b = plot.buildable.edges[i];
        final x = frame.x(e.a.x), y = frame.y(e.a.y);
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
      if (editing) for (i in 0...plot.boundary.edges.length) {
        final e = plot.boundary.edges[i];
        final x = frame.x((e.a.x + e.b.x) / 2), y = frame.y((e.a.y + e.b.y) / 2);
        final dx = frame.x(e.a.x) - frame.x(e.b.x), dy = frame.y(e.a.y) - frame.y(e.b.y);
        final wide = dx * dx + dy * dy > 120 * 120;
        final w = wide ? 102 : 26;
        final label = new Rect(x - w / 2, y - 9, w, 18);
        propertyLabels.push(label);
        canvas.fillRoundedRect(label, 4, t.surfaceRaised);
        final a = e.b.x - e.a.x, b = e.b.y - e.a.y;
        surface.label(canvas, fonts,
          '${i+1}' + (wide ? " · " + Math.fround(Math.sqrt(a * a + b * b)) / 1000 + " m" : ""),
          x, y, w, border, 11);
      }
    }
    if (!editing || view.controls != null) return;
    final drain = view.drainEdit;
    final flow = (drain?.preview ?? view.plan).building.drainage;
    if (flow != null) drawRunoff(flow);
    traceLine(view.lineDraft, view.editingExclusion || view.lineIndex == -1, t.accent, 2.5);
    for (i in 0...site.points.length) {
      final p = site.points[i], v = site.vertices[i];
      final x = frame.x(v.x), y = frame.y(v.y);
      if (x < -10 || y < -10 || x > frame.width + 10 || y > frame.height + 10) continue;
      if (drain != null && drain.next.contains(p.id))
        canvas.drawRectBorder(new Rect(x - 10, y - 10, 20, 20), 2, t.success);
      final active = drain != null ? drain.ids.contains(p.id) : view.lineIndex == -2 ? view.selectedId
        == "hxon:" + p.id : view.lineDraft.contains(i);
      final radius = active ? 7 : 5;
      canvas.fillRoundedRect(new Rect(x - radius, y - radius, radius * 2, radius * 2), radius, t.surfaceRaised);
      canvas.fillRoundedRect(new Rect(x - radius + 1, y - radius + 1, radius * 2 - 2, radius * 2 - 2), radius - 1,
        active ? t.accent : ink);
      if (active || site.points.length <= 40) {
        // Keep edge numbers legible. A selected point always shows its elevation.
        if (!active && propertyLabels.exists(r -> x + 49 > r.x && x - 49 < r.x + r.width
          && y + 25 > r.y && y + 8 < r.y + r.height)) continue;
        canvas.fillRoundedRect(new Rect(x - 49, y + 8, 98, 17), 4, t.surfaceRaised);
        surface.label(canvas, fonts, p.label + " · " + p.elevation / 1000 + " m", x, y + 16, 96,
          active ? t.accent : t.textPrimary, 11);
      }
    }
  }

  function drawCut(o:bimkit.core.Opening, symbol:archkit.PlanDrawing.OpeningSymbol, depth:Float, breadth:Float,
      rotation:Float, editable:Bool):Void {
    final frame = view.frame, scale = frame.view.scale, selectedId = view.selectedId;
    final size = o.width * scale;
    final mark = selectedId == "hxon:" + o.id || view.hotId == o.id ? t.accent : t.textSecondary;
    canvas.save();
    canvas.translate(frame.x(symbol.x), frame.y(symbol.y));
    if (rotation != 0) canvas.rotate(rotation);
    canvas.fillRect(new Rect(0, -breadth / 2, size, breadth), t.surfaceRaised);
    if (o.trim != null) o.trim.plan(o, depth, (u, v, b, d, strip) -> {
      final box = new Rect(u * scale, -(v + d) * scale, b * scale, d * scale);
      if (strip) canvas.drawRectBorder(box, 1, mark);
      else canvas.fillRect(box, mark);
    });
    final frameBreadth = o.depthIn(depth) * scale;
    if (o.sillThickness > 0) {
      final y = o.inside * (breadth / 2 + o.sillProjection * scale);
      canvas.fillRect(new Rect(0, y - 0.5, size, 1), mark);
    }
    canvas.save();
    canvas.translate(0, -o.frameCentre(depth) * scale);
    if (o.hinged()) {
      final path = new PathBuilder();
      o.sashLine(o.depthIn(depth), (x, y, u, v) -> {
        path.moveTo(x * scale, -y * scale);
        path.lineTo(u * scale, -v * scale);
      });
      canvas.strokeTransient(path.build(), mark, 2);
    } else if (o.sliding()) {
      for (i in 0...2) canvas.drawRectBorder(new Rect(o.trackStart(i) * scale,
        (i == 0 ? 0.1 : -0.4) * frameBreadth, o.clearWidth() * scale / 2, frameBreadth * 0.3), 1, mark);
    } else if (o.kind == "door") for (dir in o.swings(symbol.direction)) {
      final side = symbol.side;
      final hinge = o.hingeOffset(dir) * scale;
      final radius = o.swingRadius() * scale;
      final arc = new PathBuilder();
      arc.moveTo(hinge + dir * radius, 0);
      for (i in 1...17) {
        final angle = Math.PI * i / 32;
        arc.lineTo(hinge + dir * radius * Math.cos(angle), side * radius * Math.sin(angle));
      }
      canvas.strokeTransient(arc.build(), mark, 1);
      canvas.fillRect(new Rect(hinge - 1, side < 0 ? -radius : 0, 2, radius), mark);
    } else {
      canvas.drawRectBorder(new Rect(0, -frameBreadth / 2, size, frameBreadth), 1, mark);
      canvas.fillRect(new Rect(0, -1, size, 2), mark);
    }
    for (u in o.uprights())
      canvas.drawRectBorder(new Rect(u * scale, -frameBreadth / 2, o.frame() * scale, frameBreadth), 1, mark);
    canvas.restore();
    if (selectedId == "hxon:" + o.id || view.hotId == o.id) {
      canvas.drawRectBorder(new Rect(-2, -breadth / 2 - 2, size + 4, breadth + 4), 2, t.accent);
      if (editable && selectedId == "hxon:" + o.id) {
        final inset = Math.max(0, (24 - size) / 2);
        for (end in [-inset, size + inset]) {
          canvas.fillRoundedRect(new Rect(end - 6, -6, 12, 12), 3, t.surfaceRaised);
          canvas.fillRoundedRect(new Rect(end - 4, -4, 8, 8), 2, t.accent);
        }
      }
    }
    canvas.restore();
  }

  /** Base cabinets against their host wall, with a line between neighbouring cabinets. */
  function drawCabinets(width:Float, height:Float):Void {
    final frame = view.frame;
    final scale = frame.view.scale;
    for (w in view.level.walls) {
      final run = w.cabinetRun, area = PlanDrawing.cabinets(w);
      if (run == null || area == null) continue;
      final x = frame.x(area.west), y = frame.y(area.north);
      final dx = (area.east - area.west) * scale, dy = (area.north - area.south) * scale;
      if (x > width || y > height || x + dx < 0 || y + dy < 0) continue;
      final box = new Rect(x, y, dx, dy);
      final picked = view.selectedId == "hxon:" + w.id
        || view.selectedId.startsWith("hxon:" + w.id + ":derived:" + run.id + "/");
      final active = picked || view.hotId == w.id;
      canvas.fillRect(box, t.surface);
      if (picked) canvas.fillRect(box, Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.16));
      final step = PlanDrawing.CABINET_WIDTH * scale;
      // Narrower cabinets would merge into a solid block.
      if (step >= 4) {
        final line = picked ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.55) : t.border;
        for (i in 1...run.count)
          canvas.fillRect(w.vertical ? new Rect(x, y + dy - i * step - 0.5, dx, 1)
            : new Rect(x + i * step - 0.5, y, 1, dy), line);
      }
      canvas.drawRectBorder(box, picked ? 2 : 1, active ? t.accent : t.textSecondary);
    }
  }

  function drawWalls(width:Float, height:Float):Void {
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final selectedId = view.selectedId;
    final editable = view.editable;
    final scale = frame.view.scale;
    final batch = surface.rectangles;
    for (pad in plan.building.pads) if (pad.column.base == level.id) {
      final p = pad.footprint;
      final r = new Rect(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale, (p.north - p.south) * scale);
      final active = selectedId == "hxon:" + pad.id || selectedId == "hxon:" + pad.column.id;
      canvas.fillRect(r, Color.rgba(0.34, 0.4, 0.47, 0.22));
      canvas.drawRectBorder(r, active ? 2 : 1, active ? t.accent : t.borderStrong);
    }
    final raft = plan.building.raft;
    if (raft != null && raft.spec.level == level.id) {
      final active = selectedId == "hxon:" + raft.id;
      for (p in raft.footprint) batch.add(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale,
        (p.north - p.south) * scale);
      batch.flush(canvas,
        active ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.18) : Color.rgba(0.34, 0.4, 0.47, 0.10));
      for (p in raft.edges) batch.add(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale,
        (p.north - p.south) * scale);
      batch.flush(canvas,
        active ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.30) : Color.rgba(0.34, 0.4, 0.47, 0.22));
    }
    final strip = plan.building.foundation;
    if (strip != null && strip.spec.level == level.id) {
      for (p in strip.parts) batch.add(frame.x(p.west), frame.y(p.north), (p.east - p.west) * scale,
        (p.north - p.south) * scale);
      batch.flush(canvas,
        selectedId == "hxon:" + strip.id ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.42)
        : Color.rgba(0.34, 0.4, 0.47, 0.22));
      if (strip.risers.length > 0) {
        final steps = new PathBuilder();
        for (r in strip.risers) {
          steps.moveTo(frame.x(r.west), frame.y(r.south));
          steps.lineTo(frame.x(r.east), frame.y(r.north));
        }
        canvas.strokeTransient(steps.build(), selectedId == "hxon:" + strip.id ? t.accent : t.textSecondary, 1.8);
      }
    }
    final reference = frame.reference;
    if (reference != null) {
      for (wall in reference.walls) {
        final x = frame.x(wall.x), y = frame.y(wall.endY());
        final dx = wall.vertical ? 0 : wall.length * scale;
        final dy = wall.vertical ? wall.length * scale : 0;
        if (x > width || y > height || x + dx < -1 || y + dy < -1) continue;
        batch.add(x - 1, y - 1, dx + 2, dy + 2);
      }
      batch.flush(canvas, Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.38));
    }
    for (edge in level.boundaries) {
      final dx = (edge.x2 - edge.x1) * scale, dy = (edge.y2 - edge.y1) * scale;
      final x = frame.x(edge.x1), y = frame.y(edge.y2);
      if (x > width || y > height || x + dx < -1 || y + dy < -1) continue;
      batch.add(x, y, Math.max(dx, 1), Math.max(dy, 1));
    }
    batch.flush(canvas, t.borderStrong);
    drawCabinets(width, height);
    for (w in level.walls) {
      // Cover the antialiased edge where a trimmed end abuts another wall.
      // Keep free ends and the model coordinates of openings exact.
      final start = Math.min(1, Math.max(0, w.startTrim * scale));
      final end = Math.min(1, Math.max(0, w.endTrim * scale));
      final x = frame.x(w.left()) - (w.vertical ? 0 : start);
      final y = frame.y(w.top()) - (w.vertical ? end : 0);
      final breadth = Math.max(2, w.assembly.thickness * scale);
      final length = w.span() * scale + start + end;
      final dx = w.vertical ? breadth : length, dy = w.vertical ? length : breadth;
      // Door swings may extend into the clip even when the host is outside.
      if (w.openings.length == 0 && (x > width || y > height || x + dx < 0 || y + dy < 0)) continue;
      if (selectedId == "hxon:" + w.id || view.hotId == w.id) {
        batch.flush(canvas, t.textPrimary);
        final ink = selectedId == "hxon:" + w.id ? t.accent
          : Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.6).compositeOver(t.textPrimary);
        canvas.fillRect(new Rect(x, y, dx, dy), ink);
      } else batch.add(x, y, dx, dy);
      if (w.openings.length > 0) batch.flush(canvas, t.textPrimary);
      for (o in w.openings) {
        final symbol = PlanDrawing.symbol(w, o, plan);
        drawCut(o, symbol, w.assembly.thickness, breadth, w.vertical ? -Math.PI / 2 : 0, editable);
      }
    }
    batch.flush(canvas, t.textPrimary);
    if (view.showTags && view.tool == "Select" && view.drag == null)
      for (tag in archkit.OpeningTag.layout(plan, level, frame.x(0), frame.y(0), scale)) {
        final moving = view.movingTag == tag.id && Math.abs(view.tagDx) + Math.abs(view.tagDy) > 4;
        final cx = tag.x + (moving ? view.tagDx : 0), cy = tag.y + (moving ? view.tagDy : 0);
        if (tag.leader || moving) {
          final path = new PathBuilder();
          path.moveTo(tag.anchorX, tag.anchorY);
          path.lineTo(cx, cy);
          canvas.strokeTransient(path.build(), t.textSecondary, 1);
        }
        if (cx < -tag.width || cx > width + tag.width || cy < -tag.height || cy > height + tag.height) continue;
        final active = selectedId == "hxon:" + tag.id || view.hotId == tag.id;
        final left = cx - tag.width / 2, top = cy - tag.height / 2;
        if (view.showConstraints) occupied.push(new Rect(left, top, tag.width, tag.height));
        canvas.fillRoundedRect(new Rect(left, top, tag.width, tag.height), 4, active ? t.accent : t.borderStrong);
        if (!active) canvas.fillRoundedRect(new Rect(left + 1, top + 1, tag.width - 2, tag.height - 2), 3,
          t.surfaceRaised);
        surface.label(canvas, fonts, tag.text, cx, cy, tag.width - 2, active ? t.textOnAccent : t.textSecondary, 11);
      }
  }

  function drawConstraints(level:bimkit.core.Storey):Void {
    final frame = view.frame;
    final index = view.plan.constraints();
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
      final size = 10 + 7 * text.length;
      // Try the opposite side before hiding a crowded badge. Tags stay put.
      for (side in [1, -1]) {
        final cx = x + side * dx, cy = y + side * dy;
        final left = cx - size / 2, top = cy - 8;
        if (occupied.exists(r -> left < r.x + r.width + 2 && left + size + 2 > r.x
          && top < r.y + r.height + 2 && top + 18 > r.y)) continue;
        final box = new Rect(left, top, size, 16);
        occupied.push(box);
        canvas.fillRoundedRect(box, 4, t.surfaceRaised);
        surface.label(canvas, fonts, text, cx, cy, size, t.success, 11);
        return;
      }
    }
    for (room in level.spaces) {
      final span = view.plan.roomMeasure(level, room).anchor;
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

  function drawOpeningAlignment(width:Float, height:Float):Void {
    final frame = view.frame;
    final reference = frame.reference;
    if (reference == null || !view.selectedId.startsWith("hxon:")) return;
    final link = archkit.OpeningAlignment.find(view.plan, view.selectedId.substr("hxon:".length));
    if (link == null) return;
    for (wall in reference.walls) for (cut in wall.openings) if (cut.id == link.driver) {
      final side = archkit.OpeningAlignment.driverSide(link);
      final start = (wall.vertical ? wall.y : wall.x) * 1.0 + cut.along;
      final cross = wall.vertical ? wall.x : wall.y;
      final at = start + archkit.OpeningAlignment.inset(side, cut.width) + link.offset.amount;
      final mark = new app.drawing.DrawingSnap.SnapTarget(at, cross, Alignment);
      surface.guide(canvas, frame.view, mark, !wall.vertical, width, height, t.success);
      final span = cut.width * frame.view.scale;
      final rect = wall.vertical ? new Rect(frame.x(cross) - 1, frame.y(start + cut.width), 2, span)
        : new Rect(frame.x(start), frame.y(cross) - 1, span, 2);
      canvas.fillRect(rect, t.success);
      return;
    }
  }

  function drawOpening(opening:PlanOpening, width:Float, height:Float):Void {
    final frame = view.frame;
    final wall = opening.wall;
    final scale = frame.view.scale;
    final ink = opening.problem == "" ? t.accent : t.danger;
    final mark = opening.mark;
    if (mark != null && view.drag == null)
      surface.guide(canvas, frame.view, mark, !wall.vertical, width, height,
        opening.problem == "" ? t.success : t.danger);
    final x = frame.x(wall.x), y = frame.y(wall.y);
    final half = Math.max(1, wall.assembly.thickness * scale / 2);
    final cross = wall.vertical ? x : y;
    final extent = wall.vertical ? width : height;
    var outside = opening.labelOffset(frame) > 0;
    if (view.tool == "Select") for (cut in wall.openings) {
      if (cut.kind != "door" || view.selectedId != "hxon:" + cut.id) continue;
      final positive = PlanDrawing.symbol(wall, cut, view.plan).side < 0;
      if (positive ? cross + half + 32 < extent : cross - half - 32 > 0) outside = positive;
    }
    final offset = (outside ? 1 : -1) * (half + 22);
    canvas.save();
    canvas.translate(x, y);
    if (wall.vertical) canvas.rotate(-Math.PI / 2);
    final positions:Array<Float> = opening.offsets.length == 0
      ? [opening.along] : [for (at in opening.offsets) at * 1.0];
    if (view.tool != "Select" || opening.problem != "") for (at in positions) {
      final left = Math.min(at, at + opening.width) * scale;
      final r = new Rect(left, -half, Math.max(3, Math.abs(opening.width) * scale), half * 2);
      canvas.fillRect(r, Color.rgba(ink.red, ink.green, ink.blue, 0.45));
      canvas.drawRectBorder(r, 2, ink);
    }
    if (opening.problem == "") {
      canvas.translate(0, offset);
      var start = 0.0;
      for (at in positions) {
        for (mm in [at - start, opening.width]) {
          surface.dimension(canvas, fonts, mm * scale, '${mm}', ink, t.surfaceSunken, outside, true);
          canvas.translate(mm * scale, 0);
        }
        start = at + opening.width;
      }
      surface.dimension(canvas, fonts, (wall.length - start) * scale, '${wall.length-start}', ink, t.surfaceSunken,
        outside, true);
    }
    canvas.restore();
  }

  function drawGrip(r:Rect, linked:Bool):Void {
    canvas.fillRoundedRect(r, 5, t.surfaceRaised);
    canvas.fillRoundedRect(new Rect(r.x + 1, r.y + 1, r.width - 2, r.height - 2), 4, linked ? t.success : t.accent);
    final cx = r.x + r.width / 2, cy = r.y + r.height / 2;
    for (offset in [-2, 2]) {
      final line = r.width > r.height ? new Rect(cx - 5, cy + offset - 1, 10, 2)
        : new Rect(cx + offset - 1, cy - 5, 2, 10);
      canvas.fillRect(line, t.textOnAccent);
    }
  }

  function drawDimensions(width:Float, height:Float, measured:Null<archkit.FloorMeasure>, bounds:FloorSpan):Void {
    final frame = view.frame;
    final scale = frame.view.scale;
    final active = view.active;
    final spans = measured?.clear;
    final anchor = measured?.anchor;
    final dim = active == null ? t.textSecondary : t.accent;
    if (spans != null && anchor != null) {
      // Mark the section endpoints without drawing through the label or the room point.
      final cx = frame.x(anchor.centreX()), cy = frame.y(anchor.centreY());
      final length = Math.min(13, Math.min(spans.width(), spans.depth()) * scale / 3);
      canvas.fillRect(new Rect(frame.x(spans.west), cy - 1, length, 2), t.accent);
      canvas.fillRect(new Rect(frame.x(spans.east) - length, cy - 1, length, 2), t.accent);
      canvas.fillRect(new Rect(cx - 1, frame.y(spans.north), 2, length), t.accent);
      canvas.fillRect(new Rect(cx - 1, frame.y(spans.south) - length, 2, length), t.accent);
    }
    if (view.clearMode ? spans == null : view.level.spaces.length == 0 && view.level.walls.length == 0) return;
    final section = spans ?? bounds;
    final layout = DimensionLayout.place(frame, view.level, section);
    final widthLock = spans != null && active != null && DimensionLock.has(view.plan, active.id, true);
    final depthLock = spans != null && active != null && DimensionLock.has(view.plan, active.id, false);
    final dx = section.width(), dy = section.depth();
    canvas.save();
    canvas.translate(frame.x(section.west), layout.widthY);
    surface.dimension(canvas, fonts, dx * scale, '${dx}' + (widthLock ? " L" : ""), dim, t.surfaceSunken);
    canvas.restore();
    canvas.save();
    canvas.translate(layout.depthX, frame.y(section.south));
    canvas.rotate(-Math.PI / 2);
    surface.dimension(canvas, fonts, dy * scale, '${dy}' + (depthLock ? " L" : ""), dim, t.surfaceSunken,
      layout.onRight);
    canvas.restore();
  }

  function drawChain(chain:Array<PlanDimension>):Void {
    for (item in chain) {
      canvas.save();
      canvas.translate(item.x, item.y);
      if (!item.horizontal) canvas.rotate(-Math.PI / 2);
      final locked = item.locked();
      final editing = view.entry?.dimension;
      final span = item.length * view.frame.view.scale;
      final hide = editing != null && editing.target == item.target && editing.kind == item.kind;
      final suffix = !locked ? "" : switch item.positionLock() {
        case "centred": " M";
        case "centreOffset", "centreEnd": " C";
        default: " L";
      };
      final label = hide ? "" : '${item.length}' + (locked && span >= 42 ? suffix : "");
      surface.dimension(canvas, fonts, span, label, locked ? t.success : t.accent, t.surfaceSunken, item.reverse, true);
      canvas.restore();
    }
  }

  function drawPolygonLabel(item:PlanDimension):Void {
    final angle = item.polygon;
    if (angle == null) return;
    final frame = view.frame;
    final locked = item.locked(), ink = locked ? t.success : t.accent;
    if (item.kind == "wallAngle") {
      final radius = Math.min(34.0, angle.reach * frame.view.scale * 0.32);
      final x = frame.x(angle.wall.start.x), y = frame.y(angle.wall.start.y);
      final arc = new PathBuilder();
      arc.moveTo(x + radius * Math.cos(angle.reference), y - radius * Math.sin(angle.reference));
      for (i in 1...49) {
        final a = angle.reference + angle.sweep * i / 48;
        arc.lineTo(x + radius * Math.cos(a), y - radius * Math.sin(a));
      }
      canvas.strokeTransient(arc.build(), ink, 1.5);
    }
    final activeEntry = view.entry;
    if (activeEntry != null && activeEntry.dimension.kind == item.kind) return;
    final width = item.labelWidth();
    canvas.fillRoundedRect(new Rect(item.x - width / 2, item.y - 11, width, 22), 5, t.surfaceRaised);
    if (locked) {
      final x = item.x - width / 2 + 11, y = item.y;
      canvas.fillRoundedRect(new Rect(x - 3.5, y - 6, 7, 9), 3.5, ink);
      canvas.fillRoundedRect(new Rect(x - 2, y - 4.5, 4, 6), 2, t.surfaceRaised);
      canvas.fillRoundedRect(new Rect(x - 5, y - 1, 10, 7), 1.5, ink);
    }
    surface.label(canvas, fonts, '${item.length}' + item.unit(), item.x + (locked ? 8 : 0), item.y,
      width - (locked ? 20 : 4), ink, 12);
  }

  /** Keep the value upright even when the dimension line runs north. */
  function temporaryDimension(horizontal:Bool, a:Int, b:Int, across:Float, alongWall:Bool,
      active:Bool, input:String, invalid:Bool):Void {
    final frame = view.frame;
    final mm = Math.abs(b * 1.0 - a);
    final span = mm * frame.view.scale;
    if (span < 1 && input == "") return;
    final low = Math.min(a, b);
    final lift = alongWall ? 26.0 : 0.0;
    final x = horizontal ? frame.x(low) : frame.x(across) - lift;
    final y = horizontal ? frame.y(across) - lift : frame.y(low);
    final color = invalid ? t.danger : active ? t.accent : t.textSecondary;
    canvas.save();
    canvas.translate(x, y);
    if (!horizontal) canvas.rotate(-Math.PI / 2);
    surface.dimension(canvas, fonts, span, "", color, t.surfaceSunken, false, true);
    canvas.restore();
    final text = input == "" ? mm + " mm" : input;
    final size = 16 + text.length * 7;
    // At overview zoom omit secondary values that would overlap the wall.
    if (!active && span < (horizontal ? size + 8 : 30)) return;
    final cx = horizontal ? x + span / 2 : x;
    final cy = horizontal ? y : y - span / 2;
    final bx = Math.max(size / 2 + 2, Math.min(frame.width - size / 2 - 2, cx));
    final by = Math.max(12, Math.min(frame.height - 12, cy));
    canvas.fillRoundedRect(new Rect(bx - size / 2, by - 10, size, 20), 4, active ? color : t.surfaceRaised);
    surface.label(canvas, fonts, text, bx, by, size - 4, active ? t.textOnAccent : color, 12);
  }

  function drawEntry(entry:DimensionEdit, width:Float, height:Float):Void {
    final item = entry.dimension;
    final scale = view.frame.view.scale;
    var axis = item.axis(scale);
    var lift = 0.0;
    if (item.position != null) {
      final mm = entry.input == ""
        || entry.problem != "" ? entry.distance() : Float.parse(entry.input).unwrapOr(Math.NaN);
      axis = axis.resized(mm * scale, item.kind == "end");
      canvas.save();
      canvas.translate(axis.x, axis.y);
      if (!axis.horizontal) canvas.rotate(-Math.PI / 2);
      surface.dimension(canvas, fonts, axis.span, "", t.accent, t.surfaceSunken, item.reverse, true);
      canvas.restore();
      lift = (item.reverse ? 1 : -1) * (axis.horizontal ? 22 : 56);
    }
    final x = Math.max(50, Math.min(width - 50, axis.centreX() + (axis.horizontal ? 0 : lift)));
    final y = Math.max(14, Math.min(height - 44, axis.centreY() + (axis.horizontal ? lift : 0)));
    final value = entry.input == "" ? '${entry.distance()}' : entry.input;
    canvas.fillRoundedRect(new Rect(x - 48, y - 12, 96, 24), 4, entry.problem == "" ? t.accent : t.danger);
    surface.label(canvas, fonts, value + item.unit() + (entry.locked ? " L" : ""), x, y, 92, t.textOnAccent, 12);
  }

  public function paint(width:Float, height:Float):Void {
    final frame = view.frame;
    final scale = frame.view.scale;
    final plan = view.plan;
    final level = view.level;
    final active = view.active;
    final tool = view.tool;
    final entry = view.entry;
    final drag = view.drag;
    final background = new Rect(0, 0, width, height);
    canvas.fillRoundedRect(background, 6, t.surfaceSunken);
    canvas.save();
    canvas.clip(new Rect(0, 0, width, height - 30));
    if (view.grid) surface.grid(canvas, frame.view, width, height, 100, t.separator);
    final site = plan.building.terrain;
    final placing = tool == "Place";
    if (placing && site != null) {
      final pose = site.placement;
      canvas.translate(frame.x(pose.easting), frame.y(pose.northing));
      canvas.rotate(-pose.degrees * Math.PI / 180);
      canvas.translate(-frame.x(0), -frame.y(0));
    }
    final survey = tool == "Terrain";
    if (site != null && !survey && (placing || view.floorIndex == 0)) drawTerrain(site, false);
    final enclosures = plan.enclosures(view.floorIndex);
    final editingWall = view.creation?.tool == "Wall" || (drag != null && switch drag.feature {
      case WallBaseline(_, _): true;
      default: false;
    });
    drawEnclosures(enclosures, editingWall);
    for (floor in [true, false]) {
      final strip = plan.building.foundation;
      final raft = plan.building.raft;
      if (!floor && raft != null && raft.spec.level == level.id && raft.polygon != null) {
        final activeMat = view.selectedId == "hxon:" + raft.id;
        for (shape in [raft.polygon.deck, raft.polygon.rim]) if (shape != null) {
          final path = new PathBuilder();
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
      if (!floor && strip != null && strip.spec.level == level.id && strip.profiles.length > 0) {
        final paths = new PathBuilder();
        for (ring in strip.profiles) {
          paths.moveTo(frame.x(ring[0].x), frame.y(ring[0].y));
          for (i in 1...ring.length) paths.lineTo(frame.x(ring[i].x), frame.y(ring[i].y));
          paths.close();
        }
        canvas.fillTransient(paths.build(), view.selectedId == "hxon:" + strip.id
          ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.42) : Color.rgba(0.34, 0.4, 0.47, 0.22));
      }
      for (polygon in level.polygons) {
        for (part in polygon.parts) if (part.floor == floor) {
          final path = new PathBuilder();
          path.moveTo(frame.x(part.path[0].x), frame.y(part.path[0].y));
          for (i in 1...part.path.length) path.lineTo(frame.x(part.path[i].x), frame.y(part.path[i].y));
          path.close();
          final picked = view.selectedId == "hxon:" + part.id || view.hotId == part.id;
          canvas.fillTransient(path.build(), part.floor
            ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue,
            picked ? 0.18 : 0.06).compositeOver(t.surfaceRaised)
            : picked ? t.accent : t.textPrimary);
        }
        if (floor) {
          if (view.selectedId != "hxon:" + polygon.id) drawFinish(polygon.id);
          continue;
        }
        for (part in polygon.parts) for (o in part.openings) {
          final origin = part.point(o.along, 0);
          final dir = o.hinge == "end" ? -1 : 1;
          final side = plan.door(o.id)?.swing == "out" ? o.inside : -o.inside;
          drawCut(o, new archkit.PlanDrawing.OpeningSymbol(origin.x, origin.y, dir, side), part.depth,
            part.depth * frame.view.scale, -Math.atan2(part.uy(), part.ux()), false);
        }
        final cx = frame.x(polygon.center.x), cy = frame.y(polygon.center.y);
        if (frame.guides.length > 0) labelBounds.push(new Rect(cx - 75, cy - 20, 150, 40));
        surface.label(canvas, fonts, polygon.label, cx, cy - 9, 150, t.textPrimary, 13);
        surface.label(canvas, fonts, Math.round(polygon.usableM2 * 100) / 100 + " m²", cx, cy + 10, 140,
          t.textSecondary, 12);
      }
    }
    if (tool == "Polygon" && view.polygonDraft.length > 0) {
      final path = new PathBuilder();
      final points = view.polygonDraft;
      path.moveTo(frame.x(points[0].x), frame.y(points[0].y));
      for (i in 1...points.length) path.lineTo(frame.x(points[i].x), frame.y(points[i].y));
      final pick = view.polygonTarget;
      if (pick != null) path.lineTo(frame.x(pick.x), frame.y(pick.y));
      else if (points.length >= 3) path.close();
      if (points.length > 1 || pick != null) canvas.strokeTransient(path.build(), t.accent, 2);
      for (i in 0...points.length) {
        final r = i == 0 ? 6 : 4;
        canvas.fillRoundedRect(new Rect(frame.x(points[i].x) - r, frame.y(points[i].y) - r, 2 * r, 2 * r), r, t.accent);
      }
    }
    drawRooms(width, height - 30, editingWall);
    drawWalls(width, height - 30);
    for (s in plan.building.stairs) if (s.visible(level.id))
      drawStair(s, level.id == s.spec.top, (view.selectedId.startsWith("hxon:")
      && ArchitectureGeometry.sourceId(view.selectedId) == s.spec.id) || view.hotId == s.spec.id
      ? t.accent : t.textPrimary);
    for (b in plan.building.beams) if (b.spec.level == level.id) {
      final r = new Rect(frame.x(b.left), frame.y(b.south + b.sizeY()),
        b.sizeX() * frame.view.scale, b.sizeY() * frame.view.scale);
      // Overhead members may cross the centre of a room label.
      canvas.fillRect(r, view.selectedId == "hxon:" + b.spec.id
        ? Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.6) : Color.rgba(0.24, 0.39, 0.5, 0.36));
    }
    for (c in plan.building.columns) if (c.crosses(level)) {
      final w = Math.max(2, c.width * frame.view.scale), h = Math.max(2, c.depth * frame.view.scale);
      final r = new Rect(frame.x(c.x) - w / 2, frame.y(c.y) - h / 2, w, h);
      canvas.fillRect(r, view.selectedId == "hxon:" + c.id ? t.accent : Color.rgba(0.71, 0.46, 0.25, 1));
      canvas.drawRectBorder(r, 1, t.textPrimary);
      if (view.beamStart == c.id) canvas.drawRectBorder(new Rect(r.x - 3, r.y - 3, w + 6, h + 6), 2, t.accent);
    }
    final pickedWall = level.walls.find(w -> w.independent() && view.selectedId == "hxon:" + w.id);
    if (tool == "Select" && pickedWall != null && view.editable) {
      for (finish in [false, true]) {
        final sx = frame.x(finish ? pickedWall.endX() : pickedWall.x);
        final sy = frame.y(finish ? pickedWall.endY() : pickedWall.y);
        canvas.fillRoundedRect(new Rect(sx - 7, sy - 7, 14, 14), 3, t.surfaceRaised);
        canvas.fillRoundedRect(new Rect(sx - 5, sy - 5, 10, 10), 2, t.accent);
      }
    }
    if (tool == "Join") for (seam in archkit.WallEdit.seams(level)) {
      final sx = frame.x(seam.x), sy = frame.y(seam.y);
      canvas.fillRoundedRect(new Rect(sx - 9, sy - 9, 18, 18), 9, t.surfaceRaised);
      canvas.fillRoundedRect(new Rect(sx - 6, sy - 6, 12, 12), 6, t.accent);
    }
    final west = active == null ? frame.west : active.x;
    final eastEdge = active == null ? frame.east : active.east();
    final south = active == null ? frame.south : active.y;
    final north = active == null ? frame.north : active.north();
    final measured = !view.clearMode ? null : active != null ? plan.roomMeasure(level, active)
      : level.spaces.length == 0 && enclosures.length == 1 ? plan.enclosureMeasure(level, enclosures[0]) : null;
    final spans = measured?.clear;
    final opening = view.opening;
    if (tool == "Select" && opening != null && drag == null && entry == null)
      drawOpeningAlignment(width, height - 30);
    final editingOffset = entry != null && entry.dimension.position != null;
    final chain = !editingOffset && tool == "Select"
      && drag == null ? PlanDimension.chain(plan, view.floorIndex, frame, view.selectedId, view.showTags) : [];
    final work = (view.drainEdit?.preview ?? plan).building.earthworks;
    if (survey && view.compareTerrain && work != null)
      TerrainComparison.draw(canvas, frame.view, work);
    if (site != null && survey) drawTerrain(site, true);
    if (work != null && work.edges.length > 0 && (survey || view.floorIndex == 0)) {
      final path = new PathBuilder();
      for (s in work.edges) {
        path.moveTo(frame.x(s.a.x), frame.y(s.a.y));
        path.lineTo(frame.x(s.b.x), frame.y(s.b.y));
      }
      canvas.strokeTransient(path.build(), Color.rgba(0.75, 0.35, 0.12, 0.9), survey ? 2 : 1);
      if (work.wallLines.length > 0) {
        final wall = new PathBuilder();
        for (s in work.wallLines) {
          wall.moveTo(frame.x(s.a.x), frame.y(s.a.y));
          wall.lineTo(frame.x(s.b.x), frame.y(s.b.y));
        }
        canvas.strokeTransient(wall.build(), t.textSecondary, 3);
      }
    }
    final selectedPad = work == null
      || view.platformId == "" ? null : work.platforms.find(p -> p.id == view.platformId);
    final outline:Null<terrainkit.GradeFootprint> = selectedPad == null ? work?.footprint : selectedPad.shape;
    if (survey && (view.editingEdges || selectedPad != null) && outline != null) {
      final fallback = selectedPad == null ? plan.binding.value.terrain[0].platformEdge : selectedPad.spec.edge;
      for (i in 0...outline.edges.length) {
        final e = outline.edges[i];
        final picked = view.pickedEdge == i || (view.wholeRing && view.pickedEdge >= 0
          && view.pickedEdge < outline.edges.length && outline.owners[view.pickedEdge] == outline.owners[i]);
        final color = switch outline.treatment(i, fallback) {
          case "retained": Color.rgba(0.35, 0.22, 0.61, 1);
          case "batter": Color.rgba(0.05, 0.52, 0.32, 1);
          default: Color.rgba(0.81, 0.37, 0.1, 1);
        };
        final edge = new PathBuilder();
        edge.moveTo(frame.x(e.a.x), frame.y(e.a.y));
        edge.lineTo(frame.x(e.b.x), frame.y(e.b.y));
        canvas.strokeTransient(edge.build(), picked || !view.editingEdges ? t.accent : color, picked ? 6 : 3);
      }
    }
    if (survey && view.ringIndex >= 0 && view.ringDraft.length > 0) {
      final draft = new PathBuilder();
      final first = view.ringDraft[0];
      draft.moveTo(frame.x(first.x), frame.y(first.y));
      for (i in 0...view.ringDraft.length) {
        final p = view.ringDraft[i];
        if (i > 0) draft.lineTo(frame.x(p.x), frame.y(p.y));
        final size = i == 0 ? 7 : 4;
        canvas.fillRoundedRect(new Rect(frame.x(p.x) - size, frame.y(p.y) - size, size * 2, size * 2), size, t.accent);
      }
      if (view.ringDraft.length > 2) draft.close();
      if (view.ringDraft.length > 1) canvas.strokeTransient(draft.build(), t.accent, 2.5);
    }
    final roof = tool == "Roof" ? plan.building.roofs.find(r -> r.spec.level == level.id) : null;
    if (roof != null) RoofHandles.paint(frame, roof, surface, canvas, fonts, t);
    else if (chain.length > 0) drawChain(chain);
    else if (opening != null) drawOpening(opening, width, height - 30);
    else if (!placing && !editingOffset && !editingWall) drawDimensions(width, height, measured,
      new FloorSpan(west, eastEdge, south, north));
    final labels = tool == "Select" && drag == null && level.polygons.length > 0
      ? PlanDimension.polygonLabels(plan, view.floorIndex, frame, view.selectedId) : [];
    for (item in labels) drawPolygonLabel(item);
    final corners = tool == "Select" && view.editable && entry == null
      ? PlanHandles.polygonCorners(level, view.selectedId) : [];
    for (p in corners) {
      final x = frame.x(p.x), y = frame.y(p.y);
      canvas.fillRoundedRect(new Rect(x - 6, y - 6, 12, 12), 6, t.accent);
      canvas.fillRoundedRect(new Rect(x - 4, y - 4, 8, 8), 4, t.surfaceRaised);
    }
    if (tool == "Bearing" && view.floorIndex == 0) {
      for (s in archkit.BearingPlan.lines(level)) {
        final x = frame.x(s.x), y = frame.y(s.y);
        final dx = frame.x(s.endX) - x, dy = frame.y(s.endY) - y;
        final length = Math.sqrt(dx * dx + dy * dy);
        if (length < 1) continue;
        final line = new PathBuilder();
        final count = s.included ? 1 : (Math.max(1, Math.floor(length / 12))).toInt();
        for (i in 0...count) {
          line.moveTo(x + dx * i / count, y + dy * i / count);
          final end = (i + (s.included ? 1 : 0.6)) / count;
          line.lineTo(x + dx * end, y + dy * end);
        }
        final color = s.included ? Color.rgba(0.10, 0.77, 0.66, 1) : Color.rgba(1, 0.62, 0.18, 1);
        canvas.strokeTransient(line.build(), color, 4);
        for (p in [0, 1])
          canvas.fillRoundedRect(new Rect(x + dx * p - 3, y + dy * p - 3, 6, 6), 3, t.surfaceRaised);
      }
    }
    var caption = "mm   ·   Scroll to zoom   ·   Middle drag to pan";
    if (pickedWall != null) caption = pickedWall.length + " mm  ·  Drag wall or end handles";
    var ink = t.textPrimary;
    if (active != null) {
      caption = active.width + " × " + active.depth + " mm  ·  "
        + (view.editable ? "Drag a handle" : "Resolve draft first");
      if (plan.followsWalls(active.id)) {
        if (view.editable && entry == null && drag == null)
          for (grip in PlanHandles.wallGrips(plan, view.floorIndex, frame, active)) drawGrip(grip.rect, false);
        caption = plan.roomLabel(level,
          active) + "  ·  " + Math.round(active.areaM2() * 100) / 100 + " m²  ·  Partition to divide";
      } else if (active.parts.length > 1) caption = "Room extent " + active.width + " × " + active.depth
        + " mm  ·  Edit parts in Inspector";
      else if (view.editable) {
        canvas.drawRectBorder(new Rect(frame.x(west), frame.y(north), active.width * scale, active.depth * scale),
          2, t.accent);
        if (frame.reference != null) caption = "Ctrl-click an aligned handle to link or unlink";
        for (face in PlanHandles.faces) {
          final linked = archkit.Alignment.linked(plan, active.id, face);
          if (linked) caption = "Green handle follows another floor  ·  Ctrl-click to unlink";
          drawGrip(PlanHandles.handle(frame, active, face), linked);
        }
      }
    }
    if (view.clearMode) {
      if (measured != null) caption = Math.round(measured.areaM2 * 100) / 100 + " m² usable  ·  "
        + (spans == null ? "No clear floor" : spans.width() + " × " + spans.depth() + " mm clear");
      else if (pickedWall == null) caption = "Usable area  ·  Select a room for clear spans";
    }
    if (corners.length > 0) caption = labels.length > 0
      ? "Drag a corner  ·  Click a dimension to edit  ·  L toggles its lock" : "Drag a corner to reshape the room";
    if (chain.length > 0 && opening == null) caption = "Click a dimension to edit  ·  L to lock";
    if (entry != null) {
      drawEntry(entry, width, height);
      final side = switch entry.side {
        case East: "east";
        case West: "west";
        case North: "north";
        case South: "south";
      };
      final action = !entry.dimension.canLock() ? "" : entry.locked ? "L unlocks  ·  " : "L locks  ·  ";
      caption = (entry.dimension.canFlip() ? "Move " + side + "  ·  Space flips  ·  " : "")
        + action + "Enter applies  ·  Esc cancels";
      if (entry.dimension.position != null) {
        final end = entry.dimension.kind == "end";
        final from = entry.dimension.horizontal ? (end ? "East" : "West") : (end ? "North" : "South");
        caption = entry.midpoint ? "Keep centred  ·  M releases  ·  Enter applies  ·  Esc cancels"
          : from + (entry.centre ? " to centre" : " to jamb") + (entry.locked ? "  ·  L unlock" : "  ·  L lock")
          + "  ·  M midpoint  ·  C reference  ·  Space flip  ·  Enter";
      }
      if (entry.problem != "") {
        ink = t.danger;
        caption = entry.input + entry.dimension.unit() + "  ·  " + entry.problem;
      }
    } else if (view.clearMode && spans != null) caption += "  ·  Click a dimension to edit";
    var polygonPick = view.polygonTarget;
    if (drag != null) {
      final distance = drag.input == "" ? '${drag.target - drag.origin}' : drag.input;
      final mark = drag.snap;
      final action = switch drag.feature {
        case PolygonCorner(_): "Move corner";
        case StairHandle(grip): grip.caption(drag.target - drag.origin);
        case WallBaseline(wall, finish): finish == null ? "Move wall"
          : "Length " + (wall.length + (finish ? 1.0 : -1.0) * (drag.target - drag.origin)) + " mm";
        case RoomEdge(_, _): drag.boundary ? "Move boundary" : "Resize room";
        case Aperture(_, _, finish): finish == null ? "Move opening" : "Resize opening";
      }
      caption = action + "  ·  " + distance + " mm  ·  Enter to apply";
      if (drag.feature is PolygonCorner(point)) {
        polygonPick = drag.polygonTarget;
        for (p in corners) if (p.id == point.id) {
          // A junction or dimension lock may project the requested target elsewhere.
          if (drag.problem == "" && (p.x != drag.target || p.y != drag.targetY))
            polygonPick = new archkit.PolygonSnap(Math.round(p.x), Math.round(p.y), "Constrained");
          caption = point.label + "  ·  X " + p.x + " mm  ·  Y " + p.y + " mm  ·  Esc cancels";
        }
      }
      if (mark != null) {
        ink = drag.problem == "" ? t.success : t.danger;
        surface.guide(canvas, frame.view, mark, drag.horizontal, width, height - 30, ink);
        caption = mark.label() + "  ·  " + action + "  ·  Move " + distance + " mm";
      }
      if (active != null && drag.problem == "") {
        final size = spans ?? new FloorSpan(west, eastEdge, south, north);
        final area = measured == null ? active.areaM2() : measured.areaM2;
        caption = (mark == null ? "" : mark.label() + "  ·  ") + size.width() + " × " + size.depth()
          + " mm  ·  " + Math.round(area * 100) / 100 + " m²  ·  " + distance + " mm";
      }
      if (drag.problem != "") {
        ink = t.danger;
        caption = drag.problem;
        if (corners.length > 0) {
          canvas.fillRoundedRect(new Rect(frame.x(drag.target) - 5, frame.y(drag.targetY) - 5, 10, 10), 5, ink);
        } else if (opening == null) {
          final guide = drag.horizontal
            ? new Rect(frame.x(drag.target) - 2, frame.y(north), 4, (north - south) * scale)
            : new Rect(frame.x(west), frame.y(drag.target) - 2, (eastEdge - west) * scale, 4);
          canvas.fillRect(guide, ink);
        }
      }
    }
    if (tool != "Select" && entry == null) {
      caption = switch tool {
        case "Place": "Click to place the origin · Edit rotation and floor elevation in Inspector";
        case "Stair": view.floorIndex + 1 >= plan.levels.length ? "Add a storey above before drawing stairs"
          : "Drag uphill from first riser  ·  Width / risers / headroom";
        case "Beam": view.beamStart == null ? "Click first column  ·  Width × depth in mm"
          : "Click an aligned column  ·  Click first again to cancel";
        case "Column": "Click centre  ·  Width × depth in mm  ·  Includes top storey";
        case "Wall": view.wallStart == null
          ? "Click a start point or drag a wall" : "Click the next endpoint  ·  Escape to finish";
        case "Promote": "Enter a name and click inside an enclosure";
        case "Bearing": view.floorIndex != 0
          ? "Choose the lowest storey" : "Click a wall span between junctions  ·  Esc to finish";
        case "Guides": view.removingGuide
          ? "Click a guide to remove it" : "Click to place  ·  Positive offsets go east or north";
        case "Walls": view.wallTools.hint();
        case "Transform": "Shift-drag to select · Drag to offset · R rotates · Enter applies · Esc cancels";
        case "Polygon": level.polygons.length > 0 ? "Snap to walls or corners · Enter to close · Backspace to undo"
          : "Click corners · First point or Enter to close · Backspace to undo";
        case "Room": "Drag a rectangle, or click to place the entered size";
        case "Extend": "Drag out from a room edge to add floor area";
        case "Partition": "Drag inside a room along the new wall";
        case "Split": "Click an independent wall to split it";
        case "Join": "Click a marked seam to join matching walls";
        case "Merge": "Click a shared wall to join rooms";
        case "Remove": "Remove a room, column, beam, wall or opening";
        case "Terrain": site == null ? "Create a flat site or import a survey"
          : view.controls != null ? "Terrain − control · Orange above · Blue below · Grey outside or gap · Esc closes"
          : view.drainEdit != null
          ? (view.drainEdit.index < 0 ? "Click points to toggle outlets · Enter applies · Esc cancels"
          : view.drainEdit.ids.length == 0 ? "Pick the upstream survey point · Esc cancels"
          : view.drainEdit.next.length == 0 ? "No downhill continuation · Back to revise · Enter applies"
          : "Pick a green square downhill · Enter applies · Esc cancels")
          : view.editingEdges ? "Pick an edge · Orange vertical · Green batter · Purple retained · Esc exits"
          : view.ringIndex >= 0 ? "Click corners · Click the first corner to close · Esc cancels"
          : view.editingExclusion ? "Pick survey points around the gap · Click the first point to close · Esc cancels"
          : view.lineIndex == -1 ? "Pick boundary points in order · Click the first point to close · Esc cancels"
          : view.lineIndex >= 0 ? "Pick points along the breakline · Enter applies · Esc cancels"
          : "Click to add a point  ·  Select a point to edit its coordinates in Inspector";
        case "Balcony", "Terrace": "Click an exterior wall or door · Edit dimensions in Inspector";
        case "Roof": roof == null ? "Choose a form above to cover this level"
          : view.roofPlacement != ""
          ? "Click the centre of the " + view.roofPlacement.toLowerCase() + " on one roof face"
          : roof.spec.form == "flat" ? "Select the roof to edit parapets and edge overhangs in the Inspector"
          : roof.spec.form != "hip" ? "Choose Hip to edit individual roof ends"
          : roof.ends.length == 0 ? "No exposed ends on this footprint"
          : "Click an end to toggle   ·   H  Hip   /   G  Gable";
        default: "Click a wall to place the " + tool.toLowerCase();
      };
      final anchor = view.wallStart;
      final creation = view.creation;
      if (anchor != null) canvas.fillRoundedRect(new Rect(frame.x(anchor.x) - 5, frame.y(anchor.y) - 5, 10, 10), 5,
        t.accent);
      if (creation != null) {
        final drawn = creation.outline;
        if (drawn.width > 0 && drawn.height > 0) {
          final flight = creation.stair;
          if (flight != null) drawStair(flight, false, t.accent);
          else if (creation.tool == "Stair") canvas.drawRectBorder(drawn, 2, t.danger);
          else if (creation.tool == "Partition" || creation.tool == "Wall") canvas.fillRect(drawn, t.accent);
          else canvas.drawRectBorder(drawn, 2, t.accent);
        }
        caption = creation.caption;
        final gx = creation.guideX, gy = creation.guideY;
        if (gx != null) surface.guide(canvas, frame.view, gx, true, width, height - 30, t.success);
        if (gy != null) surface.guide(canvas, frame.view, gy, false, width, height - 30, t.success);
        if (gx != null || gy != null) caption = (gx?.kind == Guide || gy?.kind == Guide ? "Guide" : gx?.kind == Midpoint
          || gy?.kind == Midpoint ? "Midpoint" : "Align")
          + "  ·  " + caption;
      }
      if (view.message != "") {
        ink = t.danger;
        caption = view.message;
      }
    } else if (view.message != "" && drag == null && entry == null) {
      ink = t.danger;
      caption = view.message;
    } else if (level.spaces.length == 0 && level.walls.length == 0 && level.polygons.length == 0
      && !plan.building.columns.exists(c -> c.crosses(level))) caption = "Choose Room or Wall to draw on this level";
    if (entry == null && opening != null && (view.message == "" || drag != null || tool != "Select")) {
      final mark = opening.mark;
      ink = opening.problem == "" ? t.textPrimary : t.danger;
      final count = opening.offsets.length;
      if (count > 0) {
        final gap = (opening.wall.length - count * opening.width) / (count + 1);
        final range = Math.floor(gap) == Math.ceil(gap) ? '${gap}' : Math.floor(gap) + "–" + Math.ceil(gap);
        caption = count + " × " + opening.width + " mm  ·  Gaps " + range + " mm including ends  ·  Click to place";
      } else caption = opening.problem != "" ? opening.problem : (mark == null ? "" : mark.label() + "  ·  ")
        + "Offset " + opening.along + " mm  ·  Width " + opening.width + " mm  ·  End " + opening.remaining() + " mm";
    }
    if (tool == "Select" && view.editable && entry == null) {
      final grips = StairGrip.list(plan, frame, view.selectedId);
      for (grip in grips) drawGrip(grip.rect, grip.field == "layout");
      if (grips.length > 0 && drag == null && view.message == "") {
        caption = "Drag blue handles to resize" + (grips.length > 2 ? "  ·  Drag green across centre to flip" : "");
        final hovered = view.hotHandle;
        for (grip in grips) if (hovered != null && hovered.x == grip.rect.x && hovered.y == grip.rect.y)
          caption = grip.caption(0);
      }
    }
    if (view.stairInset && width >= 520 && height >= 340 && (tool == "Select" || tool == "Stair")) {
      final selected = tool == "Select" && view.selectedId.startsWith("hxon:")
        ? plan.building.stairs.find(s -> s.spec.id == ArchitectureGeometry.sourceId(view.selectedId)
        && s.visible(level.id)) : null;
      final stair = tool == "Select" ? selected : view.creation?.stair;
      if (stair != null) {
        final w = Math.min(232.0, width * 0.32), h = Math.min(190.0, height * 0.34);
        final boxes = [for (x in [10.0, width - w - 10]) for (y in [10.0, height - h - 40]) new Rect(x, y, w, h)];
        var box = boxes[0], best = -1.0;
        for (candidate in boxes) {
          var distance = Math.POSITIVE_INFINITY;
          for (p in stair.footprint) {
            final dx = Math.max(0, Math.max(frame.x(p.x) - candidate.x - w, candidate.x - frame.x(p.east())));
            final dy = Math.max(0, Math.max(frame.y(p.north()) - candidate.y - h, candidate.y - frame.y(p.y)));
            distance = Math.min(distance, dx * dx + dy * dy);
          }
          // Prefer an empty corner to a more distant one that hides a door or window.
          for (wall in level.walls) for (o in wall.openings) {
            final at = o.along + o.width / 2;
            final x = frame.x(wall.x + (wall.vertical ? 0.0 : at));
            final y = frame.y(wall.y + (wall.vertical ? at : 0.0));
            final margin = o.width * scale / 2;
            if (x >= candidate.x - margin && x <= candidate.x + w + margin
              && y >= candidate.y - margin && y <= candidate.y + h + margin) distance *= 0.01;
          }
          if (distance > best) {
            best = distance;
            box = candidate;
          }
        }
        if (best > 0) StairPreview.paint(stair, canvas, t, box);
      }
    }
    if (view.showConstraints && tool == "Select" && entry == null && drag == null)
      drawConstraints(level);
    final hot = view.hotHandle;
    if (hot != null && drag == null && entry == null && view.editable)
      canvas.drawRectBorder(new Rect(hot.x - 3, hot.y - 3, hot.width + 6, hot.height + 6), 2, t.accent);
    if (tool == "Select" && entry == null && drag == null && view.message == "") {
      final checks = plan.warnings(level);
      if (checks.count > 0) {
        final hovered = view.hotId;
        var reason = hovered == null ? null : checks.get(hovered);
        for (room in level.spaces) {
          final issue = checks.get(room.id);
          if (issue == null) continue;
          final span = plan.roomMeasure(level, room).anchor;
          if (span != null) roomBadge(span, roomLabelBounds.get(room.id));
          if (hovered != null && level.slabs.exists(panel -> panel.id == hovered && panel.space.id == room.id))
            reason = issue;
        }
        for (wall in level.walls) for (cut in wall.openings) if (checks.get(cut.id) != null) {
          final centre = cut.along + cut.width / 2;
          badge(frame.x(wall.x + (wall.vertical ? 0.0 : centre)), frame.y(wall.y + (wall.vertical ? centre : 0.0)));
        }
        if (reason == null && active != null) reason = checks.get(active.id);
        if (reason == null
          && view.selectedId.startsWith("hxon:")) reason = checks.get(view.selectedId.substr("hxon:".length));
        if (reason != null || (active == null && pickedWall == null && opening == null && chain.length == 0)) {
          caption = reason
            ?? (checks.count + (checks.count == 1 ? " warning" : " warnings") + " on this level  ·  Hover for details");
          if (caption == "No clear entrance" && width >= 350) caption += "  ·  Add or clear a door";
          canvas.restore();
          badge(15, height - 14);
          surface.label(canvas, fonts, caption, width / 2 + 12, height - 14, width - 32, ink);
          return;
        }
      }
    }
    if (tool == "Walls") {
      final first = view.wallTools.source, draft = view.wallTools.preview;
      function segment(x:Int, y:Int, ex:Int, ey:Int, color:Color):Void {
        final left = frame.x(x), top = frame.y(ey);
        canvas.fillRect(new Rect(left - 2, top - 2, frame.x(ex) - left + 4, frame.y(y) - top + 4), color);
      }
      if (first != null) segment(first.x, first.y, first.endX(), first.endY(), t.accent);
      if (draft != null) for (line in draft.lines) segment(line.x, line.y, line.ex, line.ey, t.success);
    }
    final transform = view.transform;
    if (transform != null) {
      final instances = transform.total > 0 ? transform.total : 2;
      if (transform.total > 0 && view.message == "") caption = instances
        + " items including original · Drag or enter X,Y step · Enter applies";
      for (instance in 0...instances) {
        final preview = instance > 0;
        if (preview && transform.dx == 0 && transform.dy == 0 && transform.mirror == "" && transform.turns == 0
          && transform.alignment == "") continue;
        final color = preview ? t.success : t.accent;
        for (index in 0...transform.paths.length) {
          final points = transform.paths[index];
          final shape = new PathBuilder();
          for (i in 0...points.length) {
            final p = points[i];
            final at = preview ? transform.pathPoint(index, p) : p;
            final extra = instance > 1 ? instance - 1 : 0;
            final x = frame.x(at.x + extra * 1.0 * transform.dx), y = frame.y(at.y + extra * 1.0 * transform.dy);
            if (i == 0) shape.moveTo(x, y);
            else shape.lineTo(x, y);
          }
          if (points.length > 2) shape.close();
          final path = shape.build();
          if (points.length > 2) canvas.fillTransient(path, Color.rgba(color.red, color.green, color.blue, 0.13));
          canvas.strokeTransient(path, color, points.length > 2 ? 2 : 4);
        }
      }
    }
    final box = view.selectionBox;
    if (box != null && transform != null) {
      final color = box.crossing ? t.success : t.accent;
      final rect = new Rect(frame.x(box.left), frame.y(box.top),
        frame.x(box.right) - frame.x(box.left), frame.y(box.bottom) - frame.y(box.top));
      canvas.fillRect(rect, Color.rgba(color.red, color.green, color.blue, 0.10));
      canvas.drawRectBorder(rect, 1.5, color);
      caption = (box.crossing ? "Crossing" : "Window") + " · " + transform.ids.length + " selected";
    }
    final lineColor = Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.55);
    for (line in frame.guides) drawGuide(line, lineColor);
    final candidate = view.guideTarget;
    if (candidate != null) {
      drawGuide(candidate, view.removingGuide ? t.danger : t.success, true);
      if (view.message == "") caption = (candidate.vertical ? "X " : "Y ") + candidate.at + " mm  ·  " + caption;
    }
    final stroke = view.creation;
    if (stroke != null && stroke.tool == "Wall") {
      final horizontal = stroke.y == stroke.startY;
      temporaryDimension(horizontal, horizontal ? stroke.startX : stroke.startY,
        horizontal ? stroke.x : stroke.y, horizontal ? stroke.startY : stroke.startX, true, true,
        stroke.input, stroke.wallDistance() < 0);
    }
    if (drag != null) if (drag.feature is WallBaseline(wall, finish)) {
      final editing = drag.measureIndex;
      for (i in 0...drag.measures.length) {
        if (editing >= 0 && editing != i) continue;
        final measure = drag.measures[i];
        temporaryDimension(drag.horizontal, measure.reference, drag.target, measure.across, finish != null,
          editing == i, editing == i ? drag.input : "", drag.problem != "");
      }
      if (finish == null && drag.measures.length == 0 && drag.target != drag.origin) {
        final middle = (wall.vertical ? wall.y : wall.x) + wall.length / 2;
        temporaryDimension(drag.horizontal, drag.origin, drag.target, middle, false, true,
          (drag.target - drag.origin) + " mm", drag.problem != "");
      }
      if (drag.problem == "" && drag.measures.length > 0) {
        final kind = finish == null ? "Centre spacing" : "Total length";
        final prefix = drag.snap == null ? "" : drag.snap.label() + "  ·  ";
        caption = editing >= 0 ? kind + "  ·  Type mm or m  ·  Tab cycles  ·  Enter applies"
          : prefix + "Move " + (drag.target - drag.origin) + " mm  ·  Tab edits " + kind.toLowerCase();
      }
    }
    final target = view.creation?.objectTarget ?? view.objectTarget;
    if (target != null) {
      snapMarker(frame.x(target.x), frame.y(target.y), target.label, t.success);
      caption = target.label + "  ·  " + caption;
    }
    final snap = view.transformSnap;
    if (snap != null) {
      final gx = snap.guideX, gy = snap.guideY;
      if (gx != null) surface.guide(canvas, frame.view, new app.drawing.DrawingSnap.SnapTarget(gx.x, gx.y, Alignment),
        true, width, height - 30, t.success);
      if (gy != null) surface.guide(canvas, frame.view, new app.drawing.DrawingSnap.SnapTarget(gy.y, gy.x, Alignment),
        false, width, height - 30, t.success);
      if (gx != null && gy != null
        && (snap.label == "Endpoint" || snap.label == "Midpoint" || snap.label == "Intersection"))
        snapMarker(frame.x(gx.x), frame.y(gy.y), snap.label, t.success);
      caption = (snap.label == "" ? "Free" : snap.label) + " · ΔX " + snap.dx + " mm · ΔY " + snap.dy + " mm";
    }
    final pick = polygonPick;
    if (pick != null) {
      final invalid = drag != null && drag.problem != "";
      final color = invalid ? t.danger : pick.label == "Grid" || pick.label == "" ? t.accent : t.success;
      final gx = pick.guideX, gy = pick.guideY;
      if (gx != null) surface.guide(canvas, frame.view, new app.drawing.DrawingSnap.SnapTarget(pick.x, gx, Alignment),
        true, width, height - 30, color);
      if (gy != null) surface.guide(canvas, frame.view, new app.drawing.DrawingSnap.SnapTarget(pick.y, gy, Alignment),
        false, width, height - 30, color);
      snapMarker(frame.x(pick.x), frame.y(pick.y), pick.label, color);
      if (!invalid && pick.label != "") caption = pick.label + "  ·  " + caption;
    }
    final controls = view.controls;
    if (tool == "Terrain" && controls != null) {
      // Draw the selected point last so its label stays readable in dense surveys.
      for (pass in 0...2) for (i in 0...controls.samples.length) {
        final grabbed = view.controlIndex == i;
        if (grabbed != (pass == 1)) continue;
        final p = controls.samples[i];
        final x = frame.x(p.x), y = frame.y(p.y);
        if (x < -10 || y < -10 || x > width + 10 || y > height + 10) continue;
        final d = p.delta;
        final color = d == null ? t.textSecondary : Math.fround(d * 10) == 0 ? t.success
          : d > 0 ? Color.rgba(0.82, 0.31, 0.05, 1) : t.accent;
        final radius = grabbed ? 9 : 6;
        canvas.fillRoundedRect(new Rect(x - radius - 2, y - radius - 2, 2 * radius + 4, 2 * radius + 4), radius + 2,
          t.surfaceRaised);
        canvas.fillRoundedRect(new Rect(x - radius, y - radius, 2 * radius, 2 * radius), radius, color);
        if (grabbed || controls.samples.length <= 30 || i == controls.worst) {
          final u = Math.max(75, Math.min(width - 75, x)), v = y < 38 ? y + 22 : y - 22;
          canvas.fillRoundedRect(new Rect(u - 74, v - 10, 148, 20), 4, t.surfaceRaised);
          surface.label(canvas, fonts, p.label + " · " + archkit.SurveyCheck.difference(d), u, v, 144, color, 12);
        }
      }
    }
    if (tool == "Terrain" && controls == null && view.lineIndex == -2 && view.ringIndex < 0 && !view.editingEdges) {
      final issues = (view.drainEdit?.preview ?? plan).building.drainageIssues;
      // Show the actual overlap, including banks that miss the centreline.
      for (concrete in [false, true]) for (i in 0...issues.length) {
        final issue = issues[i];
        if (issue.volumes.length == 0 || (issue.kind == "channelFoundation") != concrete) continue;
        final color = concrete ? t.danger : t.warning;
        final issueInk = Color.rgba(color.red, color.green, color.blue, i == view.drainageIssue ? 0.85 : 0.55);
        for (piece in issue.volumes) {
          final path = new PathBuilder();
          path.moveTo(frame.x(piece.poly[0].x), frame.y(piece.poly[0].y));
          for (j in 1...piece.poly.length) path.lineTo(frame.x(piece.poly[j].x), frame.y(piece.poly[j].y));
          canvas.fillTransient(path.close().build(), issueInk);
        }
      }
      for (i in 0...issues.length) {
        final issue = issues[i];
        final x = frame.x(issue.x), y = frame.y(issue.y);
        if (i == view.drainageIssue) {
          if (issue.from.x != issue.to.x || issue.from.y != issue.to.y) {
            final path = new PathBuilder();
            path.moveTo(frame.x(issue.from.x), frame.y(issue.from.y));
            path.lineTo(frame.x(issue.to.x), frame.y(issue.to.y));
            canvas.strokeTransient(path.build(), t.warning, 4);
          }
          canvas.drawRectBorder(new Rect(x - 12, y - 12, 24, 24), 2, t.warning);
          if (view.message == "") caption = issue.message;
        }
        if (x >= -20 && x < width && y >= 0 && y <= height - 10) badge(x + 14, y - 14);
      }
    }
    if (placing && site != null) {
      final x = frame.x(0), y = frame.y(0);
      canvas.fillRoundedRect(new Rect(x - 7, y - 7, 14, 14), 7, t.surfaceRaised);
      canvas.fillRoundedRect(new Rect(x - 5, y - 5, 10, 10), 5, t.accent);
      canvas.fillRect(new Rect(x + 6, y - 1, 21, 2), t.accent);
      canvas.fillRect(new Rect(x - 1, y - 20, 2, 14), t.accent);
    }
    canvas.restore();
    surface.label(canvas, fonts, caption, width / 2, height - 14, width - 4, ink);
  }

  /** A room's warning, in the top right corner of its clear floor: moved out over the walls as far as `label` needs. */
  function roomBadge(floor:FloorSpan, label:Null<Rect>):Void {
    final east = view.frame.x(floor.east), north = view.frame.y(floor.north);
    var inset = 12.0;
    if (label != null) while (inset > 0 && east - inset - 9 < label.x + label.width
      && north + inset + 9 > label.y) inset -= 3;
    badge(east - inset, north + inset);
  }

  function badge(x:Float, y:Float):Void {
    canvas.fillRoundedRect(new Rect(x - 9, y - 9, 18, 18), 9, t.surfaceRaised);
    canvas.fillRoundedRect(new Rect(x - 7, y - 7, 14, 14), 7, t.warning);
    surface.label(canvas, fonts, "!", x, y, 14, t.textPrimary, 12);
  }
}
