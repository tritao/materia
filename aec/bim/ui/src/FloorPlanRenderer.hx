package materia.bim.ui;

import app.core.editor.viewport.DrawingSurface;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;
import materia.arch.ElevationMarker;
import materia.arch.FloorMeasure.FloorSpan;
import materia.arch.PlanNorth;
import materia.arch.PlanNote;
import materia.arch.PlanScale;
import materia.arch.WallDimensions;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.ui.FloorPlanAnnotations.FloorPlanRenderContext;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import materia.bim.ui.PlanCreation.CabinetGhost;
import materia.drawing.ui.DrawingOverlayHelpers;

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
  plan:materia.arch.Plan,
  level:Storey,
  frame:PlanFrame,
  active:Null<Space>,
  drag:Null<FloorPlanEdit>,
  entry:Null<DimensionEdit>,
  selectedId:String,
  compareTerrain:Bool,
  drainEdit:Null<materia.arch.DrainageEdit>,
  drainageIssue:Int,
  platformId:String,
  editingEdges:Bool,
  pickedEdge:Int,
  wholeRing:Bool,
  editingParcel:Bool,
  ringIndex:Int,
  ringDraft:Array<materia.terrain.Terrain.Vertex>,
  controls:Null<materia.arch.SurveyCheck>,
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
  polygonTarget:Null<materia.arch.PolygonSnap>,
  objectTarget:Null<materia.arch.ObjectSnap>,
  transform:Null<materia.arch.PlanTransform>,
  wallTools:WallTools,
  serviceTool:ServiceToolState,
  guideTarget:Null<materia.arch.PlanGuide>,
  removingGuide:Bool,
  selectionBox:Null<materia.arch.TransformBox>,
  transformSnap:Null<materia.arch.TransformSnap.TransformOffset>,
  wallStart:Null<{x:Int, y:Int}>,
  creation:Null<PlanCreation>,
  /** The routes to draw over the plan, or null when they are hidden. */
  services:Null<materia.arch.ServiceLayout.ServiceRoutes>,
  serviceDraft:Array<{x:Int, y:Int}>,
  cabinetGhost:Null<CabinetGhost>,
  message:String
}

/** One paint pass, independent of the editor session and input handlers. */
class FloorPlanRenderer {
  final ctx:FloorPlanRenderContext;
  final overlays:FloorPlanOverlays;
  final geometry:FloorPlanGeometryRenderer;
  final annotations:FloorPlanAnnotations;

  public function new(surface:DrawingSurface, canvas:Canvas, fonts:Null<FontCollection>, t:ThemeTokens,
      view:PlanPresentation) {
    ctx = FloorPlanRenderContext(surface, canvas, fonts, t, view);
    overlays = FloorPlanOverlays(surface, canvas, fonts, t, view);
    geometry = FloorPlanGeometryRenderer(ctx, overlays);
    annotations = FloorPlanAnnotations(ctx);
  }

  /** Format a model millimetre measurement using the building's `DimensionFormat`. */
  public static function formatDimension(plan:materia.arch.Plan, mm:Float):String
    return plan.dimensions.value(mm);

  /** Compute screen-space north arrow polygon vertices from `PlanNorth`. */
  public static function northArrowGeometry(plan:materia.arch.Plan, placing:Bool, cx:Float, cy:Float,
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
  public static function elevationMarkersFor(plan:materia.arch.Plan, frame:PlanFrame):Array<ElevationMarker> {
    final scale = frame.view.scale;
    final gap = scale > 0 && scale.isFinite() ? Math.max(400.0, 32.0 / scale) : 800.0;
    return ElevationMarker.layout(plan, frame.west, frame.south, frame.east, frame.north, gap);
  }

  /** Pinned wall dimension target IDs on `levelId` via `WallDimensions`. */
  public static function pinnedWallIds(plan:materia.arch.Plan, levelId:String):Array<String>
    return WallDimensions.targets(plan, levelId);

  /** Authored plan notes on `level` via `PlanNote`. */
  public static function planNotesFor(plan:materia.arch.Plan, level:Storey):Array<PlanNote>
    return PlanNote.list(plan, level);

  public function paint(width:Float, height:Float):Void {
    final view = ctx.view;
    final surface = ctx.surface;
    final canvas = ctx.canvas;
    final fonts = ctx.fonts;
    final t = ctx.t;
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
    if (view.grid) DrawingOverlayHelpers.grid(canvas, frame.view, width, height, 100, t.separator);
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
    geometry.drawEnclosures(enclosures, editingWall);
    paintPolygons();
    if (tool == "Polygon" && view.polygonDraft.length > 0) paintPolygonDraft(frame, canvas, t, view);
    geometry.drawRooms(width, height - 30, editingWall);
    geometry.drawWalls(width, height - 30);
    for (s in plan.building.stairs) {
      if (s.visible(level.id)) {
        geometry.drawStair(s, level.id == s.spec.top, ((view.selectedId.startsWith("hxon:")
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
    final services = view.services;
    if (services != null) geometry.drawServices(services, width, height - 30);
    if (tool == "Service") geometry.drawServiceDraft(view.serviceDraft, view.polygonTarget);
    final ghost = tool == "Cabinets" ? view.cabinetGhost : null;
    if (ghost != null) {
      final tone = annotations.clearanceInk(ghost);
      geometry.drawCabinetGhost(ghost, tone);
      annotations.drawClearance(ghost, tone);
    }
    final cabinetHost = tool == "Select" && view.editable && entry == null
      ? PlanHandles.cabinetHost(level, view.selectedId) : null;
    if (cabinetHost != null) {
      for (grip in PlanHandles.cabinetGrips(frame, cabinetHost)) geometry.drawGrip(grip.rect, !grip.resize);
    }
    if (tool == "Join") {
      for (seam in materia.arch.WallEdit.seams(level)) {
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
      geometry.drawOpeningAlignment(width, height - 30);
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
    else if (chain.length > 0) annotations.drawChain(chain);
    else if (opening != null) geometry.drawOpening(opening, width, height - 30);
    else if (!placing && !editingOffset && !editingWall) {
      annotations.drawDimensions(width, height, measured, FloorSpan(west, eastEdge, south, north));
    }
    if (view.showPinnedDimensions && drag == null && entry == null && !placing)
      annotations.drawPinnedWallDimensions(chain);
    if (view.showElevationMarkers && drag == null && !placing)
      annotations.drawElevationMarkers(width, height - 30);
    if (view.showPlanNotes && !placing)
      annotations.drawPlanNotes(width, height - 30);
    final labels = tool == "Select" && drag == null && level.polygons.length > 0
      ? PlanDimension.polygonLabels(plan, view.floorIndex, frame, view.selectedId) : [];
    for (item in labels) annotations.drawPolygonLabel(item);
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
    if (cabinetHost != null) caption = "Drag the green handle to slide the cabinets, the blue one to add or remove";
    var ink = t.textPrimary;
    if (active != null) {
      caption = active.width + " × " + active.depth + " mm  ·  "
        + (view.editable ? "Drag a handle" : "Resolve draft first");
      if (plan.followsWalls(active.id)) {
        if (view.editable && entry == null && drag == null) {
          for (grip in PlanHandles.wallGrips(plan, view.floorIndex, frame, active)) geometry.drawGrip(grip.rect, false);
        }
        caption = plan.roomLabel(level,
          active) + "  ·  " + active.areaM2().roundTo(2) + " m²  ·  Partition to divide";
      } else if (active.parts.length > 1) {
        caption = "Room extent " + active.width + " × " + active.depth
          + " mm  ·  " + (view.editable ? "Drag a part handle to resize" : "Resolve draft first");
        if (view.editable) {
          for (part in active.parts) {
            canvas.drawRectBorder(Rect(frame.x(part.x), frame.y(part.north()), part.width * scale, part.depth * scale),
              1.5, t.accent);
          }
          for (grip in PlanHandles.partHandles(frame, active)) geometry.drawGrip(grip.rect, false);
        }
      } else if (view.editable) {
        canvas.drawRectBorder(Rect(frame.x(west), frame.y(north), active.width * scale, active.depth * scale),
          2, t.accent);
        if (frame.reference != null) caption = "Ctrl-click an aligned handle to link or unlink";
        for (face in PlanHandles.faces) {
          final linked = materia.arch.Alignment.linked(plan, active.id, face);
          if (linked) caption = "Green handle follows another floor  ·  Ctrl-click to unlink";
          final rect = PlanHandles.handle(frame, active, face);
          geometry.drawGrip(rect, linked);
          final hovered = view.hotHandle;
          final horizontalFace = face == East || face == West;
          if (drag == null && entry == null && hovered != null && hovered.x == rect.x && hovered.y == rect.y
            && materia.arch.DimensionLock.has(plan, active.id, horizontalFace)) {
            final axisName = horizontalFace ? "width" : "depth";
            overlays.drawSnapGuide(PlanSnaps.SnapGuide(horizontalFace, materia.arch.RoomResize.coordinate(active, face),
              LockBlocked, 'Room #${active.id} $axisName locked'), width, height - 30);
          }
        }
      }
    }
    if (view.clearMode) {
      if (measured != null) {
        caption = measured.areaM2.roundTo(2) + " m² usable  ·  "
          + (spans == null ? "No clear floor" : spans.width() + " × " + spans.depth() + " mm clear");
      } else if (pickedWall == null) caption = "Usable area  ·  Select a room for clear spans";
    }
    if (corners.length > 0) {
      caption = labels.length > 0
        ? "Drag a corner  ·  Click a dimension to edit  ·  L toggles its lock" : "Drag a corner to reshape the room";
    }
    if (chain.length > 0 && opening == null) caption = "Click a dimension to edit  ·  L to lock";
    if (entry != null) {
      annotations.drawEntry(entry, width, height);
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
      final snapGuide = drag.snapGuide;
      final action = switch drag.feature {
        case PolygonCorner(_): "Move corner";
        case StairHandle(grip): grip.caption(drag.target - drag.origin, drag.preview);
        case WallBaseline(wall, finish): if (finish == null) "Move wall" else "Length "
          + (wall.length + (if (finish) 1.0 else -1.0) * (drag.target - drag.origin)) + " mm";
        case RoomEdge(_, _): drag.boundary ? "Move boundary" : "Resize room";
        case PartEdge(_, _, _): "Resize room part";
        case Aperture(_, _, finish): finish == null ? "Move opening" : "Resize opening";
        case Cabinets(_, _, resize): resize ? "Resize cabinets" : "Slide cabinets";
        case ServiceNode(_): "Move service point";
      }
      caption = action + "  ·  " + distance + " mm  ·  Enter to apply";
      if (drag.feature is ServiceNode(point)) {
        polygonPick = drag.polygonTarget;
        caption = point.label + "  ·  X " + drag.target + " mm  ·  Y " + drag.targetY + " mm  ·  Esc cancels";
      }
      if (drag.feature is Cabinets(host, _, true)) {
        final run = level.walls.find(w -> w.id == host.id)?.cabinetRun;
        if (run != null) {
          caption = run.count + (if (run.count == 1) " cabinet" else " cabinets") + "  ·  "
            + run.count * materia.arch.PlanDrawing.CABINET_WIDTH + " mm  ·  Enter to apply";
        }
      }
      if (drag.feature is PolygonCorner(point)) {
        polygonPick = drag.polygonTarget;
        for (p in corners) {
          if (p.id == point.id) {
            if (drag.problem == "" && (p.x != drag.target || p.y != drag.targetY))
              polygonPick = materia.arch.PolygonSnap(Math.round(p.x), Math.round(p.y), "Constrained");
            caption = point.label + "  ·  X " + p.x + " mm  ·  Y " + p.y + " mm  ·  Esc cancels";
          }
        }
      }
      if (snapGuide != null) {
        overlays.drawSnapGuide(snapGuide, width, height - 30);
        if (mark != null && drag.problem == "") {
          ink = snapGuide.kind == Grid ? t.textPrimary : t.success;
          caption = snapGuide.label + "  ·  " + action + "  ·  Move " + distance + " mm";
        }
      } else if (mark != null) {
        ink = drag.problem == "" ? t.success : t.danger;
        DrawingOverlayHelpers.guide(canvas, frame.view, mark, drag.horizontal, {
          width: width,
          height: height - 30,
          color: ink
        });
        caption = mark.label() + "  ·  " + action + "  ·  Move " + distance + " mm";
      }
      if (active != null && drag.problem == "") {
        final size = spans ?? FloorSpan(west, eastEdge, south, north);
        final area = measured == null ? active.areaM2() : measured.areaM2;
        final prefix = if (snapGuide != null) snapGuide.label + "  ·  " else if (mark != null) mark.label()
          + "  ·  " else "";
        caption = prefix + size.width() + " × " + size.depth()
          + " mm  ·  " + area.roundTo(2) + " m²  ·  " + distance + " mm";
      }
      if (drag.problem != "") {
        ink = t.danger;
        caption = drag.problem;
        if (corners.length > 0 || drag.feature.match(ServiceNode(_))) {
          canvas.fillRoundedRect(Rect(frame.x(drag.target) - 5, frame.y(drag.targetY) - 5, 10, 10), 5, ink);
        } else if (snapGuide == null && opening == null && !drag.feature.match(Cabinets(_, _, _))) {
          final guide = drag.horizontal
            ? Rect(frame.x(drag.target) - 2, frame.y(north), 4, (north - south) * scale)
            : Rect(frame.x(west), frame.y(drag.target) - 2, (eastEdge - west) * scale, 4);
          canvas.fillRect(guide, ink);
        }
      }
      if (drag.feature is StairHandle(grip)) {
        final liveStair = grip.liveStair(drag.preview);
        final metrics = materia.arch.StairEdit.metrics(liveStair);
        final headline = grip.caption(drag.target - drag.origin, drag.preview);
        overlays.drawStairHud(liveStair, metrics, headline, drag.problem, width, height - 30);
        if (drag.problem == "") {
          ink = metrics.compliant ? t.success : t.warning;
          caption = headline;
        }
      }
    }
    if (tool != "Select" && entry == null) {
      caption = toolCaption(tool, site, roof, view);
      if (ghost != null && ghost.problem != "") ink = t.danger;
      final anchor = view.wallStart;
      final creation = view.creation;
      if (anchor != null) {
        canvas.fillRoundedRect(Rect(frame.x(anchor.x) - 5, frame.y(anchor.y) - 5, 10, 10), 5, t.accent);
      }
      if (creation != null) {
        final drawn = creation.outline;
        if (drawn.width > 0 && drawn.height > 0) {
          final flight = creation.stair;
          if (flight != null) geometry.drawStair(flight, false, t.accent);
          else if (creation.tool == "Stair") canvas.drawRectBorder(drawn, 2, t.danger);
          else if (creation.tool == "Partition" || creation.tool == "Wall") canvas.fillRect(drawn, t.accent);
          else canvas.drawRectBorder(drawn, 2, t.accent);
        }
        caption = creation.caption;
        final gx = creation.guideX;
        final gy = creation.guideY;
        if (gx != null) {
          DrawingOverlayHelpers.guide(canvas, frame.view, gx, true, {
            width: width,
            height: height - 30,
            color: t.success
          });
        }
        if (gy != null) {
          DrawingOverlayHelpers.guide(canvas, frame.view, gy, false, {
            width: width,
            height: height - 30,
            color: t.success
          });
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
      for (grip in grips) geometry.drawGrip(grip.rect, grip.field == "layout");
      if (grips.length > 0 && drag == null && view.message == "") {
        caption = "Drag blue handles to resize or adjust risers"
          + (grips.exists(g -> g.field == "layout") ? "  ·  Drag green across centre to flip" : "");
        final hovered = view.hotHandle;
        for (grip in grips) {
          if (hovered != null && hovered.x == grip.rect.x && hovered.y == grip.rect.y) {
            final metrics = materia.arch.StairEdit.metrics(grip.stair);
            caption = grip.caption(0, plan);
            ink = metrics.compliant ? t.success : t.warning;
          }
        }
      }
    }
    if (view.stairInset && width >= 520 && height >= 340 && (tool == "Select" || tool == "Stair")) {
      paintStairInset(ctx, width, height);
    }
    if (view.showConstraints && tool == "Select" && entry == null && drag == null)
      annotations.drawConstraints(level);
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
          if (span != null) overlays.roomBadge(span, ctx.roomLabelBounds.get(room.id));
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
        if (reason == null && view.selectedId.startsWith("hxon:")) {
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
    if (tool == "Walls") paintWallToolsPreview(frame, canvas, t, view);
    final transform = view.transform;
    if (transform != null) {
      final instances = transform.total > 0 ? transform.total : 2;
      if (transform.total > 0 && view.message == "") {
        caption = instances + " items including original · Drag or enter X,Y step · Enter applies";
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
    for (line in frame.guides) annotations.drawGuide(line, lineColor);
    final candidate = view.guideTarget;
    if (candidate != null) {
      annotations.drawGuide(candidate, view.removingGuide ? t.danger : t.success, true);
      if (view.message == "") caption = (candidate.vertical ? "X " : "Y ") + candidate.at + " mm  ·  " + caption;
    }
    final stroke = view.creation;
    if (stroke != null && stroke.tool == "Wall") {
      final horizontal = stroke.y == stroke.startY;
      annotations.temporaryDimension(horizontal, horizontal ? stroke.startX : stroke.startY,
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
          annotations.temporaryDimension(drag.horizontal, measure.reference, drag.target, measure.across, {
            alongWall: finish != null,
            active: editing == i,
            input: editing == i ? drag.input : "",
            invalid: drag.problem != ""
          });
        }
        if (finish == null && drag.measures.length == 0 && drag.target != drag.origin) {
          final middle = (wall.vertical ? wall.y : wall.x) + wall.length / 2;
          annotations.temporaryDimension(drag.horizontal, drag.origin, drag.target, middle, {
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
      annotations.snapMarker(frame.x(target.x), frame.y(target.y), target.label, t.success);
      caption = target.label + "  ·  " + caption;
    }
    final snap = view.transformSnap;
    if (snap != null) {
      final gx = snap.guideX;
      final gy = snap.guideY;
      if (gx != null) {
        DrawingOverlayHelpers.guide(canvas, frame.view,
          materia.project.drawing.DrawingSnap.SnapTarget(gx.x, gx.y, Alignment),
          true, {width: width, height: height - 30, color: t.success});
      }
      if (gy != null) {
        DrawingOverlayHelpers.guide(canvas, frame.view,
          materia.project.drawing.DrawingSnap.SnapTarget(gy.y, gy.x, Alignment),
          false, {width: width, height: height - 30, color: t.success});
      }
      if (gx != null && gy != null
        && (snap.label == "Endpoint" || snap.label == "Midpoint" || snap.label == "Intersection")) {
        annotations.snapMarker(frame.x(gx.x), frame.y(gy.y), snap.label, t.success);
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
        DrawingOverlayHelpers.guide(canvas, frame.view,
          materia.project.drawing.DrawingSnap.SnapTarget(pick.x, gx, Alignment),
          true, {width: width, height: height - 30, color: color});
      }
      if (gy != null) {
        DrawingOverlayHelpers.guide(canvas, frame.view,
          materia.project.drawing.DrawingSnap.SnapTarget(pick.y, gy, Alignment),
          false, {width: width, height: height - 30, color: color});
      }
      annotations.snapMarker(frame.x(pick.x), frame.y(pick.y), pick.label, color);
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
    if (view.showNorthArrow) annotations.drawNorthArrow(width, height - 30, placing);
    if (view.showScaleBar) annotations.drawScaleBar(width, height);
    canvas.restore();
    surface.label(canvas, fonts, caption, {cx: width / 2, cy: height - 14, max: width - 4, color: ink});
  }

  function paintPolygons():Void {
    final view = ctx.view;
    final plan = view.plan;
    final level = view.level;
    final frame = view.frame;
    final t = ctx.t;
    final surface = ctx.surface;
    final canvas = ctx.canvas;
    final fonts = ctx.fonts;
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
          if (view.selectedId != "hxon:" + polygon.id) geometry.drawFinish(polygon.id);
          continue;
        }
        for (part in polygon.parts) {
          for (o in part.openings) {
            final origin = part.point(o.along, 0);
            final dir = o.hinge == "end" ? -1 : 1;
            final side = plan.door(o.id)?.swing == "out" ? o.inside : -o.inside;
            geometry.drawCut(o, materia.arch.PlanDrawing.OpeningSymbol(origin.x, origin.y, dir, side), part.depth,
              part.depth * frame.view.scale, -Math.atan2(part.uy(), part.ux()), false);
          }
        }
        final cx = frame.x(polygon.center.x);
        final cy = frame.y(polygon.center.y);
        if (frame.guides.length > 0) ctx.labelBounds.push(Rect(cx - 75, cy - 20, 150, 40));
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
  }

  static function paintPolygonDraft(frame:PlanFrame, canvas:Canvas, t:ThemeTokens, view:PlanPresentation):Void {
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

  static function paintWallToolsPreview(frame:PlanFrame, canvas:Canvas, t:ThemeTokens, view:PlanPresentation):Void {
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

  static function paintStairInset(ctx:FloorPlanRenderContext, width:Float, height:Float):Void {
    final view = ctx.view;
    final plan = view.plan;
    final level = view.level;
    final frame = view.frame;
    final scale = frame.view.scale;
    final tool = view.tool;
    final canvas = ctx.canvas;
    final t = ctx.t;
    final selected = tool == "Select" && view.selectedId.startsWith("hxon:")
      ? plan.building.stairs.find(s -> s.spec.id == ArchitectureGeometry.sourceId(view.selectedId)
      && s.visible(level.id)) : null;
    final stair = tool == "Select" ? selected : view.creation?.stair;
    if (stair == null) return;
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

  static function cabinetCaption(ghost:Null<CabinetGhost>):String {
    if (ghost == null) return "Click a standalone wall to place cabinets";
    if (ghost.problem != "") return ghost.problem;
    final issue = ghost.issues.find(i -> i.severity == Error) ?? ghost.issues[0];
    return issue?.message ?? ("Starts at " + (ghost.placed.cabinetRun?.along ?? 0) + " mm  ·  Click to place");
  }

  static function toolCaption(tool:String, site:Null<materia.terrain.Terrain>, roof:Null<materia.bim.core.Roof>,
      view:PlanPresentation):String return switch tool {
        case "Place": "Click to place the origin · Edit rotation and floor elevation in Inspector";
        case "Stair": view.floorIndex + 1 >= view.plan.levels.length ? "Add a storey above before drawing stairs"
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
        case "Polygon": view.level.polygons.length > 0 ? "Snap to walls or corners · Enter to close · Backspace to undo"
          : "Click corners · First point or Enter to close · Backspace to undo";
        case "Service": if (view.serviceDraft.length == 0) view.serviceTool.startHint(view.plan)
          else view.serviceDraft.length
          + (if (view.serviceDraft.length == 1) " point" else " points")
          + "  ·  Enter or double-click to finish  ·  Backspace to undo  ·  Esc clears";
        case "Cabinets": cabinetCaption(view.cabinetGhost);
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
}
