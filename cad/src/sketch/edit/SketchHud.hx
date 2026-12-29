package materia.cad.sketch.edit;

import materia.cad.parametric.ExpressionValue;

/**
  The editing flow of the heads-up display: which field has focus, what has been typed, and what Tab and Enter do.
  Tab accepts what was typed in the focused field (it is then locked: the cursor no longer moves it) and moves on to the
  next, wrapping round; Enter accepts it and finishes the gesture; Escape (through the editor) abandons all of it.
  A typed value that is not understood stays in its field with the reason, and focus stays too.
 */
class SketchHud {
  /** Resolves a named parameter for typed expressions; null when there are none. */
  public var resolve:Null<(String) -> Null<ExpressionValue>> = null;
  private var focusIndex:Int = 0;
  private var typedText:Array<String> = [];
  private var errors:Array<String> = [];

  public function new(private final editor:SketchEditor) {}

  private function tool():Null<SketchHudTool> {
    final active = editor.tool();
    return active as? SketchHudTool;
  }

  /** The fields to show, with what has been typed in each and any complaint. */
  public function fields():Array<HudField> {
    final source = tool();
    if (source == null)
      return [];
    final result = source.hudFields(editor);
    for (index in 0...result.length) {
      result[index].typed = index < typedText.length ? typedText[index] : "";
      result[index].error = index < errors.length ? errors[index] : "";
    }
    return result;
  }

  public function focus():Int {
    final count = fields().length;
    return count == 0 ? 0 : focusIndex % count;
  }

  /** Moves focus to a field, as a click on it would. */
  public function focusField(index:Int):Void {
    final count = fields().length;
    if (count > 0 && index >= 0 && index < count)
      focusIndex = index;
  }

  /** Sets what is typed in the focused field (the whole text, as a text box holds it). */
  public function type(text:String):Void {
    final index = focus();
    while (typedText.length <= index)
      typedText.push("");
    typedText[index] = text;
    while (errors.length <= index)
      errors.push("");
    errors[index] = "";
  }

  /** Accepts the focused field's text and moves to the next field. */
  public function tab():SketchActionResult {
    final result = accept(focus());
    if (!result.ok)
      return result;
    final count = fields().length;
    focusIndex = count == 0 ? 0 : (focus() + 1) % count;
    return result;
  }

  /** Accepts the focused field's text if any, then finishes the gesture with what is locked. */
  public function enter():SketchActionResult {
    final source = tool();
    if (source == null)
      return SketchActionResult.failure("nothing is being drawn");
    final index = focus();
    final typed = index < typedText.length ? typedText[index] : "";
    if (typed != "") {
      final result = accept(index);
      if (!result.ok)
        return result;
    }
    if (!source.commitFromHud(editor))
      return SketchActionResult.failure("move the cursor to draw something first");
    reset();
    return SketchActionResult.success();
  }

  /** Forgets what was typed and where focus was (a gesture ended or was abandoned). */
  public function reset():Void {
    focusIndex = 0;
    typedText = [];
    errors = [];
  }

  /** Whether something is typed or locked: then Enter finishes the gesture with those numbers. */
  public function hasInput():Bool {
    for (field in fields()) {
      if (field.locked || field.typed != "")
        return true;
    }
    return false;
  }

  /** Unlocks a field so the cursor moves it again. */
  public function unlock(index:Int):Void {
    final source = tool();
    source?.unlockField(editor, index);
    if (index < typedText.length)
      typedText[index] = "";
  }

  private function accept(index:Int):SketchActionResult {
    final source = tool();
    final all = fields();
    if (source == null || index >= all.length)
      return SketchActionResult.failure("nothing to type into");
    final typed = index < typedText.length ? typedText[index] : "";
    if (typed == "")
      return SketchActionResult.success();
    final field = all[index];
    final units = editor.peek().units;
    final input = DimensionInput.parse(typed, field.kind, units, resolve);
    if (!input.ok) {
      while (errors.length <= index)
        errors.push("");
      final message = input.error ?? "";
      errors[index] = message;
      return SketchActionResult.failure(message);
    }
    source.lockField(editor, index, input);
    return SketchActionResult.success();
  }
}
