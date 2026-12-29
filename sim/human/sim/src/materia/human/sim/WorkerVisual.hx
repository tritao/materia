package materia.human.sim;

import haxeon.animation.AnimationAsset;
import haxeon.animation.rig.HumanoidRig;
import materia.human.HumanCharacter;
import materia.project.scene.RepositoryFiles;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;

/** Idle skinned character attached beneath an authored worker's transform. */
class WorkerVisual {
  public final assetPath:String;
  public final character:HumanCharacter;
  final asset:AnimationAsset;

  public function new(scene:Scene, parent:NodeId, path:String) {
    assetPath = path;
    asset = AnimationAsset.load(RepositoryFiles.resolve(path));
    var created:Null<HumanCharacter> = null;
    var builtCharacter:HumanCharacter;
    try {
      final instance = HumanCharacter(scene, asset, HumanoidRig.detect(asset), parent, "Worker character");
      created = instance;
      instance.player.playNamed("Idle", 0.0);
      instance.advance(0.0);
      instance.publish();
      builtCharacter = instance;
    } catch (error:Exception) {
      var cleanupError:Null<Exception> = null;
      if (created != null) {
        try destroyCharacterNodes(scene, created) catch (failure:Exception) cleanupError = failure;
        try created.dispose() catch (failure:Exception) if (cleanupError == null) cleanupError = failure;
      }
      asset.dispose();
      if (cleanupError != null) throw 'failed preview construction cleanup: $cleanupError';
      throw error;
    }
    character = builtCharacter;
  }

  public function nodes():Array<NodeId> return [character.root].concat(character.model.primitiveNodes);

  public function dispose(scene:Scene, destroyNode:Bool):Void {
    var failure:Null<Exception> = null;
    if (destroyNode) {
      try destroyCharacterNodes(scene, character) catch (error:Exception) failure = error;
    }
    try character.dispose() catch (error:Exception) if (failure == null) failure = error;
    asset.dispose();
    if (failure != null) throw 'failed preview disposal: $failure';
  }

  static function destroyCharacterNodes(scene:Scene, character:HumanCharacter):Void {
    final snapshot = scene.snapshot();
    final rootExists = snapshot.findNode(character.root) != null;
    final children = [for (node in character.model.primitiveNodes) if (snapshot.findNode(node) != null) node];
    snapshot.dispose();
    if (!rootExists && children.length == 0) return;
    final transaction = scene.beginTransaction();
    defer transaction.dispose();
    for (node in children) transaction.destroyNode(node);
    if (rootExists) transaction.destroyNode(character.root);
    transaction.commit();
  }
}
