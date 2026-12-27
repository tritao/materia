package nativekit.scene;

import NativeKitSceneRender;
import nativekit.ffi.NativeKitGpu;

/** Owns one asynchronous GPU ID-pass readback. */
class PickRequest implements std.Disposable {
  final renderer:SceneRenderer;
  final owner:Ownednkscene_render_pick_request;
  var disposed:Bool = false;

  @:allow(nativekit.scene.SceneRenderer) private function new(renderer:SceneRenderer,
      owner:Ownednkscene_render_pick_request) {
    this.renderer = renderer;
    this.owner = owner;
  }

  /** Polls without blocking. The request is valid until disposed. */
  public function poll(snapshot:SceneSnapshot):PickPollResult {
    ensureLive();
    return renderer.pollPick(this, snapshot);
  }

  public function dispose():Void {
    if (disposed) return;
    owner.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  @:allow(nativekit.scene.SceneRenderer) function nativeHandle():nkscene_render_pick_request return owner.borrow();

  function ensureLive():Void {
    if (disposed) throw "Pick request has been disposed";
  }
}
