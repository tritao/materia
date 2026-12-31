package app.core.ui;

import std.async.Scheduler;

/** The part that a part document shows, as the editor shell reads and drives it. */
interface ScenePartDocument {
  /** The scene object that shows the part. */
  public final objectId:String;
  public var editingSketch:Bool {
    get;
  }
  public var editingFeature:Bool {
    get;
  }
  public var pickingReference:Bool {
    get;
  }
  public private(set) var pickingEdges:Bool;
  public var rolledBack:Bool {
    get;
  }

  /** Whether one step of the part's history is focused. */
  public function hasFocusedStep():Bool;
  /** Identifies the focused step, for telling a second click on it from a first one. */
  public function focusedStepId():Null<String>;
  /** Opens a draft of the focused step. A step that cannot be edited reports why. */
  public function beginFocusedFeature():Void;
  public function faceName(index:Int):Null<String>;
  /** Focuses the step that owns a picked face (-1 for none); true when the focus changed. */
  public function focusPickedFace(index:Int):Bool;
  public function overlaySketchId():Null<String>;
  /** Whether the part currently evaluates to a solid body. */
  public var hasSolid:Bool {
    get;
  }
  /** Whether the open sketch lies on a face, so that the view should turn to face it. */
  public function sketchWantsFaceView():Bool;
  /** Whether an empty part's initial sketch should face and frame the sketch plane at part scale. */
  public function sketchWantsInitialPlaneView():Bool;

  /** Whether a feature draft is open. */
  public function hasFeatureDraft():Bool;
  /** Previews a draft whose input has settled; true when it did. `waiting` asks for another frame. */
  public function advanceDraftPreview(now:Float, waiting:() -> Void):Bool;
  public var hasDraftChanges:Bool {
    get;
  }
  public function draftLabel():Null<String>;
  public function applyDraft():Result<Bool, String>;
  public function cancelFeature():Void;
  /** Gives the part the viewport's scheduler for background previews, when it has none yet. */
  public function offerPreviewScheduler(scheduler:Scheduler):Void;
  public function close():Void;
}
