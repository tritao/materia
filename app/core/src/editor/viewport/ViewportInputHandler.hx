package app.core.editor.viewport;

import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportParameters;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import haxeon.ui.core.UiEvent;
import std.collections.ReadonlyArray;

/**
 * Narrow domain-free viewport host surface exposed by `EditorPerspectiveViewport` to
 * `ViewportInputHandler`s without coupling `app-core` to upper-layer UI kits.
 */
interface ViewportInputHost {
  public final extensions:ExtensionMap;
  @:borrowed public function sceneSurface():SceneSurface;
  @:borrowed public function camera():PerspectiveCamera;
  @:borrowed public function activeParameters():Null<ViewportParameters>;
  public function width():Float;
  public function height():Float;
  public function editingEnabled():Bool;
  public function readOnly():Bool;
  public function gridSnapEnabled():Bool;
  public function gridStep():Float;
  public function hoveredObjectId():Null<String>;
  public function hoveredFaceIndex():Int;
  public function pointerCaptured():Bool;
  public function pointerLocalX():Float;
  public function pointerLocalY():Float;
  public function updatePointerLocal(localX:Float, localY:Float):Void;
  public function capturePointer(handlerId:String, event:UiEvent):Void;
  public function releasePointer(event:UiEvent):Void;
  public function clearHandlerCapture():Void;
  public function requestFrame():Void;
  public function markInteractionDirty():Void;
}

/**
 * Domain-contributed pointer, hover, keyboard, and cancellation handler plugged into
 * `EditorPerspectiveViewport`. Handlers are dispatched in descending `priority()` order
 * (ties broken by registration order). Returning `true` consumes the event and stops
 * dispatch to lower-priority handlers.
 *
 * Handlers are registered outside reactive tracking scopes (at startup or viewport construction).
 */
interface ViewportInputHandler {
  public function id():String;

  /** Higher priorities run first: modal picks (300), sketches (200), hover overlays (100). */
  public function priority():Int return 0;

  /** Whether this handler currently participates in viewport routing. */
  public function isActive(_host:ViewportInputHost):Bool return false;

  /** Optional cursor name override when active; `null` leaves the default cursor. */
  public function cursor(_host:ViewportInputHost):Null<String> return null;

  /** Whether this handler blocks the viewport's right-click context menu while active. */
  public function blocksContextMenu(_host:ViewportInputHost):Bool return false;

  /** Whether this handler blocks starting a generic parameter handle drag while active. */
  public function blocksParameterDrag(_host:ViewportInputHost):Bool return false;

  /** Whether this handler owns an active drag or modal pick counted by viewport `dragging()`. */
  public function isDragging(_host:ViewportInputHost):Bool return false;

  /** User-facing status/prompt message owned by this handler, or `null`. */
  public function statusMessage(_host:ViewportInputHost):Null<String> return null;

  /** Handles a primary pointer press. Return `true` to consume and stop dispatch. */
  public function onPointerDown(_host:ViewportInputHost, _event:UiEvent):Bool return false;

  /** Handles a pointer move (captured or uncaptured). Return `true` to consume. */
  public function onPointerMove(_host:ViewportInputHost, _event:UiEvent):Bool return false;

  /** Handles pointer release/cancel when this handler owns capture. Return `true` to consume. */
  public function onPointerUp(_host:ViewportInputHost, _event:UiEvent):Bool return false;

  /** Handles uncaptured hover update (`inside == true`) or clear (`inside == false`). Return `true` to consume. */
  public function onHover(_host:ViewportInputHost, _localX:Float, _localY:Float, _inside:Bool):Bool return false;

  /** Handles key down after camera navigation keys. Return `true` to consume. */
  public function onKeyDown(_host:ViewportInputHost, _event:UiEvent):Bool return false;

  /** Handles explicit drag commit (`commit == true`) or cancel (`commit == false`). Return `true` if handled. */
  public function onCancel(_host:ViewportInputHost, _commit:Bool):Bool return false;

  /** Releases any per-viewport state owned by this handler when the viewport disposes. */
  public function onDispose(_host:ViewportInputHost):Void {}
}

/**
 * Non-observable priority registry of `ViewportInputHandler`s attached to a viewport, plus
 * process-wide default handlers installed by the composition root at startup.
 */
class ViewportInputHandlers {
  /** Shared double-click timing/slop thresholds (seconds, pixels) for viewport interactions. */
  public static inline final DOUBLE_CLICK_SECONDS:Float = 0.4;
  public static inline final DOUBLE_CLICK_PIXELS:Float = 5.0;

  /** Conventional priority bands so independent kits compose cleanly. */
  public static inline final PRIORITY_MODAL:Int = 300;
  public static inline final PRIORITY_SKETCH:Int = 200;
  public static inline final PRIORITY_HANDLES:Int = 100;

  @:processWide("default viewport input handlers registered at startup on the editor's thread")
  static var defaultHandlers:Array<ViewportInputHandler> = [];

  final handlers:Array<ViewportInputHandler> = [];

  public function new(?initial:ReadonlyArray<ViewportInputHandler>) {
    if (initial != null) {
      for (handler in initial) insertSorted(handlers, handler);
    }
  }

  /** Register a default handler attached to every subsequently constructed viewport (idempotent by id). */
  public static function registerDefault(handler:ViewportInputHandler):Void {
    final id = handler.id();
    if (id == "") throw Exception("Viewport input handler id must be non-empty");
    if (defaultHandlers.exists(existing -> existing.id() == id)) return;
    final next = defaultHandlers.copy();
    insertSorted(next, handler);
    defaultHandlers = next;
  }

  /** Unregister a default handler by id; returns true if removed. */
  public static function unregisterDefault(id:String):Bool {
    if (!defaultHandlers.exists(existing -> existing.id() == id)) return false;
    defaultHandlers = [for (existing in defaultHandlers) if (existing.id() != id) existing];
    return true;
  }

  /** Default handlers currently registered process-wide, in descending priority order. */
  public static function defaults():ReadonlyArray<ViewportInputHandler> return defaultHandlers;

  /** Create a new per-viewport registry seeded with the current process-wide defaults. */
  public static function createWithDefaults():ViewportInputHandlers
    return ViewportInputHandlers(defaultHandlers);

  /** Register a handler on this viewport; rejects empty or duplicate ids. */
  public function register(handler:ViewportInputHandler):Void {
    final id = handler.id();
    if (id == "") throw Exception("Viewport input handler id must be non-empty");
    if (handlers.exists(existing -> existing.id() == id))
      throw Exception('Duplicate viewport input handler "$id"');
    insertSorted(handlers, handler);
  }

  /** Remove a handler by id; returns true if found and removed. */
  public function unregister(id:String):Bool {
    for (index in 0...handlers.length) {
      if (handlers[index].id() == id) {
        handlers.splice(index, 1);
        return true;
      }
    }
    return false;
  }

  public function find(id:String):Null<ViewportInputHandler> {
    for (handler in handlers) {
      if (handler.id() == id) return handler;
    }
    return null;
  }

  public function all():ReadonlyArray<ViewportInputHandler> return handlers;

  public function activeCursor(host:ViewportInputHost):Null<String> {
    for (handler in handlers) {
      if (!handler.isActive(host)) continue;
      final value = handler.cursor(host);
      if (value != null) return value;
    }
    return null;
  }

  public function blocksContextMenu(host:ViewportInputHost):Bool {
    for (handler in handlers) {
      if (handler.isActive(host) && handler.blocksContextMenu(host)) return true;
    }
    return false;
  }

  public function blocksParameterDrag(host:ViewportInputHost):Bool {
    for (handler in handlers) {
      if (handler.isActive(host) && handler.blocksParameterDrag(host)) return true;
    }
    return false;
  }

  public function isDragging(host:ViewportInputHost):Bool {
    for (handler in handlers) {
      if (handler.isActive(host) && handler.isDragging(host)) return true;
    }
    return false;
  }

  public function statusMessage(host:ViewportInputHost):Null<String> {
    for (handler in handlers) {
      if (!handler.isActive(host)) continue;
      final message = handler.statusMessage(host);
      if (message != null) return message;
    }
    return null;
  }

  public function dispatchPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    for (handler in handlers) {
      if (handler.isActive(host) && handler.onPointerDown(host, event)) return true;
    }
    return false;
  }

  public function dispatchPointerMove(host:ViewportInputHost, event:UiEvent, ?capturedId:String):Bool {
    if (capturedId != null) {
      final captured = find(capturedId);
      return captured != null && captured.onPointerMove(host, event);
    }
    for (handler in handlers) {
      if (handler.isActive(host) && handler.onPointerMove(host, event)) return true;
    }
    return false;
  }

  public function dispatchPointerUp(host:ViewportInputHost, event:UiEvent, ?capturedId:String):Bool {
    if (capturedId != null) {
      final captured = find(capturedId);
      return captured != null && captured.onPointerUp(host, event);
    }
    for (handler in handlers) {
      if (handler.isActive(host) && handler.onPointerUp(host, event)) return true;
    }
    return false;
  }

  public function dispatchHover(host:ViewportInputHost, localX:Float, localY:Float, inside:Bool):Bool {
    for (handler in handlers) {
      if (handler.isActive(host) && handler.onHover(host, localX, localY, inside)) return true;
    }
    return false;
  }

  public function dispatchKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    for (handler in handlers) {
      if (handler.isActive(host) && handler.onKeyDown(host, event)) return true;
    }
    return false;
  }

  public function dispatchCancel(host:ViewportInputHost, commit:Bool, ?capturedId:String):Bool {
    if (capturedId != null) {
      final captured = find(capturedId);
      if (captured != null && captured.onCancel(host, commit)) return true;
    }
    for (handler in handlers) {
      if (handler.isActive(host) && handler.onCancel(host, commit)) return true;
    }
    return false;
  }

  public function disposeAll(host:ViewportInputHost):Void {
    var index = handlers.length - 1;
    while (index >= 0) {
      handlers[index].onDispose(host);
      index--;
    }
    handlers.truncate(0);
  }

  /** Insert stably so higher priority runs first and equal priorities preserve registration order. */
  static function insertSorted(list:Array<ViewportInputHandler>, handler:ViewportInputHandler):Void {
    final p = handler.priority();
    var index = 0;
    while (index < list.length && list[index].priority() >= p) index++;
    list.insert(index, handler);
  }
}
