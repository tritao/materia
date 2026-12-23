package viewer;

import animkit.scene.SkinnedModel;
import haxeon.animation.AnimationAsset;
import haxeon.animation.AnimationInstance;
import nativekit.scene.Scene;
import nativekit.scene.SceneSnapshot;

/** An animated glTF in a scene of its own, posed at a clip and time, for a `SceneViewport` to draw. */
class ModelSource implements SceneViewportSource implements std.Disposable {
  public final asset:AnimationAsset;
  public final names:Array<String>;
  public final durations:Array<Float>;
  final instance:AnimationInstance;
  final scene:Scene;
  final model:SkinnedModel;
  var snapshotOut:Null<SceneSnapshot> = null;
  var changes:Int = 0;

  public function new(path:String) {
    asset = AnimationAsset.load(path);
    for (warning in asset.warnings) println('$path: $warning');
    names = asset.clipNames;
    durations = asset.clipDurations;
    if (names.length == 0) throw '$path has no animation clips to view';
    instance = new AnimationInstance(asset);
    scene = Scene.create();
    model = new SkinnedModel(scene, instance, null, "Model");
    pose(0, 0.0);
  }

  /** Puts the model at `seconds` into clip `clip`. */
  public function pose(clip:Int, seconds:Float):Void {
    instance.setLayer(0, clip, seconds, 1.0, true);
    instance.setLayer(1, -1, 0.0, 0.0);
    instance.evaluate();
    model.update();
    changes++;
  }

  public function revision():Int return changes;

  public function bounds():Null<Array<Float>> return instance.bounds();

  public function snapshot():SceneSnapshot {
    if (snapshotOut != null) snapshotOut.dispose();
    snapshotOut = scene.snapshot();
    return snapshotOut;
  }

  public function dispose():Void {
    if (snapshotOut != null) snapshotOut.dispose();
    snapshotOut = null;
    scene.dispose();
    instance.dispose();
    asset.dispose();
  }
}
