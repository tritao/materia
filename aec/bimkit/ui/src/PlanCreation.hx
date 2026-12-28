package bimkit.ui;

import app.core.ui.DraftInput;
import archkit.Authoring;
import archkit.Plan;
import archkit.PlanDrawing;
import bimkit.ui.FloorPlanEdit.PlanFrame;
import haxeon.ui.Rect;
import projectkit.drawing.DrawingSnap;
import projectkit.drawing.DrawingSnap.SnapTarget;
import std.Observable;

/** The run that the Cabinets tool places at the pointer, with its clearance from the services of the building. */
class CabinetGhost {
  /** The wall with the run where it will be. */
  public final placed:bimkit.core.Wall;
  public final problem:String;
  public final issues:Array<cabinetrykit.CabinetMepAudit.CabinetMepIssue>;
  final count:Int;
  final side:String;

  /** `asked` is where the pointer wants the run to start. */
  function new(public final plan:Plan, level:bimkit.core.Storey, public final wall:bimkit.core.Wall,
      public final asked:Int) {
    final tool = CabinetToolState.shared;
    count = tool.count();
    side = tool.side;
    final spot:Result<Int, String> = if (!wall.independent())
      Err("Cabinets need a standalone wall. This one belongs to a room.")
      else if (count < 1) Err("Enter one cabinet or more")
      else archkit.CabinetEdit.nearest(level, wall, count, asked);
    final along = switch spot {
      case Ok(at): at;
      case Err(_): asked;
    };
    problem = switch spot {
      case Ok(_): "";
      case Err(reason): reason;
    };
    placed = wall.with(cabinetRun: bimkit.core.CabinetRun("preview", "Cabinets", along, count.max(1),
      side == "positive"));
    issues = problem == "" ? tool.auditWall(plan, level, wall, along) : [];
  }

  /** The wall under the pointer and the place along it, on the grid when it is on. */
  public static function spot(editor:ArchitectureSession, frame:PlanFrame, px:Float,
      py:Float):Null<{
        wall:bimkit.core.Wall,
        along:Int
      }> {
    final x = frame.view.worldX(px);
    final y = frame.view.worldY(py);
    final hit = PlanDrawing.element(frame.level, x, y, 5 / frame.view.scale);
    if (hit == null) return null;
    final wall = frame.level.walls.find(w -> w.id == hit || w.openings.exists(o -> o.id == hit));
    if (wall == null) return null;
    final step = editor.camera.snap ? 100 : 1;
    return {wall: wall, along: Math.round((wall.vertical ? y - wall.y : x - wall.x) / step) * step};
  }

  /** Audits the services again only when `last` was for another place, plan or setting. */
  public static function at(editor:ArchitectureSession, frame:PlanFrame, px:Float, py:Float,
      last:Null<CabinetGhost>):Null<CabinetGhost> {
    final spot = spot(editor, frame, px, py);
    if (spot == null) return null;
    final tool = CabinetToolState.shared;
    if (last != null && last.plan == editor.plan && last.wall.id == spot.wall.id && last.asked == spot.along
      && last.count == tool.count() && last.side == tool.side) {
      return last;
    }
    return CabinetGhost(editor.plan, frame.level, spot.wall, spot.along);
  }
}

/** Capture the input and camera at press time. Resolve the HXON edit only on release. */
class PlanCreation implements Observable {
  public final base:Plan;
  public final tool:String;
  public private(set) var outline:Rect;
  public private(set) var caption:String = "";
  final snap:Bool;
  public private(set) var guideX:Null<SnapTarget>;
  public private(set) var guideY:Null<SnapTarget>;
  public private(set) var objectTarget:Null<archkit.ObjectSnap>;
  final xs:DrawingSnap;
  final ys:DrawingSnap;
  public final startX:Int;
  public final startY:Int;
  public private(set) var stair:Null<bimkit.core.Stair>;
  final floorIndex:Int;
  final winders:Int;
  final stringerWidth:Int;
  final railHeight:Int;
  final railing:bimkit.core.Stair.RailingSpec;
  final layout:String;
  final risers:Int;
  final headroom:Int;
  final length:Int;
  final assembly:String;
  final width:Int;
  final depth:Int;
  final room:Null<bimkit.core.Space>;
  public private(set) var x:Int = 0;
  public private(set) var y:Int = 0;
  var vertical:Bool = false;
  final direction = archkit.DraftVector();
  var lastX = 0.0;
  var lastY = 0.0;
  var lastShift = false;
  public private(set) var input = "";

  public function wallDistance():Int {
    if (!input.contains(",")) return input == "" ? length : archkit.DraftDistance.parse(input);
    final pair = archkit.DraftDistance.pair(input);
    if (pair == null || (pair.x == 0) == (pair.y == 0)) return -1;
    return (Math.abs(pair.x + pair.y)).toInt();
  }

  public function typeDistance(key:haxeon.ui.core.UiKey):Bool {
    final text = DraftInput.type(input, key);
    if (text == null) return false;
    input = text;
    move(lastX, lastY, lastShift);
    return true;
  }

  public static function dimension(text:String):Int {
    var value = 0;
    for (code in text.codePoints()) {
      final digit = code - 48;
      if (digit < 0 || digit > 9 || value > 10000000) return -1;
      value = value * 10 + digit;
    }
    return value == 0 && text != "" ? -1 : value;
  }

  public function new(editor:ArchitectureSession, public final frame:PlanFrame, px:Float, py:Float) {
    base = editor.plan;
    tool = editor.tool;
    snap = editor.camera.snap;
    floorIndex = editor.floorIndex;
    width = dimension(tool == "Stair" ? editor.stairWidth : editor.roomWidth);
    layout = editor.stairLayout;
    winders = editor.stairStyle.startsWith("wind") ? 3 : 0;
    stringerWidth = editor.stairStyle.endsWith("open") ? 60 : 0;
    railHeight = editor.stairStyle == "solid" || editor.stairStyle == "wind" ? 0 : 950;
    railing = railHeight == 0 ? bimkit.core.Stair.RailingSpec.preset("both", "match", "none", false)
      : bimkit.core.Stair.RailingSpec.preset(editor.stairSides, editor.stairFinish, editor.stairInfill,
      editor.stairGuard);
    risers = dimension(editor.stairRisers);
    headroom = dimension(editor.stairHeadroom);
    depth = dimension(editor.roomDepth);
    xs = PlanSnaps.creation(frame.level, true, frame.reference, frame.guides);
    ys = PlanSnaps.creation(frame.level, false, frame.reference, frame.guides);
    length = dimension(editor.wallLength);
    assembly = editor.wallAssembly;
    final anchor = editor.wallStart;
    final wx = frame.view.worldX(px);
    final wy = frame.view.worldY(py);
    guideX = snap ? xs.pick(wx, wy, frame.view.scale, 0, 6) : null;
    guideY = snap ? ys.pick(wy, wx, frame.view.scale, 0, 6) : null;
    final first = snap && anchor == null && (tool == "Wall" || tool == "Room")
      ? archkit.ObjectSnap.pick(frame.level, wx, wy, frame.view.scale) : null;
    startX = anchor == null ? (first?.x ?? coordinate(wx, guideX, snap)) : anchor.x;
    startY = anchor == null ? (first?.y ?? coordinate(wy, guideY, snap)) : anchor.y;
    room = tool == "Partition" ? frame.hit(frame.level, px, py) : null;
    outline = Rect(px, py, 0, 0);
    move(px, py);
  }

  /** Reuse the snap targets between clicks while the segment and view stay unchanged. */
  public function matchesWall(editor:ArchitectureSession, current:PlanFrame):Bool {
    final anchor = editor.wallStart;
    return anchor != null && base == editor.plan && tool == "Wall" && editor.tool == tool
      && frame.reference?.id == current.reference?.id && frame.level.id == current.level.id && anchor.x == startX
      && anchor.y == startY
      && length == dimension(editor.wallLength) && snap == editor.camera.snap && assembly == editor.wallAssembly
      && frame.view.originX == current.view.originX && frame.view.originY == current.view.originY
      && frame.view.scale == current.view.scale;
  }

  static function coordinate(at:Float, target:Null<SnapTarget>, snap:Bool):Int {
    if (!snap) return Math.round(at);
    return target == null ? Math.round(at / 100) * 100 : Math.round(target.at);
  }

  public function move(px:Float, py:Float, shift:Bool = false):Void {
    final wx = frame.view.worldX(px);
    final wy = frame.view.worldY(py);
    if (tool != "Partition" && snap) {
      guideX = xs.pick(wx, wy, frame.view.scale, 0, 6);
      guideY = ys.pick(wy, wx, frame.view.scale, 0, 6);
    }
    x = coordinate(wx, tool == "Partition" ? null : guideX, snap);
    y = coordinate(wy, tool == "Partition" ? null : guideY, snap);
    final target = snap && (tool == "Wall" || tool == "Room")
      ? archkit.ObjectSnap.pick(frame.level, wx, wy, frame.view.scale,
      tool == "Wall" ? {x: startX, y: startY} : null) : null;
    objectTarget = null;
    if (target != null) {
      x = target.x;
      y = target.y;
      guideX = null;
      guideY = null;
    }
    if (tool == "Stair") {
      stair = null;
      outline = Rect(px, py, 0, 0);
      if (floorIndex + 1 >= base.levels.length) {
        caption = "Add a storey above before drawing stairs";
        return;
      }
      vertical = Math.abs(y - startY) > Math.abs(x - startX);
      if (vertical) {
        x = startX;
        guideX = null;
      }
      else {
        y = startY;
        guideY = null;
      }
      final run = Math.round(Math.abs(vertical ? y - startY : x - startX));
      final direction = if (vertical)(if (y > startY) "north" else "south") else if (x > startX) "east" else "west";
      final spec = bimkit.core.Stair.StairSpec("preview", "Stair", frame.level.id, base.levels[floorIndex + 1].id,
        startX, startY, direction, run, width, risers, headroom, layout, winders, stringerWidth, 40, railHeight, 900, 0,
        winders > 0, railing);
      if (run > 0 && width > 0) {
        final r = bimkit.core.Stair.span(spec, 0, run);
        outline = Rect(frame.x(r.x), frame.y(r.north()), r.width * frame.view.scale, r.depth * frame.view.scale);
      }
      final model = base.building;
      switch (bimkit.core.Stair.resolve(spec, base.levels, model.columns, model.beams, model.stairs)) {
        case Ok(s):
          stair = s;
          caption = s.count + " risers  ·  " + Math.round(s.riser) + " mm rise  ·  " + Math.round(s.strips[0].going)
            + " mm tread";
        case Err(reason): caption = reason;
      }
      return;
    }
    if (tool == "Wall") {
      lastX = px;
      lastY = py;
      lastShift = shift;
      final length = wallDistance();
      direction.update(x * 1.0 - startX, y * 1.0 - startY, shift);
      vertical = direction.axis == "Y" || (direction.axis == "" && Math.abs(direction.y) > Math.abs(direction.x));
      if (vertical) x = startX;
      else y = startY;
      final pair = archkit.DraftDistance.pair(input);
      if (pair != null && length > 0) {
        vertical = pair.x == 0;
        x = startX + pair.x;
        y = startY + pair.y;
      } else if (length > 0 && (x != startX || y != startY)) {
        if (vertical) y = startY + (y < startY ? -length : length);
        else x = startX + (x < startX ? -length : length);
      }
      if (vertical || length > 0) guideX = null;
      if (!vertical || length > 0) guideY = null;
      final span = Math.abs(vertical ? y * 1.0 - startY : x * 1.0 - startX);
      outline = Rect(frame.x(Math.min(x, startX)) - 1, frame.y(Math.max(y, startY)) - 1,
        vertical ? 3 : span * frame.view.scale + 2, vertical ? span * frame.view.scale + 2 : 3);
      caption = if (input != "") input + "  ·  "
        + (if (length < 0)(if (input.contains(",")) "Wall needs X,0 or 0,Y" else "Use whole mm or metres like 2.5m")
        else if (span == 0) "Point along the wall" else span + " mm  ·  Enter to place") else if (length < 0)
        "Enter a positive length in mm" else span + " mm  ·  Type length  ·  "
        + (if (direction.axis == "") "Shift locks axis" else direction.axis + " locked");
    } else if (tool == "Partition") {
      vertical = Math.abs(y - startY) >= Math.abs(x - startX);
      final s = room;
      if (s == null) {
        caption = "Start inside a room";
        return;
      }
      final span = base.followsWalls(s.id) ? PlanDrawing.divider(frame.level, vertical,
        vertical ? startX : startY, vertical ? startY : startX) : null;
      final low = if (span == null)(if (vertical) s.y else s.x) else span.low;
      final high = if (span == null)(if (vertical) s.north() else s.east()) else span.high;
      final size = (high * 1.0 - low) * frame.view.scale;
      outline = vertical ? Rect(frame.x(startX) - 1, frame.y(high), 2, size)
        : Rect(frame.x(low), frame.y(startY) - 1, size, 2);
      caption = (vertical ? "Vertical  ·  " + (startX - s.x) : "Horizontal  ·  " + (startY - s.y)) + " mm";
    } else {
      if (width > 0) x = startX + (x < startX ? -width : width);
      if (depth > 0) y = startY + (y < startY ? -depth : depth);
      if (width > 0) guideX = null;
      if (depth > 0) guideY = null;
      final w = Math.abs(x - startX);
      final d = Math.abs(y - startY);
      outline = Rect(frame.x(Math.min(x, startX)), frame.y(Math.max(y, startY)),
        w * frame.view.scale, d * frame.view.scale);
      caption = w + " × " + d + " mm";
    }
    if (target != null && target.x == x && target.y == y) objectTarget = target;
  }

  public function result():Result<Plan, String> {
    if (tool == "Stair") {
      final s = stair;
      if (s == null) return Err(caption);
      return Authoring.stair(base, floorIndex, {
        x: startX,
        y: startY,
        direction: s.spec.direction,
        run: s.spec.run,
        width: width,
        risers: risers,
        headroom: headroom,
        layout: layout,
        winders: winders,
        stringerWidth: stringerWidth,
        railHeight: railHeight,
        railing: railing
      });
    }
    if (tool == "Wall") {
      final length = wallDistance();
      if (length < 0) return Err("Enter a positive length in mm");
      if (assembly == "") return Err("Define a wall assembly in HXON first");
      if (length > 0 && Math.abs(x * 1.0 - startX) + Math.abs(y * 1.0 - startY) != length)
        return Err("Wall endpoint outside the coordinate range");
      return Authoring.wall(base, frame.level.id, {x: startX, y: startY, ex: x, ey: y}, assembly);
    }
    if (tool == "Partition") {
      final s = room;
      if (s == null) return Err("Start inside a room");
      return Authoring.partition(base, s.id, vertical, vertical ? startX : startY, vertical ? startY : startX);
    }
    if (width < 0 || depth < 0) return Err("Use positive whole millimetres or leave dimensions blank");
    if (x == startX || y == startY) return Err("Drag a rectangle or enter both dimensions");
    final left = x.min(startX);
    final bottom = y.min(startY);
    final w = x.max(startX) - left;
    final d = y.max(startY) - bottom;
    if (tool == "Extend") {
      final part = bimkit.core.FootprintPart("", left, bottom, w, d);
      final matches =
        frame.level.spaces.filter(s -> s.parts.exists(p -> p.contains(startX, startY) && p.touches(part)));
      if (matches.length != 1) return Err("Start on the exposed edge of one room");
      return Authoring.extend(base, matches[0].id, left, bottom, w, d);
    }
    return Authoring.room(base, frame.level.id, left, bottom, w, d);
  }

  public static function click(editor:ArchitectureSession, frame:PlanFrame, px:Float, py:Float):Result<Plan, String> {
    final level = frame.level;
    final x = frame.view.worldX(px);
    final y = frame.view.worldY(py);
    if (editor.tool == "Balcony" || editor.tool == "Terrace") {
      final hit = PlanDrawing.element(level, x, y, 5 / frame.view.scale);
      for (w in level.walls) {
        if (w.id == hit || w.openings.exists(o -> o.id == hit)) {
          final u = w.vertical ? y - w.y : x - w.x;
          final step = editor.camera.snap ? 100 : 1;
          return Authoring.deck(editor.plan, w.id, editor.tool.toLowerCase(), Math.round(u / step) * step);
        }
      }
      return Err("Click a straight exterior room wall or its door");
    }
    if (editor.tool == "Cabinets") {
      final spot = CabinetGhost.spot(editor, frame, px, py);
      if (spot == null) return Err("Click a standalone wall to place cabinets");
      final next = CabinetToolState.shared;
      return archkit.CabinetEdit.placeAt(editor.plan, spot.wall.id, spot.along, next.count(), next.side);
    }
    if (editor.tool == "Column") {
      final width = dimension(editor.columnWidth);
      final depth = dimension(editor.columnDepth);
      if (width <= 0 || depth <= 0) return Err("Enter a positive column width and depth in mm");
      final snap = editor.camera.snap;
      final target = snap ? archkit.ObjectSnap.pick(level, x, y, frame.view.scale) : null;
      final cx = target?.x ?? coordinate(x,
        snap ? PlanSnaps.creation(level, true, frame.reference, frame.guides).pick(x, y, frame.view.scale, 0, 6) : null,
        snap);
      final cy = target?.y ?? coordinate(y,
        snap ? PlanSnaps.creation(level, false, frame.reference, frame.guides).pick(y, x, frame.view.scale, 0,
        6) : null, snap);
      return Authoring.column(editor.plan, level.id, editor.topStorey(), cx, cy, width, depth);
    }
    if (editor.tool == "Door" || editor.tool == "Window") {
      final spec = try editor.openingSpec();
      for (room in level.polygons) {
        for (part in room.parts) {
          if (!part.floor
            && bimkit.core.PolygonRoom.contains(part.path, x, y)) {
            if (editor.openingCount() != 1) return Err("Place one opening at a time on polygon walls");
            final step = editor.camera.snap ? 100 : 1;
            return spec.place(editor.plan, part.id, Math.round((part.along(x, y) - spec.width / 2) / step) * step);
          }
        }
      }
      final placement = PlanOpening.placement(frame, x, y, editor.tool == "Door", editor.camera.snap, spec,
        editor.openingCount());
      if (placement == null) return Err("Select a wall");
      if (placement.problem != "") return Err(placement.problem);
      if (placement.offsets.length > 0)
        return Authoring.openingArray(editor.plan, placement.wall.id, spec, placement.offsets.length);
      return spec.place(editor.plan, placement.wall.id, (placement.along).toInt());
    }
    final id = PlanDrawing.element(level, x, y, 5 / frame.view.scale);
    if (editor.tool == "Promote") {
      if (id != null) return Err("Click inside an unclaimed enclosure");
      return Authoring.promote(editor.plan, level.id, Math.round(x), Math.round(y), editor.roomName);
    }
    if (editor.tool == "Join") {
      final seams = archkit.WallEdit.seams(level);
      var nearest = 10.0;
      var index = -1;
      for (i in 0...seams.length) {
        final seam = seams[i];
        final distance = Math.max(Math.abs(frame.x(seam.x) - px), Math.abs(frame.y(seam.y) - py));
        if (distance <= nearest) {
          index = i;
          nearest = distance;
        }
      }
      if (index < 0) return Err("Click a seam between matching straight walls");
      return archkit.WallEdit.join(editor.plan, seams[index].first, seams[index].second);
    }
    if (editor.tool == "Remove") {
      final flight = PlanDrawing.stair(editor.plan, level, x, y);
      if (flight != null) return Authoring.remove(editor.plan, flight);
      final column = PlanDrawing.column(editor.plan, level, x, y);
      if (column != null) return Authoring.remove(editor.plan, column);
      final beam = PlanDrawing.beam(editor.plan, level, x, y);
      if (beam != null) return Authoring.remove(editor.plan, beam);
      final hit = frame.hit(level, px, py);
      if (hit != null && (id == null || level.slabs.exists(p -> p.id == id)))
        return Authoring.remove(editor.plan, hit.id);
      if (id == null) return Err("Select a room or opening");
      return Authoring.remove(editor.plan, id);
    }
    if (id == null) return Err("Select a wall");
    if (editor.tool == "Merge") return Authoring.merge(editor.plan, id);
    for (w in level.walls) {
      if (w.id == id) {
        if (editor.tool == "Split") {
          final step = editor.camera.snap ? 100 : 1;
          return archkit.WallEdit.split(editor.plan, id, Math.round((w.vertical ? y : x) / step) * step);
        }
      }
    }
    return Err("Select a wall");
  }
}
