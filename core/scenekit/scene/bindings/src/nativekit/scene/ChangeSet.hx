package nativekit.scene;

import NativeKitScene;

/** Immutable transaction result describing the changed scene domains. */
class ChangeSet implements std.Disposable {
  var disposed:Bool = false;

  @:allow(nativekit.scene.Transaction) private function new(final owner:Ownednkscene_change_set) {}

  public function nativeHandle():nkscene_change_set {
    ensureLive();
    return owner.borrow();
  }

  public function revision():Int64 {
    ensureLive();
    final result = NativeKitScene.nkscene_change_set_get_revision(owner.borrow());
    if (result.status
      != NativeKitSceneConstants.NKS_OK) {
      throw 'changeSet.revision failed with NativeKit scene status ${result.status}';
    }
    return result.out_revision;
  }

  public function dispose():Void {
    if (disposed) return;
    owner.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function ensureLive():Void {
    if (disposed) throw "Scene change set has been disposed";
  }
}
