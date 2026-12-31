package app.core.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;

/** Parts of a scene that are mounted on other parts and placed by them. */
interface MountedPartSurface {
  public function isMountedPart(id:String):Bool;
  public function hasMountedDependents(id:String):Bool;
  public function importStep(path:String, ?supplierId:String):Bool;
}

/** Slot of `SceneSurface.extensions` holding the scene's `MountedPartSurface`. */
class MountedPartSurfaces {
  public static final KEY = ExtensionKey<MountedPartSurface>("scene.mounted-parts",
    raw -> raw as? MountedPartSurface);

  public static function existing(scene:SceneSurface):Null<MountedPartSurface> return scene.extensions.get(KEY);
}
