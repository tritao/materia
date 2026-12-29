package materia.bim.ui;

import app.core.ui.SceneSurface;
import materia.project.scene.SceneObjectData;

/** Optional hook implemented by architecture workbenches that project derived records onto building geometry. */
interface ArchitectureProjector {
  function projectArchitecture(geometry:ArchitectureGeometry, records:Array<SceneObjectData>):Void;
}

/** Optional hook implemented by framing workbenches that inspect and focus a building check finding. */
interface FramingFindingInspector {
  function inspectFramingFinding(state:ArchitectureSession, scene:SceneSurface, index:Int):Void;
}
