package tests;

import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportParameters;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.scene.EditorScene;
import app.workbench.BuiltinWorkbenches;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import materia.sim.runtime.SceneCollision;
import materia.sim.runtime.SceneCollision.CollisionBoxBounds;
import materia.sim.runtime.SceneCollision.SceneCollisionSource;
import materia.project.scene.SceneObjectData;

/**
 * Verifies `ViewportInputHandlers` priority ordering, event consumption/short-circuiting,
 * capture routing, cancellation, default registration, and headless `SceneCollision`.
 */
class ViewportInputHandlerTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function refused(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }

  static function dummyEvent(kind:UiEventKind, button:Int = 0):UiEvent
    return UiEvent(kind, NodeId(1), 10.0, 20.0, 0.0, 0.0, button, UiKey.Escape, UiModifier.empty());

  public static function run():Void {
    testRegistryAndPriority();
    testConsumptionAndCapture();
    testCancelAndDispose();
    testDefaultsRegisteredOnViewport();
    testHeadlessSceneCollision();
  }

  static function testRegistryAndPriority():Void {
    final log:Array<String> = [];
    final scene = EditorScene();
    defer scene.dispose();
    final host = StubInputHost(scene);
    final registry = ViewportInputHandlers();

    check(refused(() -> registry.register(RecordingInputHandler("", 0, log))),
      "Empty handler id should be rejected");

    final low = RecordingInputHandler("test.low", ViewportInputHandlers.PRIORITY_HANDLES, log);
    final midA = RecordingInputHandler("test.mid-a", ViewportInputHandlers.PRIORITY_SKETCH, log);
    final midB = RecordingInputHandler("test.mid-b", ViewportInputHandlers.PRIORITY_SKETCH, log);
    final high = RecordingInputHandler("test.high", ViewportInputHandlers.PRIORITY_MODAL, log);
    high.active = false;

    registry.register(low);
    registry.register(midA);
    registry.register(midB);
    registry.register(high);

    check(refused(() -> registry.register(RecordingInputHandler("test.low", 0, log))),
      "Duplicate handler id should be rejected");

    final ids = [for (handler in registry.all()) handler.id()];
    check(ids.join(",") == "test.high,test.mid-a,test.mid-b,test.low",
      'Expected descending priority with stable ties, got ${ids.join(",")}');

    // Hover with non-consuming handlers visits all active handlers in priority order and skips inactive ones.
    check(!registry.dispatchHover(host, 5.0, 6.0, true), "Non-consuming hover should return false");
    check(log.join(",") == "hover:test.mid-a:in,hover:test.mid-b:in,hover:test.low:in",
      'Unexpected hover dispatch order: ${log.join(",")}');

    // Activating high lets it run first and short-circuit lower handlers when it consumes.
    log.truncate(0);
    high.active = true;
    high.consumeHover = true;
    check(registry.dispatchHover(host, 5.0, 6.0, true), "Consuming hover should return true");
    check(log.join(",") == "hover:test.high:in",
      'Consuming hover must short-circuit lower handlers: ${log.join(",")}');

    // Cursor and status message follow descending priority of active handlers.
    low.cursorValue = "pointer";
    midB.cursorValue = "crosshair";
    high.cursorValue = null;
    check(registry.activeCursor(host) == "crosshair", "Highest active non-null cursor should win");
    low.message = "low";
    high.message = "Pick a face";
    check(registry.statusMessage(host) == "Pick a face", "Highest active status message should win");

    // Higher-priority handler added via EditorPluginBundle sorts first without mutating defaults.
    final temp = RecordingInputHandler("test.default-temp", 999, log);
    final seeded = BuiltinWorkbenches.defaultBundle()
      .withViewportInputHandler(() -> temp)
      .createViewportInputHandlers();
    check(seeded.all().length > 0 && seeded.all()[0].id() == "test.default-temp",
      "Highest-priority bundle handler should be placed first");
    check(BuiltinWorkbenches.defaultBundle().createViewportInputHandlers().find("test.default-temp") == null,
      "Bundle handler must not leak into defaultBundle()");
  }

  static function testConsumptionAndCapture():Void {
    final log:Array<String> = [];
    final scene = EditorScene();
    defer scene.dispose();
    final host = StubInputHost(scene);
    final registry = ViewportInputHandlers();

    final high = RecordingInputHandler("test.high", 300, log);
    final low = RecordingInputHandler("test.low", 100, log);
    high.consumeDown = false;
    low.consumeDown = true;
    registry.register(high);
    registry.register(low);

    check(registry.dispatchPointerDown(host, dummyEvent(UiEventKind.PointerDown)),
      "PointerDown should be consumed by low handler");
    check(log.join(",") == "down:test.high,down:test.low",
      'Non-consuming high handler should pass PointerDown to low: ${log.join(",")}');

    // Captured move/up route directly to the capturing handler even if a higher-priority handler exists.
    log.truncate(0);
    high.consumeMove = true;
    high.consumeUp = true;
    check(registry.dispatchPointerMove(host, dummyEvent(UiEventKind.PointerMove), "test.low"),
      "Captured move should be handled by test.low");
    check(registry.dispatchPointerUp(host, dummyEvent(UiEventKind.PointerUp), "test.low"),
      "Captured up should be handled by test.low");
    check(log.join(",") == "move:test.low,up:test.low",
      'Captured pointer events must bypass priority scan: ${log.join(",")}');

    // KeyDown short-circuits at the first consuming active handler.
    log.truncate(0);
    high.consumeKey = true;
    check(registry.dispatchKeyDown(host, dummyEvent(UiEventKind.KeyDown)),
      "KeyDown should be consumed by high");
    check(log.join(",") == "key:test.high", 'KeyDown should stop at test.high: ${log.join(",")}');
  }

  static function testCancelAndDispose():Void {
    final log:Array<String> = [];
    final scene = EditorScene();
    defer scene.dispose();
    final host = StubInputHost(scene);
    final registry = ViewportInputHandlers();

    final first = RecordingInputHandler("test.first", 200, log);
    final second = RecordingInputHandler("test.second", 100, log);
    first.consumeCancel = false;
    second.consumeCancel = true;
    registry.register(first);
    registry.register(second);

    check(registry.dispatchCancel(host, false), "Cancel should propagate to test.second");
    check(log.join(",") == "cancel:test.first:false,cancel:test.second:false",
      'Unexpected cancel log: ${log.join(",")}');

    log.truncate(0);
    first.consumeCancel = true;
    check(registry.dispatchCancel(host, true, "test.second"), "Captured cancel should hit test.second first");
    check(log.join(",") == "cancel:test.second:true",
      'Captured cancel must target captured handler first: ${log.join(",")}');

    check(registry.unregister("test.second") && !registry.unregister("test.second"),
      "unregister should return true once");
    log.truncate(0);
    registry.register(second);
    registry.disposeAll(host);
    check(log.join(",") == "dispose:test.second,dispose:test.first" && registry.all().length == 0,
      'disposeAll should run in reverse order and clear registry: ${log.join(",")}');
  }

  static function testDefaultsRegisteredOnViewport():Void {
    final scene = EditorScene();
    defer scene.dispose();
    final defaults = BuiltinWorkbenches.defaultBundle().createViewportInputHandlers().all();
    final ids = [for (handler in defaults) handler.id()];
    check(ids.contains("materia.cad.sketch"), "SketchViewportInputHandler default missing");
    check(ids.contains("materia.sim.blueprint.handles"), "BlueprintViewportInputHandler default missing");
    final modalIdx = ids.indexOf("materia.cad.tape-measure");
    final sketchIdx = ids.indexOf("materia.cad.sketch");
    final handlesIdx = ids.indexOf("materia.sim.blueprint.handles");
    check(modalIdx < sketchIdx && sketchIdx < handlesIdx,
      'Default handler order must be modal < sketch < handles, got ${ids.join(",")}');
  }

  static function testHeadlessSceneCollision():Void {
    final source = HeadlessCollisionScene([
      box("part-a", 0.0),
      box("part-b", 0.08)
    ]);
    final collision = SceneCollision.native();
    defer collision.dispose();

    final firstKey = SceneCollision.keyOf(source, null);
    final overlapping = collision.query(source, null, 0.01);
    check(overlapping.length == 1 && overlapping[0].a == "part-a" && overlapping[0].b == "part-b"
      && overlapping[0].colliding(),
      "Headless SceneCollision should detect overlapping boxes");
    check(Math.abs(overlapping[0].distance + 0.02) < 1e-6, "Expected 20 mm penetration depth");
    check(collision.query(source, null, 0.01) == overlapping, "Unchanged revision should return cached entries");
    check(SceneCollision.summary(overlapping, id -> id) == "1 collision · part-a / part-b 20 mm deep",
      'Unexpected summary: ${SceneCollision.summary(overlapping, id -> id)}');

    // Pose-only change must NOT trigger a world rebuild.
    source.moveX("part-b", 0.105);
    check(SceneCollision.keyOf(source, null) == firstKey, "Pose change must not alter content key");
    final near = collision.query(source, null, 0.01);
    check(near.length == 1 && !near[0].colliding() && Math.abs(near[0].distance - 0.005) < 1e-6,
      "Headless SceneCollision should report 5 mm near pair");
    check(collision.builds == 1, 'Pose-only update must not rebuild world (builds=${collision.builds})');

    // Content change (disabling collision) rebuilds once and clears pairs.
    source.setCollision("part-b", false);
    final clear = collision.query(source, null, 0.01);
    check(clear.length == 0 && collision.builds == 2,
      'Disabling collision should rebuild once and clear pairs (builds=${collision.builds})');
    check(SceneCollision.summary(clear, id -> id) == null, "Empty collision list has null summary");
  }

  static function box(id:String, x:Float):SceneObjectData return SceneObjectData {
    id,
    label = id,
    type = "rectangle",
    x,
    y = 0.0,
    z = 0.05,
    width = 0.1,
    height = 0.1,
    depth = 0.1,
    collisionEnabled = true,
    dynamicBody = false,
    mass = 1.0,
    red = 0.5,
    green = 0.5,
    blue = 0.5,
    visible = true
  };
}

private class HeadlessCollisionScene implements SceneCollisionSource {
  public var revision:Int {
    get return revisionValue;
  }
  public var contentRevision:Int {
    get return contentRevisionValue;
  }
  var revisionValue:Int = 0;
  var contentRevisionValue:Int = 0;

  public function new(final items:Array<SceneObjectData>) {}

  public function moveX(id:String, x:Float):Void {
    for (item in items) {
      if (item.id == id) item.x = x;
    }
    revisionValue++;
  }

  public function setCollision(id:String, enabled:Bool):Void {
    for (item in items) {
      if (item.id == id) item.collisionEnabled = enabled;
    }
    contentRevisionValue++;
    revisionValue++;
  }

  public function records():Array<SceneObjectData> return items;
  public function isCadPart(_id:String):Bool return false;
  public function hasCollisionBody(_id:String):Bool return true;
  public function partCollisionBounds(_id:String):Null<CollisionBoxBounds> return null;
}

private class StubInputHost implements ViewportInputHost {
  public final extensions:ExtensionMap = ExtensionMap();
  final cam:PerspectiveCamera = PerspectiveCamera();
  var pointerX:Float = 0.0;
  var pointerY:Float = 0.0;
  var captured:Bool = false;

  public function new(final scene:SceneSurface) {}

  @:borrowed public function sceneSurface():SceneSurface return scene;
  @:borrowed public function camera():PerspectiveCamera return cam;
  @:borrowed public function activeParameters():Null<ViewportParameters> return null;
  public function width():Float return 800.0;
  public function height():Float return 600.0;
  public function editingEnabled():Bool return true;
  public function readOnly():Bool return false;
  public function gridSnapEnabled():Bool return false;
  public function gridStep():Float return 0.1;
  public function hoveredObjectId():Null<String> return null;
  public function hoveredFaceIndex():Int return -1;
  public function pointerCaptured():Bool return captured;
  public function pointerLocalX():Float return pointerX;
  public function pointerLocalY():Float return pointerY;
  public function updatePointerLocal(localX:Float, localY:Float):Void {
    pointerX = localX;
    pointerY = localY;
  }
  public function capturePointer(_handlerId:String, _event:UiEvent):Void captured = true;
  public function releasePointer(_event:UiEvent):Void captured = false;
  public function clearHandlerCapture():Void captured = false;
  public function requestFrame():Void {}
  public function markInteractionDirty():Void {}
}

private class RecordingInputHandler implements ViewportInputHandler {
  public var active:Bool = true;
  public var consumeDown:Bool = false;
  public var consumeMove:Bool = true;
  public var consumeUp:Bool = true;
  public var consumeHover:Bool = false;
  public var consumeKey:Bool = false;
  public var consumeCancel:Bool = false;
  public var cursorValue:Null<String> = null;
  public var message:Null<String> = null;

  public function new(final handlerId:String, final prio:Int, final log:Array<String>) {}

  public function id():String return handlerId;
  public function priority():Int return prio;
  public function isActive(_host:ViewportInputHost):Bool return active;
  public function cursor(_host:ViewportInputHost):Null<String> return cursorValue;
  public function statusMessage(_host:ViewportInputHost):Null<String> return message;

  public function onPointerDown(_host:ViewportInputHost, _event:UiEvent):Bool {
    log.push("down:" + handlerId);
    return consumeDown;
  }

  public function onPointerMove(_host:ViewportInputHost, _event:UiEvent):Bool {
    log.push("move:" + handlerId);
    return consumeMove;
  }

  public function onPointerUp(_host:ViewportInputHost, _event:UiEvent):Bool {
    log.push("up:" + handlerId);
    return consumeUp;
  }

  public function onHover(_host:ViewportInputHost, _localX:Float, _localY:Float, inside:Bool):Bool {
    log.push("hover:" + handlerId + ":" + (inside ? "in" : "out"));
    return consumeHover;
  }

  public function onKeyDown(_host:ViewportInputHost, _event:UiEvent):Bool {
    log.push("key:" + handlerId);
    return consumeKey;
  }

  public function onCancel(_host:ViewportInputHost, commit:Bool):Bool {
    log.push("cancel:" + handlerId + ":" + (commit ? "true" : "false"));
    return consumeCancel;
  }

  public function onDispose(_host:ViewportInputHost):Void {
    log.push("dispose:" + handlerId);
  }
}
