package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;

/** One undo step: the draft as it was before an edit, what the edit was called, and a key that lets repeated edits merge. */
class SketchHistoryEntry {
  public final label:String;
  public final sketch:ConstrainedSketch;
  public final key:Null<String>;

  public function new(label:String, sketch:ConstrainedSketch, key:Null<String>) {
    this.label = label;
    this.sketch = sketch;
    this.key = key;
  }
}
