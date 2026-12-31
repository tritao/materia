package app.core.workbench;

import app.core.editor.ObjectKindProvider;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.CatalogBrowser.CatalogSource;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockDropZone;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.widgets.layout.Stack.StackChild;
import std.collections.ReadonlyArray;

/** A tab group of the default layout, around the 3D view. */
enum DockRegion {
  /** With the hierarchy. */
  Left;
  /** With the inspector. */
  Right;
  /** With the console. */
  Bottom;
}

/**
 * Where a dock panel goes in the editor's layouts, which know only the panels of the editor itself. Panels with the
 * same order keep the order their workbenches were registered in. The defaults are for a panel that stays closed
 * until something opens it.
 */
struct PanelDockPlacement {
  /** The tab group the default layout opens the panel in, or null to leave it closed. */
  public final defaultRegion:Null<DockRegion> = null;
  /** Its place among the panels extensions add to that group, which follow the editor's own. */
  public final defaultOrder:Int = 100;
  /**
   * Its place in the control strip of the Simulate layout, or null to leave it out. The layout also keeps the `Bottom`
   * panels that are not in the strip.
   */
  public final simulateOrder:Null<Int> = null;
  /** The panels to open it beside, as a tab of the first one that is open. */
  public final showNeighbours:ReadonlyArray<String> = [];
  /** The edge of the 3D view it opens along when no neighbour is open. */
  public final fallbackEdge:DockDropZone = DockDropZone.Right;
  /** What its `workspace.show.` command ends in; null for a panel without a command and an entry in the Panels menu. */
  public final menuCommandName:Null<String> = null;
  public final menuOrder:Int = 100;
}

/** The placement of the dock panel `id`. */
struct RegisteredPanelPlacement {
  public final id:String;
  public final placement:PanelDockPlacement;
}

/** A dock panel and what it shows on a host. */
struct WorkbenchPanel {
  public final descriptor:DockPanelDescriptor;
  /** Null for a host that cannot show the panel. */
  public final content:(WorkbenchHost) -> Null<DockPanelContent>;
  /** Null for a panel that no layout or menu has. */
  public final placement:Null<PanelDockPlacement> = null;
}

/**
 * What an extension adds to a workbench it does not own, through `EditorPluginBundle.withWorkbenchContribution`.
 * It follows what the workbench has itself, except that commands and catalog sources come first.
 */
struct WorkbenchContribution {
  /** The commands `registerCommands` adds. The workbench's descriptor names them with its own. */
  public final commandIds:ReadonlyArray<String> = [];
  public final registerCommands:Null<(CommandRegistry, WorkbenchHost) -> Void> = null;
  public final kinds:ReadonlyArray<ObjectKindProvider> = [];
  /** Contributions to slots of which only domain kits know the type, such as simulation session providers. */
  public final capabilities:ReadonlyArray<WorkbenchCapability> = [];
  public final panels:ReadonlyArray<WorkbenchPanel> = [];
  /** Sources for the host's catalog browser. Not asked on a host without one. */
  public final catalogSources:Null<(WorkbenchHost) -> Array<CatalogSource>> = null;
  public final inspectorFooterSections:Null<(WorkbenchHost) -> Array<{key:String, view:View}>> = null;
  /** Layers over the workbench's own. */
  public final viewportOverlays:Null<(WorkbenchContext) -> Array<ViewportOverlayLayer>> = null;
  public final viewportHeader:Null<(WorkbenchHost, Float) -> Null<View>> = null;
  public final viewportHudLayers:Null<(WorkbenchHost, Float) -> Array<StackChild>> = null;
  public final onDocumentChanged:Null<(WorkbenchHost) -> Void> = null;
  public final onFrameUpdate:Null<(WorkbenchHost) -> Void> = null;
  public final onPresentationTick:Null<(WorkbenchHost, Float) -> Void> = null;
  public final onDispose:Null<(WorkbenchHost) -> Void> = null;
}

/**
 * The contributions to one workbench, in the order the extensions were composed. `DeclaredWorkbench` applies all of
 * them but the meaning of `capabilities`, which the workbench's kit reads with `capabilitiesMatching`.
 */
class WorkbenchContributions {
  public function new(public final all:ReadonlyArray<WorkbenchContribution>) {}

  /** What `match` makes of each capability, without the ones it returns null for: `cap -> cap as? MyCapability`. */
  public function capabilitiesMatching<T>(match:(WorkbenchCapability) -> Null<T>):Array<T> {
    final out:Array<T> = [];
    for (contribution in all) {
      for (capability in contribution.capabilities) {
        final found = match(capability);
        if (found != null) out.push(found);
      }
    }
    return out;
  }
}
