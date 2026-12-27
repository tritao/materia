package app.bim;

import app.ui.DraftInput;
import archkit.Plan;
import archkit.PlanDrawing;
import archkit.RoomResize;
import archkit.WallMeasure;
import bimkit.core.Boundary.Face;
import bimkit.core.Opening;
import bimkit.core.Space;
import bimkit.core.Storey;
import bimkit.core.Wall;
import haxeon.ui.core.UiKey;
import projectkit.drawing.DrawingCamera;
import projectkit.drawing.DrawingCamera.DrawingFrame;
import projectkit.drawing.DrawingSnap;
import projectkit.drawing.DrawingSnap.SnapTarget;
import std.Observable;

/** Fixed for a whole gesture so a changed footprint cannot move the pointer's origin. */
class PlanFrame {
  public final view:DrawingFrame;
  public final guides:Array<archkit.PlanGuide>;
  public final width:Float;
  public final height:Float;
  public final level:Storey;
  public final reference:Null<Storey>;
  public final west:Float;
  public final east:Float;
  public final north:Float;
  public final south:Float;

  public function new(level:Storey, width:Float, height:Float, ?camera:DrawingCamera, ?basis:Storey, ?reference:Storey,
      ?columns:Array<bimkit.core.Column>, ?site:terrainkit.Terrain, placing:Bool = false,
      ?guides:Array<archkit.PlanGuide>) {
    this.guides = guides ?? [];
    this.reference = reference;
    this.width = width;
    this.height = height;
    this.level = level;
    final extent = PlanDrawing.bounds([level]);
    west = extent.west;
    north = extent.north;
    east = extent.east;
    south = extent.south;
    final cam = camera ?? new DrawingCamera();
    // Fit both storeys without changing the active storey's dimension witnesses.
    final active = basis ?? level;
    final bounds = reference != null ? PlanDrawing.bounds([active, reference], columns)
      : basis != null || (columns != null && columns.length > 0) ? PlanDrawing.bounds([active], columns) : extent;
    // Allow either swing direction without moving the camera on a flip.
    // Use the existing fit margin first, leaving 12 pixels around the leaf.
    final allowance = 42 / DrawingCamera.fitScale(bounds.east - bounds.west, bounds.north - bounds.south, width, height,
      54);
    var left:Float = bounds.west, right:Float = bounds.east, bottom:Float = bounds.south, top:Float = bounds.north;
    for (wall in active.walls) {
      for (cut in wall.openings) {
        if (cut.kind == "door" && cut.width > allowance) {
          final extra = cut.width - allowance;
          if (wall.vertical) {
            left = Math.min(left, wall.x - extra);
            right = Math.max(right, wall.x + extra);
          } else {
            bottom = Math.min(bottom, wall.y - extra);
            top = Math.max(top, wall.y + extra);
          }
        }
      }
    }
    if (placing && site != null) {
      // Fit once in site axes so changing the building cannot shift the plan.
      final pose = site.placement;
      var x0 = Math.POSITIVE_INFINITY, y0 = x0, x1 = -x0, y1 = -x0;
      function include(p:terrainkit.Terrain.Vertex):Void {
        final x = pose.east(p.x, p.y), y = pose.north(p.x, p.y);
        x0 = Math.min(x0, x);
        x1 = Math.max(x1, x);
        y0 = Math.min(y0, y);
        y1 = Math.max(y1, y);
      }
      for (p in site.vertices) include(p);
      final property = site.parcel;
      if (property != null) {
        for (p in property.boundary.rings[0]) include(p);
      }
      left = x0;
      bottom = y0;
      right = x1;
      top = y1;
    } else if (site != null) {
      left = Math.min(left, site.low.x);
      bottom = Math.min(bottom, site.low.y);
      right = Math.max(right, site.high.x);
      top = Math.max(top, site.high.y);
      final plot = site.parcel;
      if (plot != null) {
        for (p in plot.boundary.rings[0]) {
          left = Math.min(left, p.x);
          bottom = Math.min(bottom, p.y);
          right = Math.max(right, p.x);
          top = Math.max(top, p.y);
        }
      }
    }
    view = cam.frame(left, bottom, right, top, width, height, 54);
  }

  public function x(mm:Float):Float return view.x(mm);
  public function y(mm:Float):Float return view.y(mm);

  public function hit(level:Storey, px:Float, py:Float):Null<Space>
    return PlanDrawing.room(level, view.worldX(px), view.worldY(py));
}

enum PlanFeature {
  PolygonCorner(point:bimkit.core.PolygonRoom.Corner);
  StairHandle(grip:StairGrip);
  RoomEdge(room:Space, face:Face);
  WallBaseline(wall:Wall, finish:Null<Bool>);
  /** Null slides the whole opening, false and true resize the start and end jambs. */
  Aperture(wall:Wall, opening:Opening, finish:Null<Bool>);
}

/** One pending pointer sample per gesture. The frame clock removes this after one tick. */
class PlanPreview implements haxeon.ui.animation.Animation {
  var edit:Null<FloorPlanEdit>;
  var x:Float = 0;
  var y:Float = 0;

  public function new() {}

  public function queue(edit:FloorPlanEdit, x:Float, y:Float):Bool {
    final schedule = this.edit == null;
    this.edit = edit;
    this.x = x;
    this.y = y;
    return schedule;
  }

  public function cancel():Void edit = null;

  public function flush():Void {
    final current = edit;
    edit = null;
    current?.move(x, y);
  }

  public function advance(deltaSeconds:Float):Bool {
    flush();
    return false;
  }
}

/** Speculative HXON edits always start at the pressed snapshot. Only confirmation publishes. */
class FloorPlanEdit implements Observable {
  public final base:Plan;
  public final feature:PlanFeature;
  public final roomId:Null<String>;
  public final frame:PlanFrame;
  public final boundary:Bool;
  public final connected:Map<String, Face>;
  public final origin:Int;
  public final horizontal:Bool;
  public private(set) var input:String = "";
  public private(set) var measures:Array<WallMeasure> = [];
  public private(set) var measureIndex:Int = -1;
  final start:Float;
  final startY:Float;
  public private(set) var targetY:Float = 0;
  public private(set) var polygonTarget:Null<archkit.PolygonSnap>;
  var pointerDelta:Float = 0;
  final step:Int;
  final snaps:Null<DrawingSnap>;
  var pointerSnap:Null<SnapTarget>;
  public private(set) var snap:Null<SnapTarget>;
  public private(set) var target:Int;
  public private(set) var preview:Plan;
  public private(set) var problem:String = "";

  public static function corner(base:Plan, frame:PlanFrame, p:bimkit.core.PolygonRoom.Corner, x:Float, y:Float,
      step:Int):FloorPlanEdit {
    final edit = new FloorPlanEdit(base, frame, PolygonCorner(p), x, y, step, true, Math.round(p.x), false);
    edit.targetY = p.y;
    return edit;
  }

  public static function stair(base:Plan, frame:PlanFrame, grip:StairGrip, x:Float, y:Float, step:Int):FloorPlanEdit
    return new FloorPlanEdit(base, frame, StairHandle(grip), x, y, step, grip.horizontal, grip.origin, false);

  public static function edge(base:Plan, room:Space, frame:PlanFrame, face:Face, x:Float, y:Float,
      step:Int = 100, resize:Bool = false):FloorPlanEdit
    return new FloorPlanEdit(base, frame, RoomEdge(room, face), x, y, step,
      face == East || face == West, RoomResize.coordinate(room, face),
      !resize && RoomResize.shared(frame.level, room.id, face));

  public static function baseline(base:Plan, wall:Wall, frame:PlanFrame, finish:Null<Bool>,
      x:Float, y:Float, step:Int = 100, ?roomId:String):FloorPlanEdit {
    final across = finish == null;
    final start = wall.vertical ? wall.y : wall.x;
    final origin = across ? (wall.vertical ? wall.x : wall.y) : start + (finish == true ? wall.length : 0);
    return new FloorPlanEdit(base, frame, WallBaseline(wall, finish), x, y, step, wall.vertical == across, origin,
      false, roomId);
  }

  public static function opening(base:Plan, wall:Wall, cut:Opening, frame:PlanFrame, width:Bool,
      x:Float, y:Float, step:Int = 100):FloorPlanEdit
    return aperture(base, wall, cut, frame, width ? true : null, x, y, step);

  public static function aperture(base:Plan, wall:Wall, cut:Opening, frame:PlanFrame, finish:Null<Bool>,
      x:Float, y:Float, step:Int):FloorPlanEdit
    return new FloorPlanEdit(base, frame, Aperture(wall, cut, finish), x, y, step,
      !wall.vertical, (wall.vertical ? wall.y : wall.x) + cut.along + (finish == true ? cut.width : 0), false);

  function new(base:Plan, frame:PlanFrame, feature:PlanFeature, x:Float, y:Float, step:Int,
      horizontal:Bool, origin:Int, boundary:Bool, ?gripRoom:String) {
    this.base = base;
    this.feature = feature;
    this.frame = frame;
    this.step = step;
    this.horizontal = horizontal;
    this.origin = origin;
    this.boundary = boundary;
    roomId = switch feature {
      case RoomEdge(room, _): room.id;
      case WallBaseline(_, _): gripRoom;
      default: null;
    };
    connected = switch feature {
      case RoomEdge(room, face): RoomResize.connected(frame.level, room, face);
      default: [];
    };
    final exclude = switch feature {
      case WallBaseline(wall, _): wall.id;
      default: null;
    };
    start = horizontal ? x : -y;
    startY = y;
    target = origin;
    if (feature is WallBaseline(wall, finish)) {
      measures = WallMeasure.find(frame.level, wall, finish, origin);
    }
    snaps = step <= 1 ? null : switch feature {
      case PolygonCorner(_): null;
      case Aperture(wall, cut, finish):
        PlanSnaps.opening(frame.level, wall, finish == null ? cut.width : 0, cut.id, frame.reference, origin,
          frame.guides);
      default: PlanSnaps.build(frame.level, horizontal, origin, exclude, frame.reference, frame.guides);
    };
    preview = base;
  }

  public function move(x:Float, y:Float):Void {
    if (feature is PolygonCorner(p)) {
      final dx = x - start, dy = startY - y;
      // A click without movement must never pull a point onto nearby geometry.
      final pick = dx * dx + dy * dy < 1 ? null : archkit.PolygonSnap.pick(frame.level,
        p.x + dx / frame.view.scale, p.y + dy / frame.view.scale, frame.view.scale, step, null, p, frame.guides);
      polygonTarget = pick;
      final px = pick?.x ?? p.x;
      final py = pick?.y ?? p.y;
      if (px == target && py == targetY) return;
      target = Math.round(px);
      targetY = py;
      preview = base;
      problem = "";
      switch base.movePolygonCorner(p.id, px, py) {
        case Ok(candidate): preview = candidate;
        case Err(reason): problem = reason;
      }
      return;
    }
    final pixels = (horizontal ? x : -y) - start;
    final raw = origin + pixels / frame.view.scale;
    final across = horizontal ? frame.view.worldY(y) : frame.view.worldX(x);
    final radius = switch feature {
      case Aperture(_, _, _): PlanSnaps.openingRadius(frame.view.scale);
      default: 8.0;
    };
    pointerSnap = (snaps == null
      || Math.abs(pixels) < 1) ? null : snaps.pick(raw, across, frame.view.scale, step, radius);
    pointerDelta = Math.fround(pointerSnap?.at ?? raw) - origin;
    if (input == "") {
      snap = pointerSnap;
      propose(pointerDelta);
      refreshMeasures();
    }
  }

  function refreshMeasures():Void {
    if (feature is WallBaseline(wall, null)) {
      if (measureIndex >= 0 && measures[measureIndex].distance(target) <= 0) measureIndex = -1;
      if (measureIndex < 0) measures = WallMeasure.find(frame.level, wall, null, target);
    }
  }

  /** Signed displacement in millimetres. Positive is east or north from the pressed line. */
  public function typeDistance(key:UiKey):Bool {
    if (feature is PolygonCorner(_)) {
      return false;
    }
    if (key == UiKey.Tab && measures.length > 0) {
      input = "";
      snap = pointerSnap;
      propose(pointerDelta);
      measureIndex = measureIndex + 1 < measures.length ? measureIndex + 1 : -1;
      refreshMeasures();
      return true;
    }
    if (measureIndex >= 0) {
      final text = DraftInput.type(input, key);
      if (text == null) return false;
      input = text;
      snap = input == "" ? pointerSnap : null;
      if (input == "") {
        propose(pointerDelta);
        refreshMeasures();
      } else {
        final delta = measures[measureIndex].offset(origin, input);
        if (delta == null) {
          preview = base;
          target = origin;
          problem = "Enter a positive length in mm or metres";
        } else {
          propose(delta);
        }
      }
      return true;
    }
    final code = key.rawValue;
    final zero = UiKey.Value0.rawValue;
    final keypad = UiKey.Kp0.rawValue;
    if (key == UiKey.Backspace) {
      input = input == "" ? "" : input.slice(input.startIndex(),
        input.indexBefore(input.endIndex()));
    }
    else if (key == UiKey.Minus || key == UiKey.KpSubtract) {
      input = input.startsWith("-") ? input.removePrefix("-") : "-" + input;
    }
    else {
      final digit = code >= keypad ? code - keypad : code - zero;
      if (digit < 0 || digit > 9) return false;
      input += '${digit}';
    }
    snap = input == "" ? pointerSnap : null;
    if (input == "-") {
      preview = base;
      target = origin;
      problem = "Enter a distance";
    } else {
      propose(input == "" ? pointerDelta : Float.parse(input).unwrapOr(Math.NaN));
    }
    refreshMeasures();
    return true;
  }

  function propose(delta:Float):Void {
    final next = origin + delta;
    if (next == target && problem == "") return;
    preview = base;
    if (!Math.isFinite(next) || next < -2147483648.0 || next > 2147483647.0) {
      problem = "Outside the coordinate range";
      return;
    }
    target = (next).toInt();
    problem = "";
    if (target == origin) return;
    final result = switch feature {
      case PolygonCorner(_): return;
      case StairHandle(grip): grip.change(base, delta);
      case RoomEdge(room, face): boundary ? RoomResize.moveBoundary(base, room.id, face, target)
        : RoomResize.move(base, room.id, face, target);
      case WallBaseline(wall, finish): finish == null ? archkit.WallEdit.move(base, wall.id, target)
        : archkit.WallEdit.resize(base, wall.id, finish, target);
      case Aperture(_, cut, finish):
        if (finish == null) base.setLength(cut.id, "along", cut.along + delta)
        else if (finish) base.setLength(cut.id, "width", cut.width + delta)
        else archkit.Authoring.resizeOpeningStart(base, cut, delta);
    };
    switch result {
      case Ok(candidate): preview = candidate;
      case Err(reason): problem = reason;
    }
  }
}
