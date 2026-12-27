package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;

/** One undo step: the draft as it was before an edit, what the edit was called, and a key that lets repeated edits merge. */
class SketchHistoryEntry {

  public function new(public final label:String, public final sketch:ConstrainedSketch,
      public final key:Null<String>) {}
}
