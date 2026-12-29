package materia.bim.ui;

import materia.arch.ClearDimension;
import materia.arch.DimensionLock;
import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.arch.RoomResize;
import materia.arch.WallEdit;
import materia.bim.core.Boundary.Face;
import materia.bim.ui.FloorPlanEdit.PlanFrame;

/** Screen geometry and target metadata for a `PlanDimension`. */
typedef PlanDimensionGeometry = {
  horizontal:Bool,
  length:Float,
  kind:String,
  target:String,
  x:Float,
  y:Float,
  reverse:Bool,
  selected:String
}

/** Optional semantic bindings attached to a `PlanDimension`. */
typedef PlanDimensionBinding = {
  ?roomId:String,
  ?clear:ClearDimension,
  ?position:materia.arch.OpeningPosition,
  ?placement:materia.arch.OpeningSpec,
  ?gapDriver:String,
  ?polygon:materia.arch.PolygonAngle
}

/** One displayed measurement. Drawing and picking use the same screen endpoints. */
class PlanDimension {
  public final base:Plan;
  public final roomId:Null<String>;
  public final horizontal:Bool;
  public final length:Float;
  public final kind:String;
  public final target:String;
  public final x:Float;
  public final y:Float;
  public final reverse:Bool;
  public final selected:String;
  public final gapDriver:String;
  public final polygon:Null<materia.arch.PolygonAngle>;
  public function unit():String return kind == "wallAngle" ? "°" : " mm";
  public function labelWidth():Float return (kind == "wallAngle" ? 46.0 : 68.0) + (locked() ? 16 : 0);
  public final preferred:Face;
  public final clear:Null<ClearDimension>;
  public final position:Null<materia.arch.OpeningPosition>;
  public final placement:Null<materia.arch.OpeningSpec>;

  public function new(plan:Plan, public final index:Int, geometry:PlanDimensionGeometry,
      ?binding:PlanDimensionBinding) {
    horizontal = geometry.horizontal;
    length = geometry.length;
    kind = geometry.kind;
    target = geometry.target;
    x = geometry.x;
    y = geometry.y;
    reverse = geometry.reverse;
    selected = geometry.selected;
    roomId = binding?.roomId;
    this.polygon = binding?.polygon;
    this.position = binding?.position;
    this.placement = binding?.placement;
    gapDriver = binding?.gapDriver ?? "";
    base = plan;
    this.clear = binding?.clear;
    preferred = if (clear != null) clear.preferred else if (horizontal) East else North;
  }

  public static function room(d:ClearDimension, x:Float, y:Float):PlanDimension
    return PlanDimension(d.base, d.index, {
      horizontal: d.horizontal,
      length: d.length,
      kind: "clear",
      target: "",
      x: x,
      y: y,
      reverse: false,
      selected: ""
    }, {
      roomId: d.roomId,
      clear: d
    });

  public function canLock():Bool return kind == "clear" ? roomId != null : kind != "extent"
    && (kind != "gap" || gapDriver != "");
  public function canFlip():Bool return polygon == null && kind != "offset" && kind != "end" && kind != "gap";
  public function positionLock():String
    return position == null || placement != null
      ? "" : materia.arch.OpeningPosition.lockAt(base, target, kind == "end");

  public function locked():Bool {
    if (polygon != null) {
      return kind == "wallAngle" ? base.angleLock(polygon.wall.start.id) != 0
        : base.lengthLock(polygon.wall.start.id) != 0;
    }
    if (kind == "gap") {
      final link = materia.arch.OpeningAlignment.find(base, target);
      return link != null && materia.arch.OpeningAlignment.isGap(link, gapDriver);
    }
    if (position != null) return positionLock() != "";
    final id = roomId;
    if (kind == "clear") return id != null && DimensionLock.has(base, id, horizontal);
    return canLock() && DimensionLock.pinned(base, target, kind);
  }

  public function axis(scale:Float):materia.project.drawing.DimensionAxis
    return materia.project.drawing.DimensionAxis(x, y, horizontal, polygon == null ? length * scale : 0);

  public function hit(px:Float, py:Float, scale:Float):Bool
    return polygon != null ? Math.abs(px - x) <= labelWidth() / 2
      && Math.abs(py - y) <= 11 : axis(scale).hit(px, py, target == "" ? 42 : 28);

  public function oppositeOffset(scale:Float):PlanDimension {
    final p = position;
    if (p == null) return this;
    final end = kind != "end";
    final shift = (p.along + p.width) * scale * (end ? 1 : -1);
    return PlanDimension(base, index, {
      horizontal: horizontal,
      length: p.distance(end, false),
      kind: end ? "end" : "offset",
      target: target,
      x: x + (horizontal ? shift : 0),
      y: y - (horizontal ? 0 : shift),
      reverse: reverse,
      selected: selected
    }, {
      roomId: roomId,
      position: p,
      placement: placement
    });
  }

  /** Pixel centres and visibility are shared by drawing, hover and click. */
  public static function polygonLabels(plan:Plan, index:Int, frame:PlanFrame, selected:String):Array<PlanDimension> {
    final result:Array<PlanDimension> = [];
    if (!selected.startsWith("hxon:")) return result;
    final scale = frame.view.scale;
    for (room in frame.level.polygons) {
      for (wall in room.parts) {
        if (!wall.floor && selected == "hxon:" + wall.id) {
          final angle = materia.arch.PolygonAngle(room, wall);
          if (wall.length() * scale > 125) {
            final inset = wall.depth * scale / 2 + 16 + Math.abs(wall.uy()) * 32;
            final p = wall.point(wall.length() / 2, (angle.sweep < 0 ? inset : -inset) / scale);
            result.push(PlanDimension(plan, index, {
              horizontal: true,
              length: Math.round(wall.length()),
              kind: "wallLength",
              target: wall.id,
              x: frame.x(p.x),
              y: frame.y(p.y),
              reverse: false,
              selected: selected
            }, {polygon: angle}));
          }
          final radius = Math.min(34.0, angle.reach * scale * 0.32);
          if (radius >= 15 && radius >= wall.depth * scale * 0.75) {
            final mid = angle.reference + angle.sweep / 2;
            final x = frame.x(wall.start.x) + (radius + 24) * Math.cos(mid);
            final y = frame.y(wall.start.y) - (radius + 24) * Math.sin(mid);
            if (!result.exists(d -> Math.abs(d.x - x) < (d.labelWidth() + 62) / 2 && Math.abs(d.y - y) < 23)) {
              result.push(PlanDimension(plan, index, {
                horizontal: true,
                length: angle.shown(),
                kind: "wallAngle",
                target: wall.id,
                x: x,
                y: y,
                reverse: false,
                selected: selected
              }, {polygon: angle}));
            }
          }
          break;
        }
      }
    }
    return result;
  }

  public static function chain(plan:Plan, index:Int, frame:PlanFrame, selected:String,
      showTags:Bool = true):Array<PlanDimension> {
    final result:Array<PlanDimension> = [];
    if (!selected.startsWith("hxon:")) return result;
    final id = selected.removePrefix("hxon:");
    for (wall in frame.level.walls) {
      final item = wall.openings.find(o -> o.id == id);
      if (wall.id != id && item == null) continue;
      final scale = frame.view.scale;
      final horizontal = !wall.vertical;
      final x = frame.x(wall.x);
      final y = frame.y(wall.y);
      final cross = horizontal ? y : x;
      final extent = horizontal ? frame.height : frame.width;
      var margin = Math.max(1, wall.assembly.thickness * scale / 2) + 22;
      // Use the same clearance for painting and picking editable dimensions.
      if (showTags && wall.openings.length > 0) {
        for (tag in materia.arch.OpeningTag.layout(plan, frame.level, frame.x(0), frame.y(0), scale)) {
          if (tag.leader || !wall.openings.exists(cut -> cut.id == tag.id)) continue;
          final edge = horizontal ? Math.abs(tag.y - y) + tag.height / 2 : Math.abs(tag.x - x) + tag.width / 2;
          margin = Math.max(margin, edge + 15);
        }
      }
      var positive = cross > extent / 2 ? cross + margin < extent - 10 : cross - margin < 10;
      for (cut in wall.openings) {
        if (cut.kind == "door" && (item == null || cut.id == id)) {
          final free = PlanDrawing.symbol(wall, cut, plan).side < 0;
          if (free ? cross + margin < extent - 10 : cross - margin > 10) positive = free;
          break;
        }
      }
      function add(at:Int, size:Int, kind:String, target:String, opposite:Bool, ?position:materia.arch.OpeningPosition,
          driver:String = ""):Void {
        final stacked = opposite && (positive ? extent - cross : cross) > margin + 36;
        final side = opposite && !stacked ? !positive : positive;
        final offset = (side ? 1 : -1) * (stacked ? margin + 25 : margin);
        result.push(PlanDimension(plan, index, {
          horizontal: horizontal,
          length: size,
          kind: kind,
          target: target,
          x: x + (horizontal ? at * scale : offset),
          y: y + (horizontal ? offset : -at * scale),
          reverse: side,
          selected: selected
        }, {
          position: position,
          gapDriver: driver
        }));
      }
      final cuts = item == null ? wall.openings.copy() : [item];
      cuts.sort((a, b) -> std.Comparison.compare(a.along, b.along));
      var start = 0;
      for (i in 0...cuts.length) {
        final cut = cuts[i];
        add(start, cut.along - start, i == 0 ? "offset" : "gap", cut.id, false,
          i == 0 ? materia.arch.OpeningPosition(wall.length, cut.width, cut.along) : null,
          i == 0 ? "" : cuts[i - 1].id);
        add(cut.along, cut.width, "opening", cut.id, false, null, "");
        start = cut.along + cut.width;
      }
      if (cuts.length > 0) {
        final last = cuts[cuts.length - 1];
        add(start, wall.length - start, "end", last.id, false,
          materia.arch.OpeningPosition(wall.length, last.width, last.along), "");
      }
      if (item == null) add(0, wall.length, "length", id, cuts.length > 0, null, "");
      break;
    }
    return result;
  }

  public function apply(mm:Float, side:Face, lock:Bool, centre:Bool = false, midpoint:Bool = false,
      ?previous:String):Result<Plan, String> {
    if (polygon != null) {
      final angle = kind == "wallAngle";
      final wasLocked = locked();
      if (lock && wasLocked && mm != length) return Err("Press L to unlock before editing");
      var next = base;
      if (wasLocked && !lock)
        next = angle ? try base.lockWallAngle(target, false) : try base.lockWallLength(target, false);
      if (mm != length)
        next = angle ? try next.setWallAngle(target, mm) : try next.setWallLength(target, mm);
      if (lock && !wasLocked) return angle ? next.lockWallAngle(target, true) : next.lockWallLength(target, true);
      return Ok(next);
    }
    if (position != null) {
      final end = kind == "end";
      final along = try position.offset(midpoint ? position.length / 2 : mm, end, centre || midpoint);
      final next = if (midpoint) "centred" else if (lock) materia.arch.OpeningPosition.reference(end, centre) else "";
      return position.edit(base, index, target, along, previous ?? positionLock(), next, placement);
    }
    if (!Math.isFinite(mm) || mm < 0 || mm > 2147483647.0) return Err("Enter a valid distance in mm");
    final release = locked() && !lock;
    if (clear != null) {
      var driver = clear;
      if (release) driver = try ClearDimension.bind(try DimensionLock.set(clear, false), index, roomId, horizontal);
      final next = try driver.setLength(mm, side);
      if (lock && !locked()) return DimensionLock.set(try ClearDimension.bind(next, index, roomId, horizontal), true);
      return Ok(next);
    }
    if (mm != Math.fround(mm)) return Err("Enter whole millimetres");
    if (kind == "gap") {
      if (lock) return materia.arch.OpeningAlignment.gap(base, target, gapDriver, mm);
      final free = release ? try materia.arch.OpeningAlignment.unlink(base, target) : base;
      return mm == length ? Ok(free) : resize(free, mm, side);
    }
    final plan = release ? try DimensionLock.pin(base, index, target, kind, false) : base;
    final next = mm == length ? plan : try resize(plan, mm, side);
    return lock && !locked() ? DimensionLock.pin(next, index, target, kind, true) : Ok(next);
  }

  function moveRoom(plan:Plan, owner:String, face:Face, at:Int):Result<Plan, String> {
    return RoomResize.shared(plan.levels[index], owner, face)
      ? RoomResize.moveBoundary(plan, owner, face, at) : RoomResize.move(plan, owner, face, at);
  }

  function resize(plan:Plan, mm:Float, side:Face):Result<Plan, String> {
    final level = plan.levels[index];
    final finish = side == East || side == North;
    final delta = finish ? mm - length : length - mm;
    if (kind == "extent") {
      final room = level.spaces.find(s -> s.id == roomId);
      final bounds = PlanDrawing.bounds([level]);
      final axis = if (room != null) RoomResize.coordinate(room, side) else if (horizontal)
        (if (finish) bounds.east else bounds.west) else if (finish) bounds.north else bounds.south;
      final at = axis + delta;
      if (at < -2147483648.0 || at > 2147483647.0) return Err("Outside coordinate range");
      final wall = level.walls.find(w -> w.independent() && w.vertical == horizontal && (horizontal ? w.x : w.y) == axis
        && (room == null
        || (horizontal ? w.y < room.north() && w.endY() > room.y : w.x < room.east() && w.endX() > room.x)));
      var next:Plan;
      if (wall != null && (room == null || plan.followsWalls(room.id))) {
        next = try WallEdit.move(plan, wall.id,
          (at).toInt());
      }
      else {
        final owner = room ?? level.spaces.find(s -> RoomResize.coordinate(s, side) == axis);
        if (owner == null || plan.followsWalls(owner.id)) return Err("Select a wall to resize this extent");
        next = try moveRoom(plan, owner.id, side, (at).toInt());
      }
      final changed = next.levels[index];
      final revised = changed.spaces.find(s -> s.id == roomId);
      final box = PlanDrawing.bounds([changed]);
      final actual = if (revised != null)(if (horizontal) revised.width else revised.depth) else if (horizontal)
        box.east - box.west else box.north - box.south;
      if (actual != mm) return Err("Several walls define this extent. Select a wall");
      return Ok(next);
    }
    for (wall in level.walls) {
      if (kind == "length" && wall.id == target) {
        final axis = if (horizontal)(if (finish) wall.endX() else wall.x) else if (finish) wall.endY() else wall.y;
        final at = axis + delta;
        if (at < -2147483648.0 || at > 2147483647.0) return Err("Outside coordinate range");
        if (wall.independent()) return WallEdit.resize(plan, wall.id, finish, (at).toInt());
        final owner = level.spaces.find(s -> s.id == wall.owner);
        if (owner == null || RoomResize.coordinate(owner, side) != axis) return Err("Choose the other end with Space");
        final next = try moveRoom(plan, owner.id, side, (at).toInt());
        if (!next.levels[index].walls.exists(w -> w.id == target && w.length == mm)) return Err("Wall span changed");
        return Ok(next);
      }
      for (cut in wall.openings) {
        if (cut.id == target) {
          if (kind == "opening") {
            return finish ? plan.setLength(target, "width", mm)
              : materia.arch.Authoring.resizeOpeningStart(plan, cut, length - mm);
          }
          final offset = cut.along + (kind == "end" ? length - mm : mm - length);
          return plan.setLength(target, "along", offset);
        }
      }
    }
    return Err("Missing dimension");
  }
}
