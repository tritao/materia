package app.workbench;

import app.core.ui.CatalogBrowser;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchRegistry;

import app.core.workbench.Workbench.WorkbenchHost;
import app.editor.ObjectKindProvider;
import app.editor.extrusion.ExtrusionBrowser;
import app.editor.machine.FidelityPanel.GeometryPreviewTransport;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.simulation.ApplicationSimulation;
import app.simulation.ProjectKinematicPreview;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import nativekit.sim.SimulationFidelity;
import processkit.moonraker.PrinterLink;
import processkit.session.SessionProvider;
import std.collections.ReadonlyArray;

/** App-shell host capability exposing concrete `EditorScene`, `ProjectDocumentSession`, and `EditorPerspectiveViewport`. */
interface EditorWorkbenchHost extends WorkbenchHost {
  public private(set) var session:ProjectDocumentSession;
  public var scene:EditorScene {
    get;
  }
  public private(set) var documents:SceneDocumentController;
  public final catalogBrowser:CatalogBrowser;
  /** Null without a window. */
  @:borrowed public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport>;
}

/** Optional capability implemented by workbenches that contribute `ObjectKindProvider`s. */
interface ObjectKindContributor {
  public function objectKindProviders():Array<ObjectKindProvider>;
}

/** Collects `ObjectKindProvider`s across a `WorkbenchRegistry` without coupling `app-core` to `ObjectKindProvider`. */
class WorkbenchObjectKinds {
  public static function collect(registry:WorkbenchRegistry):Array<ObjectKindProvider> {
    final result:Array<ObjectKindProvider> = [];
    for (w in registry.all()) {
      if (w is ObjectKindContributor) {
        for (provider in w.objectKindProviders()) result.push(provider);
      }
    }
    return result;
  }
}

/** Optional capability implemented by workbenches that contribute simulation `SessionProvider`s. */
interface SessionProviderContributor {
  public function sessionProviders():ReadonlyArray<SessionProvider>;
}

/** Collects simulation `SessionProvider`s from active workbenches without coupling `Workbench` to `processkit-session`. */
class WorkbenchSessionProviders {
  public static function collect(registry:WorkbenchRegistry):Array<SessionProvider> {
    final result:Array<SessionProvider> = [];
    for (w in registry.all()) {
      if (w.active() && w is SessionProviderContributor) {
        for (provider in w.sessionProviders()) result.push(provider);
      }
    }
    return result;
  }
}

/** Host capability exposing the extrusion library browser to assembly workbenches. */
interface ExtrusionWorkbenchHost extends EditorWorkbenchHost {
  public final extrusionBrowser:ExtrusionBrowser;
}

/** Host capability exposing live printer link and mirroring controls to CNC/printing workbenches. */
interface PrinterWorkbenchHost extends EditorWorkbenchHost {
  public final printerLink:PrinterLink;
  /** Whether a printer model follows the machine `printerLink` is connected to. */
  public var mirrorPrinter:Bool {
    get;
  }

  /** Why the open document cannot show the machine now, or null when it can. */
  public function printerMirrorBlocked():Null<String>;

  /** Makes the open document's printer model follow the machine. Throws when `printerMirrorBlocked` says why not. */
  public function startPrinterMirror():Void;

  /**
   * Ends the mirror and puts the model back in its design pose. `why` is left out when the user turned it off. Returns what
   * to tell the user.
   */
  public function stopPrinterMirror(?why:String):String;
}

/** Host capability exposing simulation transport and kinematic preview controls to simulation workbenches. */
interface SimulationWorkbenchHost extends EditorWorkbenchHost {
  public final simulation:ApplicationSimulation;
  public var previewFidelity:SimulationFidelity {
    get;
  }
  public private(set) var kinematicPreview:Null<ProjectKinematicPreview>;
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public private(set) var previewTransport:Null<GeometryPreviewTransport>;

  /** Builds the simulation without blocking the editor, and runs `after` once it is ready. */
  public function prepareSimulation(?after:() -> Void):Void;

  public function enterSimulationMode():Void;

  /** Ends the simulation or the preview and returns to where it was started from. */
  public function stopSimulation():Void;

  public function openGeometryPreview():Void;

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(?reason:String):Void;
}
