package app.project;

import app.editor.chrome.DocumentTabBar.DocumentTab;
import std.Observable;

/** Open document tabs, active selection, monotonic tab ID allocation, and pending switch state. */
class TabDeck implements Observable {
  public final openTabs:Array<DocumentTab> = [];
  public var activeTabIndex:Int = 0;
  public var tabRevision:Int = 0;
  /** The tab, by ID, that waits for the user to give up the simulation of the active one. */
  public var pendingTab:Null<String> = null;
  @:unobservable public var nextTabId:Int = 2;

  public function new() {}

  /** Allocates the next tab id and default untitled label. */
  public function nextUntitledTab():{id:String, untitledLabel:String} {
    final number = nextTabId++;
    return {id: "tab-" + number, untitledLabel: "Untitled " + number};
  }

  /** Whether any open tab owns `path` directly or as its project reference. */
  public function hasOpenPath(path:String):Bool {
    for (tab in openTabs) {
      if (tab.session.path == path || tab.session.projectReference == path) return true;
    }
    return false;
  }

  public function indexOfPath(path:String):Int {
    for (i in 0...openTabs.length) {
      if (openTabs[i].session.path == path) return i;
    }
    return -1;
  }

  public function indexOfId(id:Null<String>):Int {
    if (id == null) return -1;
    for (i in 0...openTabs.length) {
      if (openTabs[i].id == id) return i;
    }
    return -1;
  }

  public function cancelAllVariants():Void {
    for (tab in openTabs) tab.projectVariants.cancel();
  }

  public function disposeAllSessions():Void {
    for (tab in openTabs) tab.session.dispose();
  }
}
