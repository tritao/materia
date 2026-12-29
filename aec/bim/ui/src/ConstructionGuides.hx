package materia.bim.ui;

import materia.arch.PlanGuide;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import std.Observable;

/** Document-session drafting aids. Replacing the list invalidates the plan view. */
class ConstructionGuides implements Observable {
  public var mode = "Vertical";
  public var offset = "";
  var lines:Array<{level:String, line:PlanGuide}> = [];

  public function new() {}

  public function onFloor(id:String):Array<PlanGuide>
    return [for (item in lines) if (item.level == id) item.line];

  public function clear(id:String):Void lines = lines.filter(item -> item.level != id);

  public function target(frame:PlanFrame, x:Float, y:Float, snap:Bool):Null<PlanGuide> {
    final wx = frame.view.worldX(x);
    final wy = frame.view.worldY(y);
    final scale = frame.view.scale;
    if (mode == "Remove") return PlanGuide.nearest(frame.guides, wx, wy, 8 / scale);
    final vertical = mode == "Vertical";
    final at = vertical ? wx : wy;
    var base = at;
    if (snap) {
      final mark = PlanSnaps.creation(frame.level, vertical, frame.reference, frame.guides)
        .pick(at, vertical ? wy : wx, scale, 0, 6);
      base = mark?.at ?? Math.fround(at / 100) * 100;
    }
    return PlanGuide.offset(vertical, base, offset);
  }

  public function click(frame:PlanFrame, x:Float, y:Float, snap:Bool):String {
    final line = target(frame, x, y, snap);
    final id = frame.level.id;
    if (mode == "Remove") {
      if (line == null) return "Click near a guide to remove it";
      lines = lines.filter(item -> item.level != id || !item.line.same(line));
    } else {
      if (line == null) return "Use a signed offset in mm or metres";
      if (frame.guides.exists(g -> g.same(line))) return "Guide already exists";
      lines = lines.concat([{level: id, line: line}]);
    }
    return "";
  }
}
