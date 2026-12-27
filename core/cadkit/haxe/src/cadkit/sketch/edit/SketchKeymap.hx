package cadkit.sketch.edit;

/**
  The default sketch keys, as data so a keymap editor, the command palette and the
  tests all read the same table. Tools are given a key first (a line in progress uses A and L), then these.
 */
class SketchKeymap {
  /** Key, then what it does. */
  public static function bindings():Array<Array<String>> {
    return [
      ["l", "tool:line"],
      ["r", "tool:rectangle"],
      ["c", "tool:circle"],
      ["a", "tool:arc"],
      ["p", "tool:point"],
      ["s", "tool:select"],
      ["d", "tool:dimension"],
      ["o", "tool:slot"],
      ["g", "tool:polygon"],
      ["t", "tool:trim"],
      ["e", "tool:extend"],
      ["b", "tool:split"],
      ["f", "tool:fillet"],
      ["k", "tool:chamfer"],
      ["m", "tool:mirror"],
      ["i", "tool:offset"],
      ["n", "tool:ellipse"],
      ["u", "tool:spline"],
      ["v", "tool:conic"],
      ["j", "tool:blend"],
      ["ctrl+c", "copy"],
      ["ctrl+v", "paste"],
      ["x", "construction"],
      ["Delete", "delete"],
      ["Backspace", "delete"],
      ["ctrl+z", "undo"],
      ["ctrl+shift+z", "redo"],
      ["ctrl+y", "redo"],
    ];
  }

  /** The action for a key name, or null. */
  public static function actionFor(key:String):Null<String> {
    var lower = key.codePointCount() == 1 ? key.toLowerCase() : key;
    for (binding in bindings()) {
      if (binding[0] == lower)
        return binding[1];
    }
    return null;
  }

  /** A new tool for a "tool:" action, or null. */
  public static function toolFor(action:String, dimensioned:Bool = false):Null<SketchTool> {
    return switch action {
      case "tool:line": new LineTool();
      case "tool:guide": new GuideTool();
      case "tool:move": new MoveTool();
      case "tool:contour": new ContourTool();
      case "tool:rectangle": new RectangleTool(dimensioned);
      case "tool:circle": new CircleTool("center", dimensioned);
      case "tool:arc": new ArcTool();
      case "tool:point": new PointTool();
      case "tool:select": new SelectTool();
      case "tool:dimension": new DimensionTool();
      case "tool:slot": new SlotTool();
      case "tool:polygon": new PolygonTool();
      case "tool:trim": new TrimTool();
      case "tool:extend": new ExtendTool();
      case "tool:linear-pattern": new PatternTool(false);
      case "tool:circular-pattern": new PatternTool(true);
      case "tool:split": new SplitTool();
      case "tool:fillet": new FilletTool(0, dimensioned);
      case "tool:chamfer": new ChamferTool();
      case "tool:mirror": new MirrorTool();
      case "tool:offset": new OffsetTool();
      case "tool:ellipse": new EllipseTool();
      case "tool:spline": new SplineTool();
      case "tool:conic": new ConicTool();
      case "tool:blend": new BlendTool();
      default: null;
    };
  }
}
