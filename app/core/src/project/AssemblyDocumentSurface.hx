package app.core.project;

import app.core.editor.ProjectEditCoordinator;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.material.MaterialDef;
import materia.project.scene.SceneObjectData;

/** An interactive change of one assembly joint, committed or cancelled as a whole. */
interface JointEditHandle {
  public function update(value:Float):Void;
  public function commit():Bool;
  public function cancel():Void;
}

/**
 * The assembly data of an open document, and the edits of its joints.
 * Domain-specific assembly runtime, machine, robotics, and process state lives in `session.extensions`.
 * Implemented directly by `app.project.ProjectDocumentSession` without adapter wrappers.
 */
interface AssemblyDocumentSurface extends DocumentSessionSurface {
  public var projectFilePath:Null<String> {
    get;
  }
  public var activeVariantId:Null<String> {
    get;
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get;
  }
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get;
  }

  public private(set) var edits:ProjectEditCoordinator;
  public private(set) var projectPhysical:Null<AssemblyPhysicalData>;
  public private(set) var customMaterials:Array<MaterialDef>;
  /** Geometry fingerprint the generator recorded for the presentation. */
  public private(set) var presentationGeometryFingerprint:String;

  public function isDirty():Bool;
  public function documentRecipe():Null<DocumentRecipe>;
  /** Replaces the recipe without closing the previous one, which undo history may still hold. */
  public function setDocumentRecipe(recipe:Null<DocumentRecipe>):Void;
  public function assemblyOccurrenceId(sceneId:String):Null<String>;
  public function setProjectPhysical(value:Null<AssemblyPhysicalData>):Void;
  /** The generated records that saving compares the scene with, or null for a document without a generator. */
  public function generatedBaseline():Null<Array<SceneObjectData>>;
  public function adoptGeneratedBaseline(records:Array<SceneObjectData>):Void;
  /** Regenerates the scene from the open recipe document. */
  public function refreshRecipeScene():Void;
  public function switchDesignVariant(variantId:Null<String>):Result<Void, String>;
  public function hasScriptOwnership():Bool;
  public function assemblyUnitMetres():Float;
  public function assemblySceneId(occurrenceId:String):String;
  public function saveCurrentPoseAsInitial():Bool;
  public function initialJointCoordinate(id:String, fallback:Float):Float;
  public function assemblyJointIsDependent(jointId:String):Bool;
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool;
  public function previewAssemblyJoints(values:Map<String, Float>):Void;
  public function beginAssemblyJointEdit(jointId:String):JointEditHandle;
}
