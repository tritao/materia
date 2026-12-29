package materia.bim.ui;

import materia.arch.WallDraft;
import materia.bim.core.Wall;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import std.collections.ReadonlyArray;

class WallTools implements std.Observable {
  public static final modes:ReadonlyArray<String> = ["Offset", "Trim", "Extend", "Join"];
  public var mode = "Offset";
  public var distance = "1000";
  public var source:Null<Wall>;
  public var preview:Null<WallDraft>;
  var along = 0.0;

  public function new() {}

  public function clear():Void {
    source = null;
    preview = null;
  }

  public function hint():String {
    if (source == null) {
      return switch mode {
        case "Offset": "Pick a wall to offset";
        case "Extend": "Pick a standalone wall to extend";
        case "Join": "Click the part of the first standalone wall to keep";
        default: "Click the part of a standalone wall to trim away";
      };
    }
    final draft = preview;
    if (draft != null) return draft.problem == "" ? draft.caption : draft.problem;
    return switch mode {
      case "Offset": "Click the side for the new wall";
      case "Extend": "Pick a boundary beyond the wall end";
      case "Join": "Pick the part of the second wall to keep";
      default: "Pick a crossing boundary wall";
    };
  }

  public function point(editor:ArchitectureSession, frame:PlanFrame, px:Float, py:Float, click:Bool):Void {
    final x = frame.view.worldX(px);
    final y = frame.view.worldY(py);
    final tolerance = 6 / frame.view.scale;
    final first = source;
    if (first == null) {
      if (!click) return;
      final wall = WallDraft.hit(frame.level, x, y, tolerance);
      if (wall == null) {
        editor.reportPreviewError("Pick a wall");
        return;
      }
      if (mode != "Offset" && !wall.independent()) {
        editor.reportPreviewError("Pick a standalone wall");
        return;
      }
      source = wall;
      along = wall.vertical ? y : x;
      editor.reportPreviewError("");
      return;
    }
    final draft = WallDraft(frame.level, first, mode, {
      along: along,
      x: x,
      y: y,
      tolerance: tolerance,
      distance: materia.arch.DraftDistance.parse(distance.trim())
    });
    preview = draft;
    if (click) {
      if (editor.create(draft.apply(editor.plan))) editor.fit();
    } else if (editor.message != "") editor.reportPreviewError("");
  }
}
