package app.core.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;

/** An interactive change of one assembly joint, committed or cancelled as a whole. */
interface JointEditHandle {
  public function update(value:Float):Void;
  public function commit():Bool;
  public function cancel():Void;
}

/**
 * The assembly data of an open document, and the edits of its joints.
 * Domain-specific machine, robotics, and process state lives in `session.extensions`.
 * Implemented directly by `app.project.ProjectDocumentSession` without adapter wrappers.
 */
interface AssemblyDocumentSurface extends DocumentSessionSurface {
  public var projectFilePath:Null<String> {
    get;
  }
  public var activeVariantId:Null<String> {
    get;
  }
  public private(set) var projectAssemblyDefinition:Null<AssemblyDefinition>;
  public private(set) var projectAssemblyState:Null<AssemblyStateRecord>;
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get;
  }

  public function isDirty():Bool;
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
