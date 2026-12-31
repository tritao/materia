package materia.machine.extrusion.ui;

import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import app.core.ui.SceneSurface;
import app.core.ui.MountedPartSurface;
import app.core.ui.ForwardingSceneSurface;
import app.core.ui.SceneEditSurface;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadEditSurface;
import materia.cad.ui.CadEditSurface.CadEditSurfaces;
import materia.cad.ui.CadRenderContributor.CadSessionModelRef;
import materia.machine.extrusion.ui.ExtrusionEditing.ExtrusionEditingSurface;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionPoseUpdate;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.project.scene.SceneObjectData;
import std.Observable;

/** Profile placement, supplier imports, and slot mates of one editable scene. */
class EditorExtrusionScene extends ForwardingSceneSurface implements ExtrusionEditingSurface implements MountedPartSurface implements Observable {
  public var extrusionTargetProvider:Null<(String) -> Null<ExtrusionTarget>> = null;
  public var extrusionPlacement:ExtrusionPlacement {
    get return extensions.getOrCreate(ExtrusionPlacement.SCENE_KEY, () -> ExtrusionPlacement(this));
  }

  public function new(final scene:SceneEditSurface) {
    super(scene);
  }

  /** The extrusion surface of a scene this kit initialized. */
  public static function of(scene:SceneSurface):EditorExtrusionScene
    return scene.extensions.get(ExtrusionSceneSurfaces.KEY) as? EditorExtrusionScene
      ?? throw Exception("The scene's extrusion surface is not built yet");

  public function isMountedPart(id:String):Bool return extrusionPlacement.isMounted(id);
  public function hasMountedDependents(id:String):Bool return extrusionPlacement.dependents(id).length > 0;

  public function extrusionPlacementRef():ExtrusionPlacement return extrusionPlacement;
  public function cadModelFor(id:String):Null<CadSessionModelRef> return cad().cadModelFor(id);
  public function externalExtrusionTarget(id:String):Null<ExtrusionTarget> {
    final provider = extrusionTargetProvider;
    return provider == null ? null : provider(id);
  }
  public function applyExtrusionPoses(updates:Array<ExtrusionPoseUpdate>):Void scene.applyObjectPoses(updates);
  public function canCreate():Bool return scene.canCreate();
  public function importStep(path:String, ?supplierId:String):Bool
    return ExtrusionEditing.importStep(this, path, supplierId);
  public function importSupplierHardware(path:String, productId:String):Bool
    return ExtrusionEditing.importSupplierHardware(this, path, productId);
  public function setExtrusionLength(id:String, value:Float):Void ExtrusionEditing.setExtrusionLength(this, id, value);
  public function setExtrusionSlotDistance(id:String, distance:Float):Void
    ExtrusionEditing.setExtrusionSlotDistance(this, id, distance);
  public function detachExtrusion(id:String):Bool return ExtrusionEditing.detachExtrusion(this, id);
  public function refreshExtrusionMates():Void if (extrusionPlacement.refresh()) scene.publishRender(null, true);
  public function allocateSceneId(prefix:String):String return scene.allocateSceneId(prefix);
  public function addSceneRecord(label:String, record:SceneObjectData):Bool
    return scene.addSceneRecord(label, record);
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool return cad().applyCadEdit(id, label, redo, undo);
  public function notifyExtrusionSelection(id:String):Void if (id == selectedId) scene.refreshSelectionRevision();

  function cad():CadEditSurface
    return extensions.get(CadEditSurfaces.KEY) ?? throw "The scene has no CAD surface";
}
