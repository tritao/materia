package app.core.project;

import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.editing.EditorDocument;
import materia.project.scene.SceneObjectData;
import materia.project.scene.ScriptOwnershipRecord;

/** A script's scene and runtime settings with the document's overrides applied, before the shell builds its scene. */
typedef ScriptedSceneData = {
  var objects:Array<SceneObjectData>;
  var sensors:DocumentBoundState;
  var backend:Int;
  var timestep:Float;
}

/** A document whose scene a setup script owns, with the overrides the user keeps over it. */
interface ScriptedDocument extends std.Disposable {
  public final document:EditorDocument;
  /** Re-runs the script, keeping the new baseline only if `build` accepts it. */
  public function reloadScene(build:(ScriptedSceneData) -> Void):Void;
  public function materializeScene():ScriptedSceneData;
  public function record():ScriptOwnershipRecord;
  public function markSaved():Void;
  public function backend():Int;
  public function timestep():Float;
  public function propertyOrigins(targetId:String, properties:Array<String>):Array<String>;
  public function revertTarget(targetId:String):Bool;
}

/**
 * The session slot of the open document's script. The slot is not disposable: clearing the session's extensions on
 * reload must not dispose a reused script, which the session lifecycle disposes itself.
 */
class ScriptedDocumentSlot {
  public static final KEY = ExtensionKey<ScriptedDocument>("project.scripted-document",
    raw -> (raw as? ScriptedDocumentSlot)?.value,
    value -> ScriptedDocumentSlot(value));

  final value:ScriptedDocument;

  public function new(value:ScriptedDocument) this.value = value;
}
