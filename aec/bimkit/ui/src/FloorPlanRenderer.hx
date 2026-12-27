package bimkit.ui;

import app.core.drawing.DrawingSurface;
import archkit.DimensionLock;
import archkit.ElevationMarker;
import archkit.FloorMeasure.FloorSpan;
import archkit.PlanDrawing;
import archkit.PlanNorth;
import archkit.PlanNote;
import archkit.PlanScale;
import archkit.WallDimensions;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.ui.DimensionEdit.DimensionLayout;
import bimkit.ui.FloorPlanEdit.PlanFrame;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;

private typedef TempDimStyle = {
  final alongWall:Bool;
  final active:Bool;
  final input:String;
  final invalid:Bool;
}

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
    return RoomLabel(y, available > 20, available > 48 && wide);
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
  showNorthArrow:Bool,
  showScaleBar:Bool,
  showElevationMarkers:Bool,
  showPinnedDimensions:Bool,
  showPlanNotes:Bool,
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
  final overlays:FloorPlanOverlays;

  public function new(final surface:DrawingSurface, final canvas:Canvas, final fonts:Null<FontCollection>,
      final t:ThemeTokens,
      final view:PlanPresentation) {
    overlays = FloorPlanOverlays(surface, canvas, fonts, t, view);
  }

  /** Format a model millimetre measurement using the building's `DimensionFormat`. */
  public static function formatDimension(plan:archkit.Plan, mm:Float):String
    return plan.dimensions.value(mm);

  /** Compute screen-space north arrow polygon vertices from `PlanNorth`. */
  public static function northArrowGeometry(plan:archkit.Plan, placing:Bool, cx:Float, cy:Float,
      r:Float):Array<{
        x:Float,
        y:Float
      }>
    return PlanNorth.arrow(PlanNorth.degrees(plan, placing), cx, cy, r);

  /** Compute a graphic scale bar fitting within `maxWidth` pixels for `scale` (px/mm). */
  public static function scaleBarFor(scale:Float, maxWidth:Float):Null<PlanScale> {
    if (!scale.isFinite() || scale <= 0 || !maxWidth.isFinite() || maxWidth <= 0) return null;
    return PlanScale.fit(scale, maxWidth);
  }

  /** Compute plan-space `ElevationMarker` placements around the current level's frame bounds. */
  public static function elevationMarkersFor(plan:archkit.Plan, frame:PlanFrame):Array<ElevationMarker> {
    final scale = frame.view.scale;
    final gap = scale > 0 && scale.isFinite() ? Math.max(400.0, 32.0 / scale) : 800.0;
    return ElevationMarker.layout(plan, frame.west, frame.south, frame.east, frame.north, gap);
  }

  /** Pinned wall dimension target IDs on `levelId` via `WallDimensions`. */
  public static function pinnedWallIds(plan:archkit.Plan, levelId:String):Array<String>
    return WallDimensions.targets(plan, levelId);

  /** Authored plan notes on `level` via `PlanNote`. */
  public static function planNotesFor(plan:archkit.Plan, level:Storey):Array<PlanNote>
    return PlanNote.list(plan, level);

  /** About the width of a letter of a room's name, in pixels; it errs on the wide side. */
  static inline final NAME_ADVANCE = 8.0;

  final labelBounds:Array<Rect> = [];
  /** Where each room's name and area are drawn, by room id, for its warning badge to keep clear of. */
  final roomLabelBounds = Map<String, Rect>();

  function drawGuide(line:archkit.PlanGuide, color:Color, preview:Bool = false):Void {
    final frame = view.frame;
    final pos = line.vertical ? frame.x(line.at) : frame.y(line.at);
    if (pos < 0 || pos > (line.vertical ? frame.width : frame.height)) return;
    surface.guide(canvas, frame.view, projectkit.drawing.DrawingSnap.SnapTarget(line.at, 0, Guide),
      line.vertical, {
        width: frame.width,
        height: frame.height,
        color: color,
        marker: false,
        labels: preview ? null : labelBounds
      });
  }

  function snapMarker(x:Float, y:Float, label:String, ink:Color):Void {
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
        canvas.drawRectBorder(Rect(x - 6, y - 6, 12, 12), 2, ink);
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
      for (p in face.parts) {
        canvas.fillRect(Rect(frame.x(p.west), frame.y(p.north),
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
        labelBounds.push(Rect(cx - (full ? 54 : 31), cy - (full ? 26 : 10),
          full ? 108 : 62, full ? 52 : 20));
      }
      if (full) {
        surface.label(canvas, fonts, "Enclosure " + (i + 1), {
          cx: cx,
          cy: cy - 17,
          max: w - 12,
          color: t.textPrimary,
          size: 13
        });
      }
      surface.label(canvas, fonts, area.roundTo(2) + " m²", {
        cx: cx,
        cy: cy,
        max: w - 10,
        color: t.accent,
        size: 12
      });
      if (full) {
        surface.label(canvas, fonts, perimeter.roundTo(2) + " m perimeter", {
          cx: cx,
          cy: cy + 17,
          max: w - 12,
          color: t.textSecondary,
          size: 11
        });
      }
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
      final path = PathBuilder();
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
      final x = frame.x(deck.west);
      final y = frame.y(deck.north);
      final w = (deck.east - deck.west) * scale;
      final h = (deck.north - deck.south) * scale;
      canvas.fillRect(Rect(x, y, w, h), ink);
      if (w > 2 && h > 2) {
        canvas.fillRect(Rect(x + 1, y + 1, w - 2, h - 2),
          picked ? selectedFill : t.surfaceRaised);
      }
      for (p in deck.planParts()) {
        if (p.id.contains(":derived:guard-")) {
          final a = p.path[0];
          final b = p.path[2];
          canvas.fillRect(Rect(frame.x(a.x), frame.y(b.y), (b.x - a.x) * scale, (b.y - a.y) * scale), ink);
        }
      }
      if (w > 60 && h > 25) {
        surface.label(canvas, fonts, deck.label, {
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
        canvas.fillRect(Rect(frame.x(part.x), frame.y(part.north()),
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
              canvas.fillRoundedRect(Rect(x - 5, y - 5, 10, 10), 5, t.surfaceRaised);
              canvas.fillRoundedRect(Rect(x - 3, y - 3, 6, 6), 3, t.accent);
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
        canvas.fillRect(Rect(x, y, w, h), t.textSecondary);
        if (w > 2 && h > 2) canvas.fillRect(Rect(x + 1, y + 1, w - 2, h - 2), t.surfaceRaised);
        if (w > 24 && h > 15) {
          surface.label(canvas, fonts, item.label, {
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
        labelBounds.push(Rect(cx - half, cy - (area ? 20 : 10), half * 2, area ? 40 : 20));
      }
      if (label.showName) {
        final name = plan.roomTag(s.id, plan.roomLabel(level, s));
        // A narrow room takes a smaller name before a shortened one.
        final nameCount = name.codePointCount();
        final tight = nameCount * NAME_ADVANCE > labelWidth - 12;
        final space = labelWidth - (tight ? 6 : 12);
        final half = Math.min(nameCount * NAME_ADVANCE, space) / 2;
        roomLabelBounds.set(s.id, Rect(cx - half, cy - (area ? 18 : 9), half * 2, area ? 37 : 18));
        surface.label(canvas, fonts, name, {
          cx: cx,
          cy: cy - (area ? 9 : 0),
          max: space,
          color: picked ? t.accent : t.textPrimary,
          size: tight ? 11 : 13
        });
      }
      if (area) {
        surface.label(canvas, fonts,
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

  function drawStair(s:bimkit.core.Stair, upper:Bool, ink:Color):Void {
    final frame = view.frame;
    final edges = PathBuilder();
    final steps = PathBuilder();
    archkit.StairDrawing.lines(s, upper, (x, y, u, v, heavy) -> {
      final path = heavy ? edges : steps;
      path.moveTo(frame.x(x), frame.y(y));
      path.lineTo(frame.x(u), frame.y(v));
    });
    canvas.strokeTransient(steps.build(), ink, 0.8);
    canvas.strokeTransient(edges.build(), ink, 1.7);
  }

  function drawCut(o:bimkit.core.Opening, symbol:archkit.PlanDrawing.OpeningSymbol, depth:Float, breadth:Float,
      rotation:Float, editable:Bool):Void {
    final frame = view.frame;
    final scale = frame.view.scale;
    final selectedId = view.selectedId;
    final size = o.width * scale;
    final mark = selectedId == "hxon:" + o.id || view.hotId == o.id ? t.accent : t.textSecondary;
    canvas.save();
    canvas.translate(frame.x(symbol.x), frame.y(symbol.y));
    if (rotation != 0) canvas.rotate(rotation);
    canvas.fillRect(Rect(0, -breadth / 2, size, breadth), t.surfaceRaised);
    if (o.trim != null) {
      o.trim.plan(o, depth, (u, v, b, d, strip) -> {
        final box = Rect(u * scale, -(v + d) * scale, b * scale, d * scale);
        if (strip) canvas.drawRectBorder(box, 1, mark);
        else canvas.fillRect(box, mark);
      });
    }
    final frameBreadth = o.depthIn(depth) * scale;
    if (o.sillThickness > 0) {
      final y = o.inside * (breadth / 2 + o.sillProjection * scale);
      canvas.fillRect(Rect(0, y - 0.5, size, 1), mark);
    }
    canvas.save();
    canvas.translate(0, -o.frameCentre(depth) * scale);
    if (o.hinged()) {
      final path = PathBuilder();
      o.sashLine(o.depthIn(depth), (x, y, u, v) -> {
        path.moveTo(x * scale, -y * scale);
        path.lineTo(u * scale, -v * scale);
      });
      canvas.strokeTransient(path.build(), mark, 2);
    } else if (o.sliding()) {
      for (i in 0...2) {
        canvas.drawRectBorder(Rect(o.trackStart(i) * scale,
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
        canvas.strokeTransient(arc.build(), mark, 1);
        canvas.fillRect(Rect(hinge - 1, side < 0 ? -radius : 0, 2, radius), mark);
      }
    } else {
      canvas.drawRectBorder(Rect(0, -frameBreadth / 2, size, frameBreadth), 1, mark);
      canvas.fillRect(Rect(0, -1, size, 2), mark);
    }
    for (u in o.uprights())
      canvas.drawRectBorder(Rect(u * scale, -frameBreadth / 2, o.frame() * scale, frameBreadth), 1, mark);
    canvas.restore();
    if (selectedId == "hxon:" + o.id || view.hotId == o.id) {
      canvas.drawRectBorder(Rect(-2, -breadth / 2 - 2, size + 4, breadth + 4), 2, t.accent);
      if (editable && selectedId == "hxon:" + o.id) {
        final inset = Math.max(0, (24 - size) / 2);
        for (end in [-inset, size + inset]) {
          canvas.fillRoundedRect(Rect(end - 6, -6, 12, 12), 3, t.surfaceRaised);
          canvas.fillRoundedRect(Rect(end - 4, -4, 8, 8), 2, t.accent);
        }
      }
    }
    canvas.restore();
  }

  function drawWalls(width:Float, height:Float):Void {
    final frame = view.frame;
    final plan = view.plan;
    final level = view.level;
    final selectedId = view.selectedId;
    final editable = view.editable;
    final scale = frame.view.scale;
    final batch = surface.rectangles;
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
      batch.flush(canvas, Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.38));
    }
    for (edge in level.boundaries) {
      final dx = (edge.x2 - edge.x1) * scale;
      final dy = (edge.y2 - edge.y1) * scale;
      final x = frame.x(edge.x1);
      final y = frame.y(edge.y2);
      if (x > width || y > height || x + dx < -1 || y + dy < -1) continue;
      batch.add(x, y, Math.max(dx, 1), Math.max(dy, 1));
    }
    batch.flush(canvas, t.borderStrong);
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
        batch.flush(canvas, t.textPrimary);
        final ink = selectedId == "hxon:" + w.id ? t.accent
          : Color.rgba(t.accent.red, t.accent.green, t.accent.blue, 0.6).compositeOver(t.textPrimary);
        canvas.fillRect(Rect(x, y, dx, dy), ink);
      } else {
        batch.add(x, y, dx, dy);
      }
      if (w.openings.length > 0) batch.flush(canvas, t.textPrimary);
      for (o in w.openings) {
        final symbol = PlanDrawing.symbol(w, o, plan);
        drawCut(o, symbol, w.assembly.thickness, breadth, w.vertical ? -Math.PI / 2 : 0, editable);
      }
    }
    batch.flush(canvas, t.textPrimary);
    if (view.showTags && view.tool == "Select" && view.drag == null) {
      for (tag in archkit.OpeningTag.layout(plan, level, frame.x(0), frame.y(0), scale)) {
        final moving = view.movingTag == tag.id && Math.abs(view.tagDx) + Math.abs(view.tagDy) > 4;
        final cx = tag.x + (moving ? view.tagDx : 0);
        final cy = tag.y + (moving ? view.tagDy : 0);
        if (tag.leader || moving) {
          final path = PathBuilder();
          path.moveTo(tag.anchorX, tag.anchorY);
          path.lineTo(cx, cy);
          canvas.strokeTransient(path.build(), t.textSecondary, 1);
        }
        if (cx < -tag.width || cx > width + tag.width || cy < -tag.height || cy > height + tag.height) continue;
        final active = selectedId == "hxon:" + tag.id || view.hotId == tag.id;
        final left = cx - tag.width / 2;
        final top = cy - tag.height / 2;
        if (view.showConstraints) occupied.push(Rect(left, top, tag.width, tag.height));
        canvas.fillRoundedRect(Rect(left, top, tag.width, tag.height), 4, active ? t.accent : t.borderStrong);
        if (!active) {
          canvas.fillRoundedRect(Rect(left + 1, top + 1, tag.width - 2, tag.height - 2), 3,
            t.surfaceRaised);
        }
        surface.label(canvas, fonts, tag.text, {
          cx: cx,
          cy: cy,
          max: tag.width - 2,
          color: active ? t.textOnAccent : t.textSecondary,
          size: 11
        });
      }
    }
  }

  function drawConstraints(level:Storey):Void {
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
      final size = 10 + 7 * text.codePointCount();
      // Try the opposite side before hiding a crowded badge. Tags stay put.
      for (side in [1, -1]) {
        final cx = x + side * dx;
        final cy = y + side * dy;
        final left = cx - size / 2;
        final top = cy - 8;
        if (occupied.exists(r -> left < r.x + r.width + 2 && left + size + 2 > r.x
          && top < r.y + r.height + 2 && top + 18 > r.y)) {
          continue;
        }
        final box = Rect(left, top, size, 16);
        occupied.push(box);
        canvas.fillRoundedRect(box, 4, t.surfaceRaised);
        surface.label(canvas, fonts, text, {cx: cx, cy: cy, max: size, color: t.success, size: 11});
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
    final link = archkit.OpeningAlignment.find(view.plan, view.selectedId.removePrefix("hxon:"));
    if (link == null) return;
    for (wall in reference.walls) {
      for (cut in wall.openings) {
        if (cut.id == link.driver) {
          final side = archkit.OpeningAlignment.driverSide(link);
          final start = (wall.vertical ? wall.y : wall.x) * 1.0 + cut.along;
          final cross = wall.vertical ? wall.x : wall.y;
          final at = start + archkit.OpeningAlignment.inset(side, cut.width) + link.offset.amount;
          final mark = projectkit.drawing.DrawingSnap.SnapTarget(at, cross, Alignment);
          surface.guide(canvas, frame.view, mark, !wall.vertical, {
            width: width,
            height: height,
            color: t.success
          });
          final span = cut.width * frame.view.scale;
          final rect = wall.vertical ? Rect(frame.x(cross) - 1, frame.y(start + cut.width), 2, span)
            : Rect(frame.x(start), frame.y(cross) - 1, span, 2);
          canvas.fillRect(rect, t.success);
          return;
        }
      }
    }
  }

  function drawOpening(opening:PlanOpening, width:Float, height:Float):Void {
    final frame = view.frame;
    final wall = opening.wall;
    final scale = frame.view.scale;
    final ink = opening.problem == "" ? t.accent : t.danger;
    final mark = opening.mark;
    if (mark != null && view.drag == null) {
      surface.guide(canvas, frame.view, mark, !wall.vertical, {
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
    canvas.save();
    canvas.translate(x, y);
    if (wall.vertical) canvas.rotate(-Math.PI / 2);
    final positions:Array<Float> = opening.offsets.length == 0
      ? [opening.along] : [for (at in opening.offsets) at * 1.0];
    if (view.tool != "Select" || opening.problem != "") {
      for (at in positions) {
        final left = Math.min(at, at + opening.width) * scale;
        final r = Rect(left, -half, Math.max(3, Math.abs(opening.width) * scale), half * 2);
        canvas.fillRect(r, Color.rgba(ink.red, ink.green, ink.blue, 0.45));
        canvas.drawRectBorder(r, 2, ink);
      }
    }
    if (opening.problem == "") {
      final fmt = view.plan.dimensions;
      canvas.translate(0, offset);
      var start = 0.0;
      for (at in positions) {
        for (mm in [at - start, opening.width]) {
          surface.dimension(canvas, fonts, mm * scale, fmt.value(mm), {
            ink: ink,
            paper: t.surfaceSunken,
            reverseWitness: outside,
            chain: true
          });
          canvas.translate(mm * scale, 0);
        }
        start = at + opening.width;
      }
      surface.dimension(canvas, fonts, (wall.length - start) * scale, fmt.value(wall.length - start), {
        ink: ink,
        paper: t.surfaceSunken,
        reverseWitness: outside,
        chain: true
      });
    }
    canvas.restore();
  }

  function drawGrip(r:Rect, linked:Bool):Void {
    canvas.fillRoundedRect(r, 5, t.surfaceRaised);
    canvas.fillRoundedRect(Rect(r.x + 1, r.y + 1, r.width - 2, r.height - 2), 4, linked ? t.success : t.accent);
    final cx = r.x + r.width / 2;
    final cy = r.y + r.height / 2;
    for (offset in [-2, 2]) {
      final line = r.width > r.height ? Rect(cx - 5, cy + offset - 1, 10, 2)
        : Rect(cx + offset - 1, cy - 5, 2, 10);
      canvas.fillRect(line, t.textOnAccent);
    }
  }

  function drawDimensions(_width:Float, _height:Float, measured:Null<archkit.FloorMeasure>, bounds:FloorSpan):Void {
    final frame = view.frame;
    final scale = frame.view.scale;
    final active = view.active;
    final spans = measured?.clear;
    final anchor = measured?.anchor;
    final dim = active == null ? t.textSecondary : t.accent;
    if (spans != null && anchor != null) {
      // Mark the section endpoints without drawing through the label or the room point.
      final cx = frame.x(anchor.centreX());
      final cy = frame.y(anchor.centreY());
      final length = Math.min(13, Math.min(spans.width(), spans.depth()) * scale / 3);
      canvas.fillRect(Rect(frame.x(spans.west), cy - 1, length, 2), t.accent);
      canvas.fillRect(Rect(frame.x(spans.east) - length, cy - 1, length, 2), t.accent);
      canvas.fillRect(Rect(cx - 1, frame.y(spans.north), 2, length), t.accent);
      canvas.fillRect(Rect(cx - 1, frame.y(spans.south) - length, 2, length), t.accent);
    }
    if (view.clearMode ? spans == null : view.level.spaces.length == 0 && view.level.walls.length == 0) return;
    final section = spans ?? bounds;
    final layout = DimensionLayout.place(frame, view.level, section);
    final widthLock = spans != null && active != null && DimensionLock.has(view.plan, active.id, true);
    final depthLock = spans != null && active != null && DimensionLock.has(view.plan, active.id, false);
    final dx = section.width();
    final dy = section.depth();
    final fmt = view.plan.dimensions;
    canvas.save();
    canvas.translate(frame.x(section.west), layout.widthY);
    surface.dimension(canvas, fonts, dx * scale, fmt.value(dx) + (widthLock ? " L" : ""), {
      ink: dim,
      paper: t.surfaceSunken
    });
    canvas.restore();
    canvas.save();
    canvas.translate(layout.depthX, frame.y(section.south));
    canvas.rotate(-Math.PI / 2);
    surface.dimension(canvas, fonts, dy * scale, fmt.value(dy) + (depthLock ? " L" : ""), {
      ink: dim,
      paper: t.surfaceSunken,
      reverseWitness: layout.onRight
    });
    canvas.restore();
  }

  function drawChain(chain:Array<PlanDimension>):Void {
    final fmt = view.plan.dimensions;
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
      final label = if (hide) "" else fmt.value(item.length) + (if (locked && span >= 42) suffix else "");
      surface.dimension(canvas, fonts, span, label, {
        ink: locked ? t.success : t.accent,
        paper: t.surfaceSunken,
        reverseWitness: item.reverse,
        chain: true
      });
      canvas.restore();
    }
  }

  function drawPinnedWallDimensions(activeChain:Array<PlanDimension>):Void {
    final plan = view.plan;
    final level = view.level;
    final frame = view.frame;
    final scale = frame.view.scale;
    final fmt = plan.dimensions;
    final pinned = pinnedWallIds(plan, level.id);
    if (pinned.length == 0) return;
    final ink = t.textSecondary;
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
      canvas.save();
      canvas.translate(x + dx, y + dy);
      if (!horizontal) canvas.rotate(-Math.PI / 2);
      final cuts = wall.openings.copy();
      cuts.sort((a, b) -> std.Comparison.compare(a.along, b.along));
      if (cuts.length == 0) {
        surface.dimension(canvas, fonts, wall.length * scale, fmt.value(wall.length), {
          ink: ink,
          paper: t.surfaceSunken,
          reverseWitness: reverse,
          chain: true
        });
      } else {
        var cursor = 0.0;
        for (cut in cuts) {
          final before = cut.along - cursor;
          if (before > 0) {
            surface.dimension(canvas, fonts, before * scale, fmt.value(before), {
              ink: ink,
              paper: t.surfaceSunken,
              reverseWitness: reverse,
              chain: true
            });
            canvas.translate(before * scale, 0);
          }
          surface.dimension(canvas, fonts, cut.width * scale, fmt.value(cut.width), {
            ink: ink,
            paper: t.surfaceSunken,
            reverseWitness: reverse,
            chain: true
          });
          canvas.translate(cut.width * scale, 0);
          cursor = cut.along + cut.width;
        }
        final tail = wall.length - cursor;
        if (tail > 0) {
          surface.dimension(canvas, fonts, tail * scale, fmt.value(tail), {
            ink: ink,
            paper: t.surfaceSunken,
            reverseWitness: reverse,
            chain: true
          });
        }
      }
      canvas.restore();
    }
  }

  function drawElevationMarkers(width:Float, height:Float):Void {
    final frame = view.frame;
    final markers = elevationMarkersFor(view.plan, frame);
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
      canvas.fillTransient(tri.close().build(), t.accent);
      canvas.fillRoundedRect(Rect(cx - r, cy - r, r * 2, r * 2), r, t.accent);
      canvas.fillRoundedRect(Rect(cx - r + 1.5, cy - r + 1.5, (r - 1.5) * 2, (r - 1.5) * 2), r - 1.5,
        t.surfaceRaised);
      surface.label(canvas, fonts, marker.code, {cx: cx, cy: cy, max: r * 1.8, color: t.accent, size: 11});
    }
  }

  function drawPlanNotes(width:Float, height:Float):Void {
    final frame = view.frame;
    final notes = planNotesFor(view.plan, view.level);
    if (notes.length == 0) return;
    final textSize = 11.0;
    for (note in notes) {
      final cx = frame.x(note.x);
      final cy = frame.y(note.y);
      final boxW = Math.max(36.0, note.width(textSize));
      final boxH = 20.0;
      if (cx + boxW / 2 < -20 || cx - boxW / 2 > width + 20 || cy + boxH / 2 < -20 || cy - boxH / 2 > height + 20)
        continue;
      final active = view.selectedId == "hxon:" + note.id || view.hotId == note.id;
      final ink = active ? t.accent : t.textSecondary;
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
        canvas.strokeTransient(leader.build(), ink, 1.2);
        canvas.fillRoundedRect(Rect(tx - 3, ty - 3, 6, 6), 3, ink);
      }
      final box = Rect(cx - boxW / 2, cy - boxH / 2, boxW, boxH);
      canvas.fillRoundedRect(box, 4, t.surfaceRaised);
      canvas.drawRectBorder(box, active ? 1.5 : 1.0, active ? t.accent : t.borderStrong);
      surface.label(canvas, fonts, note.text, {
        cx: cx,
        cy: cy,
        max: boxW - 6,
        color: active ? t.accent : t.textPrimary,
        size: textSize
      });
    }
  }

  function drawNorthArrow(width:Float, height:Float, placing:Bool):Void {
    if (width < 160 || height < 120) return;
    final cx = width - 28.0;
    final cy = 28.0;
    final r = 13.0;
    canvas.fillRoundedRect(Rect(cx - r - 5, cy - r - 5, (r + 5) * 2, (r + 5) * 2), r + 5,
      Color.rgba(t.surfaceRaised.red, t.surfaceRaised.green, t.surfaceRaised.blue, 0.9));
    final pts = northArrowGeometry(view.plan, placing, cx, cy, r);
    final arrow = PathBuilder();
    arrow.moveTo(pts[0].x, pts[0].y);
    for (i in 1...pts.length) arrow.lineTo(pts[i].x, pts[i].y);
    canvas.fillTransient(arrow.close().build(), t.textPrimary);
    surface.label(canvas, fonts, "N", {cx: cx, cy: cy + r + 11, max: 24, color: t.textSecondary, size: 10});
  }

  function drawScaleBar(width:Float, height:Float):Void {
    if (width < 180 || height < 100) return;
    final bar = scaleBarFor(view.frame.view.scale, Math.min(140.0, width * 0.25));
    if (bar == null || bar.span < 20) return;
    final left = 14.0;
    final top = height - 48.0;
    final barHeight = 6.0;
    final half = bar.span / 2.0;
    canvas.fillRoundedRect(Rect(left - 6, top - 16, bar.span + 34, 28), 4,
      Color.rgba(t.surfaceRaised.red, t.surfaceRaised.green, t.surfaceRaised.blue, 0.88));
    canvas.fillRect(Rect(left, top, half, barHeight), t.textPrimary);
    canvas.fillRect(Rect(left + half, top, half, barHeight), t.surfaceRaised);
    canvas.drawRectBorder(Rect(left, top, bar.span, barHeight), 1.0, t.textPrimary);
    surface.label(canvas, fonts, "0", {cx: left + 2, cy: top - 8, max: 24, color: t.textSecondary, size: 10});
    surface.label(canvas, fonts, bar.label(), {
      cx: left + bar.span,
      cy: top - 8,
      max: 60,
      color: t.textPrimary,
      size: 10
    });
  }

  function drawPolygonLabel(item:PlanDimension):Void {
    final angle = item.polygon;
    if (angle == null) return;
    final frame = view.frame;
    final locked = item.locked();
    final ink = locked ? t.success : t.accent;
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
      canvas.strokeTransient(arc.build(), ink, 1.5);
    }
    final activeEntry = view.entry;
    if (activeEntry != null && activeEntry.dimension.kind == item.kind) return;
    final width = item.labelWidth();
    canvas.fillRoundedRect(Rect(item.x - width / 2, item.y - 11, width, 22), 5, t.surfaceRaised);
    if (locked) {
      final x = item.x - width / 2 + 11;
      final y = item.y;
      canvas.fillRoundedRect(Rect(x - 3.5, y - 6, 7, 9), 3.5, ink);
      canvas.fillRoundedRect(Rect(x - 2, y - 4.5, 4, 6), 2, t.surfaceRaised);
      canvas.fillRoundedRect(Rect(x - 5, y - 1, 10, 7), 1.5, ink);
    }
    surface.label(canvas, fonts, '${item.length}' + item.unit(), {
      cx: item.x + (locked ? 8 : 0),
      cy: item.y,
      max: width - (locked ? 20 : 4),
      color: ink,
      size: 12
    });
  }

  /** Keep the value upright even when the dimension line runs north. */
  function temporaryDimension(horizontal:Bool, a:Int, b:Int, across:Float, style:TempDimStyle):Void {
    final frame = view.frame;
    final mm = Math.abs(b * 1.0 - a);
    final span = mm * frame.view.scale;
    if (span < 1 && style.input == "") return;
    final low = Math.min(a, b);
    final lift = style.alongWall ? 26.0 : 0.0;
    final x = horizontal ? frame.x(low) : frame.x(across) - lift;
    final y = horizontal ? frame.y(across) - lift : frame.y(low);
    final color = if (style.invalid) t.danger else if (style.active) t.accent else t.textSecondary;
    canvas.save();
    canvas.translate(x, y);
    if (!horizontal) canvas.rotate(-Math.PI / 2);
    surface.dimension(canvas, fonts, span, "", {
      ink: color,
      paper: t.surfaceSunken,
      reverseWitness: false,
      chain: true
    });
    canvas.restore();
    final text = style.input == "" ? mm + " mm" : style.input;
    final size = 16 + text.codePointCount() * 7;
    // At overview zoom omit secondary values that would overlap the wall.
    if (!style.active && span < (horizontal ? size + 8 : 30)) return;
    final cx = horizontal ? x + span / 2 : x;
    final cy = horizontal ? y : y - span / 2;
    final bx = Math.max(size / 2 + 2, Math.min(frame.width - size / 2 - 2, cx));
    final by = Math.max(12, Math.min(frame.height - 12, cy));
    canvas.fillRoundedRect(Rect(bx - size / 2, by - 10, size, 20), 4, style.active ? color : t.surfaceRaised);
    surface.label(canvas, fonts, text, {
      cx: bx,
      cy: by,
      max: size - 4,
      color: style.active ? t.textOnAccent : color,
      size: 12
    });
  }

  function drawEntry(entry:DimensionEdit, width:Float, height:Float):Void {
    final item = entry.dimension;
    final scale = view.frame.view.scale;
    var axis = item.axis(scale);
    var lift = 0.0;
    if (item.position != null) {
      final mm = (entry.input == ""
        || entry.problem != "") ? entry.distance() : Float.parse(entry.input).unwrapOr(Math.NaN);
      axis = axis.resized(mm * scale, item.kind == "end");
      canvas.save();
      canvas.translate(axis.x, axis.y);
      if (!axis.horizontal) canvas.rotate(-Math.PI / 2);
      surface.dimension(canvas, fonts, axis.span, "", {
        ink: t.accent,
        paper: t.surfaceSunken,
        reverseWitness: item.reverse,
        chain: true
      });
      canvas.restore();
      lift = (item.reverse ? 1 : -1) * (axis.horizontal ? 22 : 56);
    }
    final x = Math.max(50, Math.min(width - 50, axis.centreX() + (axis.horizontal ? 0 : lift)));
    final y = Math.max(14, Math.min(height - 44, axis.centreY() + (axis.horizontal ? lift : 0)));
    final value = entry.input == "" ? '${entry.distance()}' : entry.input;
    canvas.fillRoundedRect(Rect(x - 48, y - 12, 96, 24), 4, entry.problem == "" ? t.accent : t.danger);
    surface.label(canvas, fonts, value + item.unit() + (entry.locked ? " L" : ""), {
      cx: x,
      cy: y,
      max: 92,
      color: t.textOnAccent,
      size: 12
    });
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
    final background = Rect(0, 0, width, height);
    canvas.fillRoundedRect(background, 6, t.surfaceSunken);
    canvas.save();
    canvas.clip(Rect(0, 0, width, height - 30));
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
    if (site != null && !survey && (placing || view.floorIndex == 0)) overlays.drawTerrain(site, false);
    final enclosures = plan.enclosures(view.floorIndex);
    final editingWall = view.creation?.tool == "Wall" || (drag != null && switch drag.feature {
      case WallBaseline(_, _): true;
      default: false;
    });
    drawEnclosures(enclosures, editingWall);
    for (floor in [true, false]) {
      if (!floor) overlays.drawAngledFootings();
      for (polygon in level.polygons) {
        for (part in polygon.parts) {
          if (part.floor == floor) {
            final path = PathBuilder();
            path.moveTo(frame.x(part.path[0].x), frame.y(part.path[0].y));
            for (i in 1...part.path.length) path.lineTo(frame.x(part.path[i].x), frame.y(part.path[i].y));
            path.close();
            final picked = view.selectedId == "hxon:" + part.id || view.hotId == part.id;
            canvas.fillTransient(path.build(), if (part.floor) Color.rgba(t.accent.red, t.accent.green, t.accent.blue,
              (if (picked) 0.18 else 0.06)).compositeOver(t.surfaceRaised) else if (picked) t.accent
              else t.textPrimary);
          }
        }
        if (floor) {
          if (view.selectedId != "hxon:" + polygon.id) drawFinish(polygon.id);
          continue;
        }
        for (part in polygon.parts) {
          for (o in part.openings) {
            final origin = part.point(o.along, 0);
            final dir = o.hinge == "end" ? -1 : 1;
            final side = plan.door(o.id)?.swing == "out" ? o.inside : -o.inside;
            drawCut(o, archkit.PlanDrawing.OpeningSymbol(origin.x, origin.y, dir, side), part.depth,
              part.depth * frame.view.scale, -Math.atan2(part.uy(), part.ux()), false);
          }
        }
        final cx = frame.x(polygon.center.x);
        final cy = frame.y(polygon.center.y);
        if (frame.guides.length > 0) labelBounds.push(Rect(cx - 75, cy - 20, 150, 40));
        surface.label(canvas, fonts, polygon.label, {
          cx: cx,
          cy: cy - 9,
          max: 150,
          color: t.textPrimary,
          size: 13
        });
        surface.label(canvas, fonts, polygon.usableM2.roundTo(2) + " m²", {
          cx: cx,
          cy: cy + 10,
          max: 140,
          color: t.textSecondary,
          size: 12
        });
      }
    }
    if (tool == "Polygon" && view.polygonDraft.length > 0) {
      final path = PathBuilder();
      final points = view.polygonDraft;
      path.moveTo(frame.x(points[0].x), frame.y(points[0].y));
      for (i in 1...points.length) path.lineTo(frame.x(points[i].x), frame.y(points[i].y));
      final pick = view.polygonTarget;
      if (pick != null) path.lineTo(frame.x(pick.x), frame.y(pick.y));
      else if (points.length >= 3) path.close();
      if (points.length > 1 || pick != null) canvas.strokeTransient(path.build(), t.accent, 2);
      for (i in 0...points.length) {
        final r = i == 0 ? 6 : 4;
        canvas.fillRoundedRect(Rect(frame.x(points[i].x) - r, frame.y(points[i].y) - r, 2 * r, 2 * r), r, t.accent);
      }
    }
    drawRooms(width, height - 30, editingWall);
    drawWalls(width, height - 30);
    for (s in plan.building.stairs) {
      if (s.visible(level.id)) {
        drawStair(s, level.id == s.spec.top, ((view.selectedId.startsWith("hxon:")
          && ArchitectureGeometry.sourceId(view.selectedId) == s.spec.id) || view.hotId == s.spec.id)
          ? t.accent : t.textPrimary);
      }
    }
    overlays.drawFrame();
    final pickedWall = level.walls.find(w -> w.independent() && view.selectedId == "hxon:" + w.id);
    if (tool == "Select" && pickedWall != null && view.editable) {
      for (finish in [false, true]) {
        final sx = frame.x(finish ? pickedWall.endX() : pickedWall.x);
        final sy = frame.y(finish ? pickedWall.endY() : pickedWall.y);
        canvas.fillRoundedRect(Rect(sx - 7, sy - 7, 14, 14), 3, t.surfaceRaised);
        canvas.fillRoundedRect(Rect(sx - 5, sy - 5, 10, 10), 2, t.accent);
      }
    }
    if (tool == "Join") {
      for (seam in archkit.WallEdit.seams(level)) {
        final sx = frame.x(seam.x);
        final sy = frame.y(seam.y);
        canvas.fillRoundedRect(Rect(sx - 9, sy - 9, 18, 18), 9, t.surfaceRaised);
        canvas.fillRoundedRect(Rect(sx - 6, sy - 6, 12, 12), 6, t.accent);
      }
    }
    final west = active == null ? frame.west : active.x;
    final eastEdge = active == null ? frame.east : active.east();
    final south = active == null ? frame.south : active.y;
    final north = active == null ? frame.north : active.north();
    final measured = if (!view.clearMode) null else if (active != null) plan.roomMeasure(level,
      active) else if (level.spaces.length == 0 && enclosures.length == 1) plan.enclosureMeasure(level,
      enclosures[0]) else null;
    final spans = measured?.clear;
    final opening = view.opening;
    if (tool == "Select" && opening != null && drag == null && entry == null)
      drawOpeningAlignment(width, height - 30);
    final editingOffset = entry != null && entry.dimension.position != null;
    final chain = (!editingOffset && tool == "Select"
      && drag == null) ? PlanDimension.chain(plan, view.floorIndex, frame, view.selectedId, view.showTags) : [];
    final work = (view.drainEdit?.preview ?? plan).building.earthworks;
    if (survey && view.compareTerrain && work != null)
      TerrainComparison.draw(canvas, frame.view, work);
    if (site != null && survey) overlays.drawTerrain(site, true);
    if (work != null && work.edges.length > 0 && (survey || view.floorIndex == 0))
      overlays.drawEarthworks(work, survey);
    if (survey && work != null) overlays.drawPlatformEdges(work);
    if (survey) overlays.drawRingDraft();
    final roof = tool == "Roof" ? plan.building.roofs.find(r -> r.spec.level == level.id) : null;
    if (roof != null) RoofHandles.paint(frame, roof, surface, canvas, fonts, t);
    else if (chain.length > 0) drawChain(chain);
    else if (opening != null) drawOpening(opening, width, height - 30);
    else if (!placing && !editingOffset && !editingWall) {
      drawDimensions(width, height, measured,
        FloorSpan(west, eastEdge, south, north));
    }
    if (view.showPinnedDimensions && drag == null && entry == null && !placing)
      drawPinnedWallDimensions(chain);
    if (view.showElevationMarkers && drag == null && !placing)
      drawElevationMarkers(width, height - 30);
    if (view.showPlanNotes && !placing)
      drawPlanNotes(width, height - 30);
    final labels = tool == "Select" && drag == null && level.polygons.length > 0
      ? PlanDimension.polygonLabels(plan, view.floorIndex, frame, view.selectedId) : [];
    for (item in labels) drawPolygonLabel(item);
    final corners = tool == "Select" && view.editable && entry == null
      ? PlanHandles.polygonCorners(level, view.selectedId) : [];
    for (p in corners) {
      final x = frame.x(p.x);
      final y = frame.y(p.y);
      canvas.fillRoundedRect(Rect(x - 6, y - 6, 12, 12), 6, t.accent);
      canvas.fillRoundedRect(Rect(x - 4, y - 4, 8, 8), 4, t.surfaceRaised);
    }
    if (tool == "Bearing" && view.floorIndex == 0) overlays.drawBearingLines();
    var caption = plan.dimensions.unit + "   ·   Scroll to zoom   ·   Middle drag to pan";
    if (pickedWall != null) caption = pickedWall.length + " mm  ·  Drag wall or end handles";
    var ink = t.textPrimary;
    if (active != null) {
      caption = active.width + " × " + active.depth + " mm  ·  "
        + (view.editable ? "Drag a handle" : "Resolve draft first");
      if (plan.followsWalls(active.id)) {
        if (view.editable && entry == null && drag == null) {
          for (grip in PlanHandles.wallGrips(plan, view.floorIndex, frame, active)) drawGrip(grip.rect, false);
        }
        caption = plan.roomLabel(level,
          active) + "  ·  " + active.areaM2().roundTo(2) + " m²  ·  Partition to divide";
      } else if (active.parts.length > 1) {
        caption = "Room extent " + active.width + " × " + active.depth
          + " mm  ·  Edit parts in Inspector";
      }
      else if (view.editable) {
        canvas.drawRectBorder(Rect(frame.x(west), frame.y(north), active.width * scale, active.depth * scale),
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
      if (measured != null) {
        caption = measured.areaM2.roundTo(2) + " m² usable  ·  "
          + (spans == null ? "No clear floor" : spans.width() + " × " + spans.depth() + " mm clear");
      }
      else if (pickedWall == null) caption = "Usable area  ·  Select a room for clear spans";
    }
    if (corners.length > 0) {
      caption = labels.length > 0
        ? "Drag a corner  ·  Click a dimension to edit  ·  L toggles its lock" : "Drag a corner to reshape the room";
    }
    if (chain.length > 0 && opening == null) caption = "Click a dimension to edit  ·  L to lock";
    if (entry != null) {
      drawEntry(entry, width, height);
      final side = switch entry.side {
        case East: "east";
        case West: "west";
        case North: "north";
        case South: "south";
      };
      final action = if (!entry.dimension.canLock()) "" else if (entry.locked) "L unlocks  ·  " else "L locks  ·  ";
      caption = (entry.dimension.canFlip() ? "Move " + side + "  ·  Space flips  ·  " : "")
        + action + "Enter applies  ·  Esc cancels";
      if (entry.dimension.position != null) {
        final end = entry.dimension.kind == "end";
        final from = if (entry.dimension.horizontal)(if (end) "East" else "West") else if (end) "North" else "South";
        caption = if (entry.midpoint) "Keep centred  ·  M releases  ·  Enter applies  ·  Esc cancels" else from
          + (if (entry.centre) " to centre" else " to jamb") + (if (entry.locked) "  ·  L unlock" else "  ·  L lock")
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
        case WallBaseline(wall, finish): if (finish == null) "Move wall" else "Length "
          + (wall.length + (if (finish) 1.0 else -1.0) * (drag.target - drag.origin)) + " mm";
        case RoomEdge(_, _): drag.boundary ? "Move boundary" : "Resize room";
        case Aperture(_, _, finish): finish == null ? "Move opening" : "Resize opening";
      }
      caption = action + "  ·  " + distance + " mm  ·  Enter to apply";
      if (drag.feature is PolygonCorner(point)) {
        polygonPick = drag.polygonTarget;
        for (p in corners) {
          if (p.id == point.id) {
            // A junction or dimension lock may project the requested target elsewhere.
            if (drag.problem == "" && (p.x != drag.target || p.y != drag.targetY))
              polygonPick = archkit.PolygonSnap(Math.round(p.x), Math.round(p.y), "Constrained");
            caption = point.label + "  ·  X " + p.x + " mm  ·  Y " + p.y + " mm  ·  Esc cancels";
          }
        }
      }
      if (mark != null) {
        ink = drag.problem == "" ? t.success : t.danger;
        surface.guide(canvas, frame.view, mark, drag.horizontal, {
          width: width,
          height: height - 30,
          color: ink
        });
        caption = mark.label() + "  ·  " + action + "  ·  Move " + distance + " mm";
      }
      if (active != null && drag.problem == "") {
        final size = spans ?? FloorSpan(west, eastEdge, south, north);
        final area = measured == null ? active.areaM2() : measured.areaM2;
        caption = (mark == null ? "" : mark.label() + "  ·  ") + size.width() + " × " + size.depth()
          + " mm  ·  " + area.roundTo(2) + " m²  ·  " + distance + " mm";
      }
      if (drag.problem != "") {
        ink = t.danger;
        caption = drag.problem;
        if (corners.length > 0) {
          canvas.fillRoundedRect(Rect(frame.x(drag.target) - 5, frame.y(drag.targetY) - 5, 10, 10), 5, ink);
        } else if (opening == null) {
          final guide = drag.horizontal
            ? Rect(frame.x(drag.target) - 2, frame.y(north), 4, (north - south) * scale)
            : Rect(frame.x(west), frame.y(drag.target) - 2, (eastEdge - west) * scale, 4);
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
        case "Terrain": if (site == null) "Create a flat site or import a survey" else if (view.controls != null)
          "Terrain − control · Orange above · Blue below · Grey outside or gap · Esc closes" else if (view.drainEdit
          != null)(if (view.drainEdit.index < 0) "Click points to toggle outlets · Enter applies · Esc cancels"
          else if (view.drainEdit.ids.length == 0) "Pick the upstream survey point · Esc cancels"
          else if (view.drainEdit.next.length == 0) "No downhill continuation · Back to revise · Enter applies"
          else "Pick a green square downhill · Enter applies · Esc cancels") else if (view.editingEdges)
          "Pick an edge · Orange vertical · Green batter · Purple retained · Esc exits" else if (view.ringIndex >= 0)
          "Click corners · Click the first corner to close · Esc cancels" else if (view.editingExclusion)
          "Pick survey points around the gap · Click the first point to close · Esc cancels"
          else if (view.lineIndex == -1) "Pick boundary points in order · Click the first point to close · Esc cancels"
          else if (view.lineIndex >= 0) "Pick points along the breakline · Enter applies · Esc cancels"
          else "Click to add a point  ·  Select a point to edit its coordinates in Inspector";
        case "Balcony", "Terrace": "Click an exterior wall or door · Edit dimensions in Inspector";
        case "Roof": if (roof == null) "Choose a form above to cover this level" else if (view.roofPlacement != "")
          "Click the centre of the " + view.roofPlacement.toLowerCase() + " on one roof face"
          else if (roof.spec.form == "flat") "Select the roof to edit parapets and edge overhangs in the Inspector"
          else if (roof.spec.form != "hip") "Choose Hip to edit individual roof ends" else if (roof.ends.length == 0)
          "No exposed ends on this footprint" else "Click an end to toggle   ·   H  Hip   /   G  Gable";
        default: "Click a wall to place the " + tool.toLowerCase();
      };
      final anchor = view.wallStart;
      final creation = view.creation;
      if (anchor != null) {
        canvas.fillRoundedRect(Rect(frame.x(anchor.x) - 5, frame.y(anchor.y) - 5, 10, 10), 5,
          t.accent);
      }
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
        final gx = creation.guideX;
        final gy = creation.guideY;
        if (gx != null) {
          surface.guide(canvas, frame.view, gx, true, {width: width, height: height - 30, color: t.success});
        }
        if (gy != null) {
          surface.guide(canvas, frame.view, gy, false, {width: width, height: height - 30, color: t.success});
        }
        if (gx != null || gy != null) {
          caption = (if (gx?.kind == Guide || gy?.kind == Guide) "Guide" else if (gx?.kind == Midpoint
            || gy?.kind == Midpoint) "Midpoint" else "Align")
            + "  ·  " + caption;
        }
      }
      if (view.message != "") {
        ink = t.danger;
        caption = view.message;
      }
    } else if (view.message != "" && drag == null && entry == null) {
      ink = t.danger;
      caption = view.message;
    } else if (level.spaces.length == 0 && level.walls.length == 0 && level.polygons.length == 0
      && !plan.building.columns.exists(c -> c.crosses(level))) {
      caption = "Choose Room or Wall to draw on this level";
    }
    if (entry == null && opening != null && (view.message == "" || drag != null || tool != "Select")) {
      final mark = opening.mark;
      ink = opening.problem == "" ? t.textPrimary : t.danger;
      final count = opening.offsets.length;
      if (count > 0) {
        final gap = (opening.wall.length - count * opening.width) / (count + 1);
        final range = Math.floor(gap) == Math.ceil(gap) ? '${gap}' : Math.floor(gap) + "–" + Math.ceil(gap);
        caption = count + " × " + opening.width + " mm  ·  Gaps " + range + " mm including ends  ·  Click to place";
      } else {
        caption = if (opening.problem != "") opening.problem else (if (mark == null) "" else mark.label() + "  ·  ")
          + "Offset " + opening.along + " mm  ·  Width " + opening.width + " mm  ·  End " + opening.remaining() + " mm";
      }
    }
    if (tool == "Select" && view.editable && entry == null) {
      final grips = StairGrip.list(plan, frame, view.selectedId);
      for (grip in grips) drawGrip(grip.rect, grip.field == "layout");
      if (grips.length > 0 && drag == null && view.message == "") {
        caption = "Drag blue handles to resize" + (grips.length > 2 ? "  ·  Drag green across centre to flip" : "");
        final hovered = view.hotHandle;
        for (grip in grips) {
          if (hovered != null && hovered.x == grip.rect.x && hovered.y == grip.rect.y)
            caption = grip.caption(0);
        }
      }
    }
    if (view.stairInset && width >= 520 && height >= 340 && (tool == "Select" || tool == "Stair")) {
      final selected = tool == "Select" && view.selectedId.startsWith("hxon:")
        ? plan.building.stairs.find(s -> s.spec.id == ArchitectureGeometry.sourceId(view.selectedId)
        && s.visible(level.id)) : null;
      final stair = tool == "Select" ? selected : view.creation?.stair;
      if (stair != null) {
        final w = Math.min(232.0, width * 0.32);
        final h = Math.min(190.0, height * 0.34);
        final boxes = [for (x in [10.0, width - w - 10]) for (y in [10.0, height - h - 40]) Rect(x, y, w, h)];
        var box = boxes[0];
        var best = -1.0;
        for (candidate in boxes) {
          var distance = Math.POSITIVE_INFINITY;
          for (p in stair.footprint) {
            final dx = Math.max(0, Math.max(frame.x(p.x) - candidate.x - w, candidate.x - frame.x(p.east())));
            final dy = Math.max(0, Math.max(frame.y(p.north()) - candidate.y - h, candidate.y - frame.y(p.y)));
            distance = Math.min(distance, dx * dx + dy * dy);
          }
          // Prefer an empty corner to a more distant one that hides a door or window.
          for (wall in level.walls) {
            for (o in wall.openings) {
              final at = o.along + o.width / 2;
              final x = frame.x(wall.x + (wall.vertical ? 0.0 : at));
              final y = frame.y(wall.y + (wall.vertical ? at : 0.0));
              final margin = o.width * scale / 2;
              if (x >= candidate.x - margin && x <= candidate.x + w + margin
                && y >= candidate.y - margin && y <= candidate.y + h + margin) {
                distance *= 0.01;
              }
            }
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
      canvas.drawRectBorder(Rect(hot.x - 3, hot.y - 3, hot.width + 6, hot.height + 6), 2, t.accent);
    if (tool == "Select" && entry == null && drag == null && view.message == "") {
      final checks = plan.warnings(level);
      if (checks.count > 0) {
        final hovered = view.hotId;
        var reason = hovered == null ? null : checks.get(hovered);
        for (room in level.spaces) {
          final issue = checks.get(room.id);
          if (issue == null) continue;
          final span = plan.roomMeasure(level, room).anchor;
          if (span != null) overlays.roomBadge(span, roomLabelBounds.get(room.id));
          if (hovered != null && level.slabs.exists(panel -> panel.id == hovered && panel.space.id == room.id))
            reason = issue;
        }
        for (wall in level.walls) {
          for (cut in wall.openings) {
            if (checks.get(cut.id) != null) {
              final centre = cut.along + cut.width / 2;
              overlays.badge(frame.x(wall.x + (wall.vertical ? 0.0 : centre)),
                frame.y(wall.y + (wall.vertical ? centre : 0.0)));
            }
          }
        }
        if (reason == null && active != null) reason = checks.get(active.id);
        if (reason == null
          && view.selectedId.startsWith("hxon:")) {
          reason = checks.get(view.selectedId.removePrefix("hxon:"));
        }
        if (reason != null || (active == null && pickedWall == null && opening == null && chain.length == 0)) {
          caption = reason
            ?? (checks.count + (if (checks.count == 1) " warning" else " warnings")
            + " on this level  ·  Hover for details");
          if (caption == "No clear entrance" && width >= 350) caption += "  ·  Add or clear a door";
          canvas.restore();
          overlays.badge(15, height - 14);
          surface.label(canvas, fonts, caption, {
            cx: width / 2 + 12,
            cy: height - 14,
            max: width - 32,
            color: ink
          });
          return;
        }
      }
    }
    if (tool == "Walls") {
      final first = view.wallTools.source;
      final draft = view.wallTools.preview;
      function segment(x:Int, y:Int, ex:Int, ey:Int, color:Color):Void {
        final left = frame.x(x);
        final top = frame.y(ey);
        canvas.fillRect(Rect(left - 2, top - 2, frame.x(ex) - left + 4, frame.y(y) - top + 4), color);
      }
      if (first != null) segment(first.x, first.y, first.endX(), first.endY(), t.accent);
      if (draft != null) {
        for (line in draft.lines) segment(line.x, line.y, line.ex, line.ey, t.success);
      }
    }
    final transform = view.transform;
    if (transform != null) {
      final instances = transform.total > 0 ? transform.total : 2;
      if (transform.total > 0 && view.message == "") {
        caption = instances
          + " items including original · Drag or enter X,Y step · Enter applies";
      }
      for (instance in 0...instances) {
        final preview = instance > 0;
        if (preview && transform.dx == 0 && transform.dy == 0 && transform.mirror == "" && transform.turns == 0
          && transform.alignment == "") {
          continue;
        }
        final color = preview ? t.success : t.accent;
        for (index in 0...transform.paths.length) {
          final points = transform.paths[index];
          final shape = PathBuilder();
          for (i in 0...points.length) {
            final p = points[i];
            final at = preview ? transform.pathPoint(index, p) : p;
            final extra = instance > 1 ? instance - 1 : 0;
            final x = frame.x(at.x + extra * 1.0 * transform.dx);
            final y = frame.y(at.y + extra * 1.0 * transform.dy);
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
      final rect = Rect(frame.x(box.left), frame.y(box.top),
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
        horizontal ? stroke.x : stroke.y, horizontal ? stroke.startY : stroke.startX, {
          alongWall: true,
          active: true,
          input: stroke.input,
          invalid: stroke.wallDistance() < 0
        });
    }
    if (drag != null) {
      if (drag.feature is WallBaseline(wall, finish)) {
        final editing = drag.measureIndex;
        for (i in 0...drag.measures.length) {
          if (editing >= 0 && editing != i) continue;
          final measure = drag.measures[i];
          temporaryDimension(drag.horizontal, measure.reference, drag.target, measure.across, {
            alongWall: finish != null,
            active: editing == i,
            input: editing == i ? drag.input : "",
            invalid: drag.problem != ""
          });
        }
        if (finish == null && drag.measures.length == 0 && drag.target != drag.origin) {
          final middle = (wall.vertical ? wall.y : wall.x) + wall.length / 2;
          temporaryDimension(drag.horizontal, drag.origin, drag.target, middle, {
            alongWall: false,
            active: true,
            input: (drag.target - drag.origin) + " mm",
            invalid: drag.problem != ""
          });
        }
        if (drag.problem == "" && drag.measures.length > 0) {
          final kind = finish == null ? "Centre spacing" : "Total length";
          final prefix = drag.snap == null ? "" : drag.snap.label() + "  ·  ";
          caption = editing >= 0 ? kind + "  ·  Type mm or m  ·  Tab cycles  ·  Enter applies"
            : prefix + "Move " + (drag.target - drag.origin) + " mm  ·  Tab edits " + kind.toLowerCase();
        }
      }
    }
    final target = view.creation?.objectTarget ?? view.objectTarget;
    if (target != null) {
      snapMarker(frame.x(target.x), frame.y(target.y), target.label, t.success);
      caption = target.label + "  ·  " + caption;
    }
    final snap = view.transformSnap;
    if (snap != null) {
      final gx = snap.guideX;
      final gy = snap.guideY;
      if (gx != null) {
        surface.guide(canvas, frame.view, projectkit.drawing.DrawingSnap.SnapTarget(gx.x, gx.y, Alignment),
          true, {width: width, height: height - 30, color: t.success});
      }
      if (gy != null) {
        surface.guide(canvas, frame.view, projectkit.drawing.DrawingSnap.SnapTarget(gy.y, gy.x, Alignment),
          false, {width: width, height: height - 30, color: t.success});
      }
      if (gx != null && gy != null
        && (snap.label == "Endpoint" || snap.label == "Midpoint" || snap.label == "Intersection")) {
        snapMarker(frame.x(gx.x), frame.y(gy.y), snap.label, t.success);
      }
      caption = (snap.label == "" ? "Free" : snap.label) + " · ΔX " + snap.dx + " mm · ΔY " + snap.dy + " mm";
    }
    final pick = polygonPick;
    if (pick != null) {
      final invalid = drag != null && drag.problem != "";
      final color = if (invalid) t.danger else if (pick.label == "Grid" || pick.label == "") t.accent else t.success;
      final gx = pick.guideX;
      final gy = pick.guideY;
      if (gx != null) {
        surface.guide(canvas, frame.view, projectkit.drawing.DrawingSnap.SnapTarget(pick.x, gx, Alignment),
          true, {width: width, height: height - 30, color: color});
      }
      if (gy != null) {
        surface.guide(canvas, frame.view, projectkit.drawing.DrawingSnap.SnapTarget(pick.y, gy, Alignment),
          false, {width: width, height: height - 30, color: color});
      }
      snapMarker(frame.x(pick.x), frame.y(pick.y), pick.label, color);
      if (!invalid && pick.label != "") caption = pick.label + "  ·  " + caption;
    }
    final controls = view.controls;
    if (tool == "Terrain" && controls != null) overlays.drawSurveyControls(controls, width, height);
    if (tool == "Terrain" && controls == null && view.lineIndex == -2 && view.ringIndex < 0 && !view.editingEdges) {
      overlays.drawDrainageIssues(width, height);
      final issues = (view.drainEdit?.preview ?? plan).building.drainageIssues;
      final shown = view.drainageIssue;
      if (view.message == "" && shown >= 0 && shown < issues.length) caption = issues[shown].message;
    }
    if (placing && site != null) overlays.drawOrigin();
    if (view.showNorthArrow) drawNorthArrow(width, height - 30, placing);
    if (view.showScaleBar) drawScaleBar(width, height);
    canvas.restore();
    surface.label(canvas, fonts, caption, {cx: width / 2, cy: height - 14, max: width - 4, color: ink});
  }
}
