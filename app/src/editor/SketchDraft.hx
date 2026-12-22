package app.editor;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchSession;
import cadkit.sketch.edit.SketchEditor;

/** One unpublished edit, including tools, local history and native picking resources. */
class SketchDraft {
  public final editor:SketchEditor;
  public var projectGeometry:Null<Bool->ProjectGeometryTool>;
  public var active(default, null):Bool = true;

  /** Limit tool output to dimensioned profiles supported by the owner. */
  public final profilesOnly:Bool;
  final protectedConstraints = new Map<String, Bool>();

  /** Automatic repairs must leave constraints from the opening source intact. */
  public function canRepair(ids:Array<String>):Bool {
    for (id in ids) if (protectedConstraints.exists(id)) return false;
    return true;
  }

  public function supportsConstraint(kind:String):Bool {
    if (!profilesOnly) return true;
    return switch kind {
      case "coincident", "horizontal", "vertical", "auto", "parallel", "perpendicular", "tangent", "equal",
          "midpoint", "fix", "collinear", "concentric", "symmetric": true;
      default: false;
    }
  }

  public function new(source:ConstrainedSketch, profilesOnly:Bool = false) {
    this.profilesOnly = profilesOnly;
    if (profilesOnly) for (c in source.constraints()) protectedConstraints.set(c.id, true);
    editor = new SketchEditor(source);
    editor.dragOnSelect = !profilesOnly;
    editor.solveFromAuthored = profilesOnly;
  }

  /** Undo and redo can replace the editor's session. */
  public var sketch(get, never):SketchSession;
  function get_sketch():SketchSession return editor.session;

  public function edit(change:ConstrainedSketch->Void):Bool {
    if (!active) throw new Exception("Sketch draft is closed");
    return editor.edit("Edit", change);
  }

  public function close():Void {
    if (!active) return;
    active = false;
    editor.close();
  }
}
