package materia.bim.ui;

import app.core.ui.DraftInput;
import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.arch.RoomResize;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.WallMeasure;
import materia.bim.core.Boundary.Face;
import materia.bim.core.CabinetRun;
import materia.bim.core.FootprintPart;
import materia.bim.core.Opening;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import haxeon.ui.core.UiKey;
import materia.project.drawing.DrawingCamera;
import materia.project.drawing.DrawingCamera.DrawingFrame;
import materia.project.drawing.DrawingSnap;
import materia.project.drawing.DrawingSnap.SnapTarget;
import std.Observable;

/** Optional camera, reference storeys, columns, site, and guides for `PlanFrame`. */
typedef PlanFrameOptions = {
  ?camera:DrawingCamera,
  ?basis:Storey,
  ?reference:Storey,
  ?columns:Array<materia.bim.core.Column>,
  ?site:materia.terrain.Terrain,
  ?placing:Bool,
  ?guides:Array<materia.arch.PlanGuide>
}

/** Fixed for a whole gesture so a changed footprint cannot move the pointer's origin. */
class PlanFrame {
  public final view:DrawingFrame;
  public final guides:Array<materia.arch.PlanGuide>;
  public final reference:Null<Storey>;
  public final west:Float;
  public final east:Float;
  public final north:Float;
  public final south:Float;

  public function new(public final level:Storey, public final width:Float, public final height:Float,
      ?options:PlanFrameOptions) {
    final camera = options?.camera;
    final basis = options?.basis;
    final reference = options?.reference;
    final columns = options?.columns;
    final site = options?.site;
    final placing = options?.placing ?? false;
    final guides = options?.guides;
    this.guides = guides ?? [];
    this.reference = reference;
    final extent = PlanDrawing.bounds([level]);
    west = extent.west;
    north = extent.north;
    east = extent.east;
    south = extent.south;
    final cam = camera ?? DrawingCamera();
    // Fit both storeys without changing the active storey's dimension witnesses.
    final active = basis ?? level;
    final bounds = if (reference != null) PlanDrawing.bounds([active, reference], columns) else if (basis != null
      || (columns != null && columns.length > 0)) PlanDrawing.bounds([active], columns) else extent;
    // Allow either swing direction without moving the camera on a flip.
    // Use the existing fit margin first, leaving 12 pixels around the leaf.
    final allowance = 42 / DrawingCamera.fitScale(bounds.east - bounds.west, bounds.north - bounds.south, width, height,
      54);
    var left:Float = bounds.west;
    var right:Float = bounds.east;
    var bottom:Float = bounds.south;
    var top:Float = bounds.north;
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
      var x0 = Math.POSITIVE_INFINITY;
      var y0 = x0;
      var x1 = -x0;
      var y1 = -x0;
      function include(p:materia.terrain.Terrain.Vertex):Void {
        final x = pose.east(p.x, p.y);
        final y = pose.north(p.x, p.y);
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
  PolygonCorner(point:materia.bim.core.PolygonRoom.Corner);
  StairHandle(grip:StairGrip);
  RoomEdge(room:Space, face:Face);
  PartEdge(room:Space, part:FootprintPart, face:Face);
  WallBaseline(wall:Wall, finish:Null<Bool>);
  /** Null slides the whole opening, false and true resize the start and end jambs. */
  Aperture(wall:Wall, opening:Opening, finish:Null<Bool>);
  /** Slides the cabinets along their wall, or changes their number at the far end. */
  Cabinets(wall:Wall, run:CabinetRun, resize:Bool);
  ServiceNode(point:ServicePoint);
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

typedef DragPointer = {
  x:Float,
  y:Float,
  ?step:Int
}

private typedef EditAxis = {
  final horizontal:Bool;
  final origin:Int;
  final boundary:Bool;
  final ?gripRoom:String;
}

/** Speculative HXON edits always start at the pressed snapshot. Only confirmation publishes. */
class FloorPlanEdit implements Observable {
  public final roomId:Null<String>;
  public final connected:Map<String, Face>;
  public final horizontal:Bool;
  public final origin:Int;
  public final boundary:Bool;
  final step:Int;
  public private(set) var input:String = "";
  public private(set) var measures:Array<WallMeasure> = [];
  public private(set) var measureIndex:Int = -1;
  final start:Float;
  final startY:Float;
  public private(set) var targetY:Float = 0;
  public private(set) var polygonTarget:Null<materia.arch.PolygonSnap>;
  var pointerDelta:Float = 0;
  final snaps:Null<DrawingSnap>;
  var pointerSnap:Null<SnapTarget>;
  public private(set) var snap:Null<SnapTarget>;
  public private(set) var snapGuide:Null<PlanSnaps.SnapGuide>;
  public private(set) var target:Int;
  public private(set) var preview:Plan;
  public private(set) var problem:String = "";

  public static function corner(base:Plan, frame:PlanFrame, p:materia.bim.core.PolygonRoom.Corner, x:Float, y:Float,
      step:Int):FloorPlanEdit {
    final edit = FloorPlanEdit(base, frame, PolygonCorner(p), {x: x, y: y, step: step},
      {horizontal: true, origin: Math.round(p.x), boundary: false});
    edit.targetY = p.y;
    return edit;
  }

  public static function stair(base:Plan, frame:PlanFrame, grip:StairGrip, x:Float, y:Float, step:Int):FloorPlanEdit
    return FloorPlanEdit(base, frame, StairHandle(grip), {x: x, y: y, step: step},
      {horizontal: grip.horizontal, origin: grip.origin, boundary: false});

  public static function edge(base:Plan, room:Space, frame:PlanFrame, face:Face, pointer:DragPointer,
      resize:Bool = false):FloorPlanEdit
    return FloorPlanEdit(base, frame, RoomEdge(room, face), pointer, {
      horizontal: face == East || face == West,
      origin: RoomResize.coordinate(room, face),
      boundary: !resize && RoomResize.shared(frame.level, room.id, face)
    });

  public static function partEdge(base:Plan, room:Space, part:FootprintPart, frame:PlanFrame, face:Face,
      pointer:DragPointer):FloorPlanEdit
    return FloorPlanEdit(base, frame, PartEdge(room, part, face), pointer, {
      horizontal: face == East || face == West,
      origin: RoomResize.partCoordinate(part, face),
      boundary: false
    });

  public static function baseline(base:Plan, wall:Wall, frame:PlanFrame, finish:Null<Bool>,
      pointer:DragPointer, ?roomId:String):FloorPlanEdit {
    final across = finish == null;
    final start = wall.vertical ? wall.y : wall.x;
    final origin = if (across)(if (wall.vertical) wall.x else wall.y) else start
      + (if (finish == true) wall.length else 0);
    return FloorPlanEdit(base, frame, WallBaseline(wall, finish), pointer, {
      horizontal: wall.vertical == across,
      origin: origin,
      boundary: false,
      gripRoom: roomId
    });
  }

  public static function opening(base:Plan, wall:Wall, cut:Opening, frame:PlanFrame, width:Bool,
      pointer:DragPointer):FloorPlanEdit
    return aperture(base, wall, cut, frame, width ? true : null, pointer);

  public static function aperture(base:Plan, wall:Wall, cut:Opening, frame:PlanFrame, finish:Null<Bool>,
      pointer:DragPointer):FloorPlanEdit
    return FloorPlanEdit(base, frame, Aperture(wall, cut, finish), pointer, {
      horizontal: !wall.vertical,
      origin: (wall.vertical ? wall.y : wall.x) + cut.along + (finish == true ? cut.width : 0),
      boundary: false
    });

  public static function cabinets(base:Plan, wall:Wall, run:CabinetRun, frame:PlanFrame, resize:Bool,
      pointer:DragPointer):FloorPlanEdit
    return FloorPlanEdit(base, frame, Cabinets(wall, run, resize), pointer, {
      horizontal: !wall.vertical,
      origin: (wall.vertical ? wall.y : wall.x) + run.along
        + (resize ? run.count * PlanDrawing.CABINET_WIDTH : 0),
      boundary: false
    });

  public static function serviceNode(base:Plan, frame:PlanFrame, point:ServicePoint,
      pointer:DragPointer):FloorPlanEdit {
    final edit = FloorPlanEdit(base, frame, ServiceNode(point), pointer,
      {horizontal: true, origin: Math.round(point.x), boundary: false});
    edit.targetY = point.y;
    return edit;
  }

  function new(public final base:Plan, public final frame:PlanFrame, public final feature:PlanFeature,
      pointer:DragPointer, axis:EditAxis) {
    step = pointer.step ?? 100;
    horizontal = axis.horizontal;
    origin = axis.origin;
    boundary = axis.boundary;
    roomId = switch feature {
      case RoomEdge(room, _), PartEdge(room, _, _): room.id;
      case WallBaseline(_, _): axis.gripRoom;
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
    start = horizontal ? pointer.x : -pointer.y;
    startY = pointer.y;
    target = origin;
    if (feature is WallBaseline(wall, finish)) {
      measures = WallMeasure.find(frame.level, wall, finish, origin);
    }
    snaps = step <= 1 ? null : switch feature {
      // The end of a run stops at whole cabinets, not at the grid.
      case PolygonCorner(_), ServiceNode(_), Cabinets(_, _, true): null;
      case Cabinets(wall, run, false):
        PlanSnaps.opening(frame.level, wall, run.count * PlanDrawing.CABINET_WIDTH, null, frame.reference,
          origin, frame.guides);
      case Aperture(wall, cut, finish):
        PlanSnaps.opening(frame.level, wall, finish == null ? cut.width : 0, cut.id, frame.reference, origin,
          frame.guides);
      default: PlanSnaps.build(frame.level, horizontal, origin, exclude, frame.reference, frame.guides);
    };
    preview = base;
  }

  /** Moves a point in both directions, from where it was pressed. */
  function moveNode(point:ServicePoint, x:Float, y:Float):Void {
    final dx = x - start;
    final dy = startY - y;
    // As with a corner, a click must not pull the point onto nearby geometry.
    final pick = dx * dx + dy * dy < 9 ? null : materia.arch.PolygonSnap.pick(frame.level,
      point.x + dx / frame.view.scale, point.y + dy / frame.view.scale, frame.view.scale, step,
      {guides: frame.guides});
    polygonTarget = pick;
    final px = pick?.x ?? Math.round(point.x);
    final py = pick?.y ?? Math.round(point.y);
    if (px == target && py == targetY) return;
    target = px;
    targetY = py;
    preview = base;
    problem = "";
    if (pick == null) return;
    switch materia.arch.ServiceEdit.movePoint(base, point.id, px, py) {
      case Ok(candidate): preview = candidate;
      case Err(reason): problem = reason;
    }
  }

  public function move(x:Float, y:Float):Void {
    if (feature is ServiceNode(point)) {
      moveNode(point, x, y);
      return;
    }
    if (feature is PolygonCorner(p)) {
      final dx = x - start;
      final dy = startY - y;
      // A click without movement must never pull a point onto nearby geometry.
      final pick = dx * dx + dy * dy < 1 ? null : materia.arch.PolygonSnap.pick(frame.level,
        p.x + dx / frame.view.scale, p.y + dy / frame.view.scale, frame.view.scale, step,
        {moving: p, guides: frame.guides});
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
      case Aperture(_, _, _), Cabinets(_, _, _): PlanSnaps.openingRadius(frame.view.scale);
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
    if (feature.match(PolygonCorner(_) | ServiceNode(_))) return false;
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
    if (next == target && problem == "") {
      refreshSnapGuide();
      return;
    }
    preview = base;
    if (!Math.isFinite(next) || next < -2147483648.0 || next > 2147483647.0) {
      problem = "Outside the coordinate range";
      refreshSnapGuide();
      return;
    }
    target = (next).toInt();
    problem = "";
    if (target == origin) {
      refreshSnapGuide();
      return;
    }
    final result = switch feature {
      case PolygonCorner(_), ServiceNode(_): return;
      case Cabinets(_, run, false): materia.arch.CabinetEdit.move(base, run.id, run.along + target - origin);
      case Cabinets(_, run, true):
        final added = Math.round((target - origin) / PlanDrawing.CABINET_WIDTH);
        materia.arch.CabinetEdit.resize(base, run.id, (run.count + added).max(1));
      case StairHandle(grip): grip.change(base, delta);
      case RoomEdge(room, face): boundary ? RoomResize.moveBoundary(base, room.id, face, target)
        : RoomResize.move(base, room.id, face, target);
      case PartEdge(room, part, face): RoomResize.movePartFace(base, room.id, part.id, face, target);
      case WallBaseline(wall, finish): finish == null ? materia.arch.WallEdit.move(base, wall.id, target)
        : materia.arch.WallEdit.resize(base, wall.id, finish, target);
      case Aperture(_, cut, finish):
        if (finish == null) base.setLength(cut.id, "along", cut.along + delta)
        else if (finish) base.setLength(cut.id, "width", cut.width + delta)
        else materia.arch.Authoring.resizeOpeningStart(base, cut, delta);
    };
    switch result {
      case Ok(candidate): preview = candidate;
      case Err(reason): problem = reason;
    }
    refreshSnapGuide();
  }

  function refreshSnapGuide():Void {
    if (problem != "") {
      snapGuide = PlanSnaps.lockGuide(base, horizontal, target, problem, roomId);
    } else if (snap != null) {
      snapGuide = PlanSnaps.guideFor(snap, horizontal, frame.level, frame.reference, frame.guides);
    } else {
      snapGuide = null;
    }
  }
}
