package app.workbench;

import app.core.ui.CatalogBrowser;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchRegistry;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.simulation.ApplicationSimulation;
import app.simulation.ProjectKinematicPreview;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import machinekit.ui.FidelityPanel.GeometryPreviewTransport;
import nativekit.sim.SimulationFidelity;
import processkit.session.SessionProvider;
import simkit.blueprint.ui.ProjectVariantModel;
import std.collections.ReadonlyArray;

/** App-shell host capability exposing concrete `EditorScene`, `ProjectDocumentSession`, and `EditorPerspectiveViewport`. */
interface EditorWorkbenchHost extends WorkbenchHost {
  public private(set) var session:ProjectDocumentSession;
  public var scene:EditorScene {
    get;
  }
  public private(set) var documents:SceneDocumentController;
  public var designVariantModel:ProjectVariantModel {
    get;
  }
  public final catalogBrowser:CatalogBrowser;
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

/** Host capability exposing simulation transport and kinematic preview controls to simulation workbenches. */
interface SimulationWorkbenchHost extends EditorWorkbenchHost {
  public final simulation:ApplicationSimulation;
  public var previewFidelity:SimulationFidelity {
    get;
  }
  public var kinematicPreview:Null<ProjectKinematicPreview> {
    get;
  }
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public var previewTransport:Null<GeometryPreviewTransport> {
    get;
  }

  /** Builds the simulation without blocking the editor, and runs `after` once it is ready. */
  public function prepareSimulation(?after:() -> Void):Void;

  public function enterSimulationMode():Void;

  /** Ends the simulation or the preview and returns to where it was started from. */
  public function stopSimulation():Void;

  public function openGeometryPreview():Void;

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(?reason:String):Void;
}
