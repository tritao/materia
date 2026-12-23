package app;

import app.FloorPlanEdit.PlanFrame;
import archkit.ClearDimension;
import archkit.FloorMeasure.FloorSpan;
import archkit.Plan;
import archkit.RoomResize;
import bimkit.core.Boundary.Face;
import bimkit.core.Storey;
import haxeon.ui.core.UiKey;
import std.Observable;

/** Position dimensions outside the walls that overlap each measured section. */
struct DimensionLayout {
  public final widthY:Float;
  public final depthX:Float;
  public final onRight:Bool;

  public static function place(frame:PlanFrame, level:Storey, span:FloorSpan):DimensionLayout {
    var top = span.north, left = span.west, right = span.east;
    for (wall in level.walls) {
      if (wall.right() > span.west && wall.left() < span.east) top = Math.max(top, wall.top());
      if (wall.top() > span.south && wall.bottom() < span.north) {
        left = Math.min(left, wall.left());
        right = Math.max(right, wall.right());
      }
    }
    final onRight = right - span.east < span.west - left;
    return new DimensionLayout(frame.y(top) - 24, onRight ? frame.x(right) + 24 : frame.x(left) - 24, onRight);
  }
}

/** Local, cancellable absolute measurement entry. Every preview uses the same snapshot. */
class DimensionEdit implements Observable {
  public var dimension(default, null):PlanDimension;
  public var centre(default, null) = false;
  public var midpoint(default, null) = false;
  final previous:String;
  final scale:Float;

  public function distance():Float {
    final p = dimension.position;
    return p == null ? dimension.length : midpoint ? p.length / 2 : p.distance(dimension.kind == "end", centre);
  }

  public var locked(default, null):Bool;
  public var side(default, null):Face;
  public var input(default, null):String = "";
  public var problem(default, null):String = "";
  public var preview(default, null):Plan;

  public function new(dimension:PlanDimension, scale:Float = 1.0) {
    this.scale = scale;
    this.dimension = dimension;
    previous = dimension.positionLock();
    midpoint = previous == "centred";
    centre = midpoint || previous == "centreOffset" || previous == "centreEnd";
    locked = dimension.locked();
    side = dimension.preferred;
    preview = dimension.base;
  }

  public static function pick(editor:ArchitectureSession, frame:PlanFrame, id:Null<String>,
      x:Float, y:Float, selected:String = ""):Null<DimensionEdit> {
    if (editor.tool != "Select" || editor.draft != editor.accepted) return null;
    final plan = editor.plan, index = editor.floorIndex;
    if (frame.level.polygons.length > 0) {
      for (item in PlanDimension.polygonLabels(plan, index, frame, selected))
        if (item.hit(x, y, frame.view.scale)) return new DimensionEdit(item, frame.view.scale);
      return null;
    }
    final chain = PlanDimension.chain(plan, index, frame, selected, editor.showTags);
    for (item in chain) if (item.hit(x, y, frame.view.scale)) return new DimensionEdit(item, frame.view.scale);
    if (chain.length > 0) return null;
    final level = frame.level;
    final room = level.spaces.find(s -> s.id == id);
    var section:FloorSpan;
    var clear = false;
    if (editor.clearFaces && (room != null || (level.spaces.length == 0 && plan.enclosures(index).length == 1))) {
      final measure = room != null ? plan.roomMeasure(level, room) : plan.enclosureMeasure(level,
        plan.enclosures(index)[0]);
      if (measure.clear == null) return null;
      section = measure.clear;
      clear = true;
    } else section = room != null ? new FloorSpan(room.x, room.east(), room.y, room.north())
      : new FloorSpan(frame.west, frame.east, frame.south, frame.north);
    final layout = DimensionLayout.place(frame, level, section);
    for (horizontal in [true, false]) {
      final px = horizontal ? frame.x(section.west) : layout.depthX;
      final py = horizontal ? layout.widthY : frame.y(section.south);
      final item = new PlanDimension(plan, index, id, horizontal, horizontal ? section.width() : section.depth(),
        "extent", "", px, py, !horizontal && layout.onRight, selected);
      if (!item.hit(x, y, frame.view.scale)) continue;
      if (!clear) return new DimensionEdit(item, frame.view.scale);
      return switch ClearDimension.bind(plan, index, id, horizontal) {
        case Err(_): null;
        case Ok(value): new DimensionEdit(PlanDimension.room(value, px, py));
      };
    }
    return null;
  }

  public function current(editor:ArchitectureSession, id:Null<String>, selected:String = ""):Bool {
    final spec = dimension.placement;
    if (spec != null) return editor.openingCount() == 1 && editor.plan == dimension.base
      && editor.draft == editor.accepted
      && editor.floorIndex == dimension.index && editor.tool == (spec.kind == "door" ? "Door" : "Window")
      && spec.typeId == (spec.kind == "door" ? editor.doorType : editor.windowType);
    return editor.tool == "Select" && editor.draft == editor.accepted
      && editor.plan == dimension.base && editor.floorIndex == dimension.index && dimension.roomId == id
      && (dimension.selected == "" || dimension.selected == selected)
      && (dimension.kind != "clear" || editor.clearFaces);
  }

  public function type(key:UiKey):Bool {
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue;
    final keypad = UiKey.Kp0.rawValue;
    if (key == UiKey.M && dimension.position != null) {
      midpoint = !midpoint;
      locked = midpoint;
      centre = true;
      input = "";
    } else if (key == UiKey.L && dimension.canLock()) {
      locked = !locked;
      midpoint = false;
    } else if (midpoint) return false;
    else if (key == UiKey.C && dimension.position != null) centre = !centre;
    else if (key == UiKey.Space && dimension.position != null) dimension = dimension.oppositeOffset(scale);
    else if (key == UiKey.Space && dimension.canFlip()) side = RoomResize.opposite(side);
    else if (key == UiKey.Backspace) input = input.substr(0, (Math.max(0, input.length - 1)).toInt());
    else if (key == UiKey.Minus || key == UiKey.KpSubtract)
      input = input.startsWith("-") ? input.substr(1) : "-" + input;
    else if (key == UiKey.Period || key == UiKey.Comma) {
      if (!input.contains(".")) input += ".";
    } else {
      final digit = code >= keypad ? code - keypad : code - zero;
      if (digit < 0 || digit > 9) return false;
      if (input.length < 12) input += '${digit}';
    }
    refresh();
    return true;
  }

  public function refresh():Void {
    preview = dimension.base;
    problem = "";
    if (input.endsWith(".")) {
      problem = dimension.kind == "wallAngle" ? "Complete the angle in degrees" : "Complete the size in mm";
      return;
    }
    switch dimension.apply(input == "" ? distance() : Float.parse(input).unwrapOr(Math.NaN), side, locked, centre,
      midpoint, previous) {
      case Err(error): problem = error;
      case Ok(plan): preview = plan;
    }
  }
}
