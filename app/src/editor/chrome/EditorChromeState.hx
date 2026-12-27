package app.editor.chrome;

import std.Observable;

/** Transient chrome state for editor menus, popovers, rename dialog, and hierarchy search. */
class EditorChromeState implements Observable {
  public var paletteVisible:Bool = false;
  public var toolbarMenuVisible:Bool = false;
  public var contextMenuVisible:Bool = false;
  public var contextMenuX:Float = 0.0;
  public var contextMenuY:Float = 0.0;
  public var hierarchyAddVisible:Bool = false;
  public var hierarchyAddX:Float = 12.0;
  public var hierarchyAddY:Float = 120.0;
  public var hierarchyMenuVisible:Bool = false;
  public var hierarchyMenuX:Float = 0.0;
  public var hierarchyMenuY:Float = 0.0;
  public var visibilityPopupVisible:Bool = false;
  public var visibilityPopupX:Float = 0.0;
  public var visibilityPopupY:Float = 0.0;
  public var viewportOptionsVisible:Bool = false;
  public var viewportOptionsX:Float = 0.0;
  public var viewportOptionsY:Float = 0.0;
  public var viewAngleMenuVisible:Bool = false;
  public var viewAngleMenuX:Float = 0.0;
  public var viewAngleMenuY:Float = 0.0;
  public var renameId:Null<String> = null;
  public var renameValue:String = "";
  public var hierarchySearch:String = "";

  public function new() {}

  /** Whether any transient menu, popover, or command palette is currently open. */
  public function hasOpenPopover():Bool
    return paletteVisible || toolbarMenuVisible || contextMenuVisible || hierarchyAddVisible
      || hierarchyMenuVisible || visibilityPopupVisible || viewportOptionsVisible || viewAngleMenuVisible;

  /** Closes all transient menus, popovers, and the command palette. */
  public function closePopovers():Void {
    paletteVisible = false;
    toolbarMenuVisible = false;
    contextMenuVisible = false;
    hierarchyAddVisible = false;
    hierarchyMenuVisible = false;
    visibilityPopupVisible = false;
    viewportOptionsVisible = false;
    viewAngleMenuVisible = false;
  }
}
