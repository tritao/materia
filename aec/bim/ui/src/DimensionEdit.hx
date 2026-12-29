package materia.bim.ui;

import haxeon.ui.core.UiKey;
import materia.arch.ClearDimension;
import materia.arch.FloorMeasure.FloorSpan;
import materia.arch.Plan;
import materia.arch.RoomResize;
import materia.bim.core.Boundary.Face;
import materia.bim.core.Storey;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import std.Observable;

/** Position dimensions outside the walls that overlap each measured section. */
struct DimensionLayout {
  public final widthY:Float;
  public final depthX:Float;
  public final onRight:Bool;

  public static function place(frame:PlanFrame, level:Storey, span:FloorSpan):DimensionLayout {
    var top = span.north;
    var left = span.west;
    var right = span.east;
    for (wall in level.walls) {
      if (wall.right() > span.west && wall.left() < span.east) top = Math.max(top, wall.top());
      if (wall.top() > span.south && wall.bottom() < span.north) {
        left = Math.min(left, wall.left());
        right = Math.max(right, wall.right());
      }
    }
    final onRight = right - span.east < span.west - left;
    return DimensionLayout(frame.y(top) - 24, onRight ? frame.x(right) + 24 : frame.x(left) - 24, onRight);
  }
}

/** Local, cancellable absolute measurement entry. Every preview uses the same snapshot. */
class DimensionEdit implements Observable {
  public private(set) var centre = false;
  public private(set) var midpoint = false;
  final previous:String;

  public function distance():Float {
    final p = dimension.position;
    return if (p == null) dimension.length else if (midpoint) p.length / 2 else p.distance(dimension.kind == "end",
      centre);
  }

  public private(set) var locked:Bool;
  public private(set) var side:Face;
  /** The value as typed, with an optional "m" or "mm" suffix. */
  var typed:String = "";

  /** The typed value in the dimension's own unit, which the plan draws after it. */
  public var input:String {
    get {
      if (typed.endsWith("mm")) return typed.removeSuffix("mm");
      if (!typed.endsWith("m")) return typed;
      // Tenths of a millimetre hide the rounding error of the conversion.
      return '${Math.fround(Float.parse(typed.removeSuffix("m")).unwrapOr(Math.NaN) * 10000) / 10}';
    }
  }

  final owner:Null<ArchitectureSession>;
  var room:String = "";
  public private(set) var problem:String = "";
  public private(set) var preview:Plan;

  public function new(public private(set) var dimension:PlanDimension, final scale:Float = 1.0,
      ?owner:ArchitectureSession) {
    this.owner = owner;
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
    final plan = editor.plan;
    final index = editor.floorIndex;
    if (frame.level.polygons.length > 0) {
      for (item in PlanDimension.polygonLabels(plan, index, frame, selected)) {
        if (item.hit(x, y, frame.view.scale)) return DimensionEdit(item, frame.view.scale, editor);
      }
      if (frame.level.spaces.length == 0) return null;
    }
    final chain = PlanDimension.chain(plan, index, frame, selected, editor.showTags);
    for (item in chain) {
      if (item.hit(x, y, frame.view.scale)) return DimensionEdit(item, frame.view.scale, editor);
    }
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
    } else {
      section = room != null ? FloorSpan(room.x, room.east(), room.y, room.north())
        : FloorSpan(frame.west, frame.east, frame.south, frame.north);
    }
    final layout = DimensionLayout.place(frame, level, section);
    for (horizontal in [true, false]) {
      final px = horizontal ? frame.x(section.west) : layout.depthX;
      final py = horizontal ? layout.widthY : frame.y(section.south);
      final item = PlanDimension(plan, index, {
        horizontal: horizontal,
        length: horizontal ? section.width() : section.depth(),
        kind: "extent",
        target: "",
        x: px,
        y: py,
        reverse: !horizontal && layout.onRight,
        selected: selected
      }, {roomId: id});
      if (!item.hit(x, y, frame.view.scale)) continue;
      if (!clear) return DimensionEdit(item, frame.view.scale, editor);
      return switch ClearDimension.bind(plan, index, id, horizontal) {
        case Err(_): null;
        case Ok(value): DimensionEdit(PlanDimension.room(value, px, py), frame.view.scale, editor);
      };
    }
    return null;
  }

  public function current(editor:ArchitectureSession, id:Null<String>, selected:String = ""):Bool {
    final spec = dimension.placement;
    if (spec != null) {
      return editor.openingCount() == 1 && editor.plan == dimension.base
        && editor.draft == editor.accepted
        && editor.floorIndex == dimension.index && editor.tool == (spec.kind == "door" ? "Door" : "Window")
        && spec.typeId == (spec.kind == "door" ? editor.doorType : editor.windowType);
    }
    return editor.tool == "Select" && editor.draft == editor.accepted
      && editor.plan == dimension.base && editor.floorIndex == dimension.index && dimension.roomId == id
      && (dimension.selected == "" || dimension.selected == selected)
      && (dimension.kind != "clear" || editor.clearFaces);
  }

  /** Whether this changed value still belongs to the plan shown. A new selection drops it separately. */
  public function pendingIn(editor:ArchitectureSession):Bool
    return editor.typedDimension == this && editor.tool == "Select" && editor.draft == editor.accepted
      && editor.plan == dimension.base && editor.floorIndex == dimension.index && editor.localRoom == room
      && (dimension.kind != "clear" || editor.clearFaces);

  public function type(key:UiKey):Bool {
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue;
    final keypad = UiKey.Kp0.rawValue;
    if (key == UiKey.M && typed != "" && dimension.kind != "wallAngle") {
      // After a number M is a unit, as it is while drawing a wall. "mm" is complete.
      if (!typed.endsWith("mm") && Float.parse(typed.removeSuffix("m")).isOk())
        typed += "m";
    } else if (key == UiKey.M && dimension.position != null) {
      midpoint = !midpoint;
      locked = midpoint;
      centre = true;
    } else if (key == UiKey.L && dimension.canLock()) {
      locked = !locked;
      midpoint = false;
    } else if (key == UiKey.C && dimension.position != null && !midpoint) centre = !centre;
    else if (key == UiKey.Space && dimension.position != null && !midpoint) dimension = dimension.oppositeOffset(scale);
    else if (key == UiKey.Space && dimension.canFlip()) side = RoomResize.opposite(side);
    // Delete edits the value here, never the element behind it.
    else if (key == UiKey.Delete) typed = "";
    else if (key == UiKey.Backspace)
      typed = typed == "" ? "" : typed.slice(typed.startIndex(), typed.indexBefore(typed.endIndex()));
    else if (key == UiKey.Minus || key == UiKey.KpSubtract)
      typed = typed.startsWith("-") ? typed.removePrefix("-") : "-" + typed;
    else if (key == UiKey.Period || key == UiKey.Comma) {
      if (!typed.contains(".") && !typed.endsWith("m")) typed += ".";
    } else {
      final digit = code >= keypad ? code - keypad : code - zero;
      if (digit < 0 || digit > 9) return false;
      if (typed.codePointCount() < 12 && !typed.endsWith("m")) typed += '${digit}';
    }
    if (typed != "" && midpoint) {
      // A typed distance replaces the centring.
      midpoint = false;
      locked = false;
    }
    refresh();
    final editor = owner;
    if (editor != null) {
      room = editor.localRoom;
      editor.typedDimension = this;
      editor.reportPreviewError("");
    }
    return true;
  }

  public function refresh():Void {
    preview = dimension.base;
    problem = "";
    if (typed.endsWith(".") || typed == "-") {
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
