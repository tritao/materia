package materia.cad.sketch.edit;

/**
  A tool that shows numbers beside the cursor and lets the user type them. A locked
  number holds while the cursor moves, and becomes a dimension when the gesture commits. `index` counts the fields
  `hudFields` returns, in order.
 */
interface SketchHudTool extends SketchTool {
  /** The fields for the gesture in progress, with their live values; empty when there is no gesture. */
  public function hudFields(editor:SketchEditor):Array<HudField>;
  /** Holds field `index` at the typed value (`input.shown`, or `input.canonical` for an angle). */
  public function lockField(editor:SketchEditor, index:Int, input:DimensionInput):Void;
  public function unlockField(editor:SketchEditor, index:Int):Void;
  /** Finishes the gesture as a click at the cursor would, with the locked numbers applied; false when it cannot. */
  public function commitFromHud(editor:SketchEditor):Bool;
}
