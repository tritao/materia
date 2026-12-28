package app.workbench;

import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchRegistry;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import processkit.session.SessionProvider;
import std.collections.ReadonlyArray;

/** App-shell host capability exposing the concrete document session, scene, file operations, and viewport. */
interface EditorWorkbenchHost extends WorkbenchHost {
  public private(set) var session:ProjectDocumentSession;
  public var scene:EditorScene {
    get;
  }
  public private(set) var documents:SceneDocumentController;
  /** Null without a window. */
  @:borrowed public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport>;
}

/** Optional capability implemented by workbenches that contribute simulation `SessionProvider`s. */
interface SessionProviderContributor {
  public function sessionProviders():ReadonlyArray<SessionProvider>;
}

/** `WorkbenchCapability` wrapper contributing simulation `SessionProvider`s from a `DeclaredWorkbench`. */
class SessionProviderCapability implements WorkbenchCapability implements SessionProviderContributor {
  public function new(final providers:Array<SessionProvider>) {}

  public function sessionProviders():ReadonlyArray<SessionProvider> return providers;
}

/** Collects simulation `SessionProvider`s from active workbenches without coupling `Workbench` to `processkit-session`. */
class WorkbenchSessionProviders {
  public static function collect(registry:WorkbenchRegistry):Array<SessionProvider> {
    final result:Array<SessionProvider> = [];
    for (w in registry.all()) {
      if (!w.active()) continue;
      if (w is SessionProviderContributor) {
        for (provider in w.sessionProviders()) result.push(provider);
      }
      for (capability in w.capabilities()) {
        if (capability is SessionProviderContributor) {
          for (provider in capability.sessionProviders()) result.push(provider);
        }
      }
    }
    return result;
  }
}
