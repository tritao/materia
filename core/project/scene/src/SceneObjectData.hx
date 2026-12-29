package materia.project.scene;

import materia.project.Appearance;

/** Portable scene data. Native node handles are deliberately not persisted. */
class SceneObjectData {
  public var id:String = "";
  public var label:String = "";
  public var type:String = "";
  public var x:Float = 0.0;
  public var y:Float = 0.0;
  public var z:Float = 0.0;
  public var width:Float = 0.0;
  public var height:Float = 0.0;
  public var depth:Float = 0.0;
  public var collisionEnabled:Bool = false;
  public var dynamicBody:Bool = false;
  public var mass:Float = 0.0;
  public var red:Float = 0.0;
  public var green:Float = 0.0;
  public var blue:Float = 0.0;
  public var appearance:Null<Appearance> = null;
  public var materialId:Null<String> = null;
  public var visible:Bool = true;
  /** Tree groups suppress rendering without overwriting this object's own visible flag. */
  public var hiddenBy:Null<Array<String>> = null;
  public var rotation:Null<Array<Float>> = null;
  public var cadGraph:Null<String> = null;
  public var meshSnapshot:Null<String> = null;
  public var sketchDraft:Null<String> = null;
  public var worker:Null<WorkerObjectData> = null;
  /** The `.job.hxon` a stock simulation cuts; null for other objects and the built-in demo. */
  public var jobPath:Null<String> = null;

  public function new() {}
}
