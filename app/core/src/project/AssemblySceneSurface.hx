package app.core.project;

import app.core.ui.SceneEditSurface;
import app.core.ui.SceneSurface;
import haxeon.ui.properties.PropertyDescriptor;
import materia.project.PatternTexture;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;

/**
 * What an assembly session host publishes to a scene.
 * Implemented directly by `app.scene.EditorScene` without adapter wrappers.
 */
interface AssemblySceneSurface extends SceneEditSurface, SceneSurface {
  /** Declares the joint-driven occurrences, with the properties and IK drag each offers. */
  public function configureAssemblyOccurrences(occurrenceIds:Array<String>,
      propertyProvider:Null<(String) -> Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void;
  public function refreshAssemblyProperties():Void;
  public function refreshGenerated(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>,
      ?textures:Map<String, PatternTexture>, selectFirst:Bool = true):Void;
  /** A copy of the generated part meshes, by snapshot. */
  public function generatedSceneGeometry():Map<String, GeometryData>;
}
