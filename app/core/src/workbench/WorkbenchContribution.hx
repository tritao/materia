package app.core.workbench;

import app.core.editor.ObjectKindProvider;
import app.core.ui.CatalogBrowser.CatalogSource;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.widgets.layout.Stack.StackChild;
import std.collections.ReadonlyArray;

/** A dock panel and what it shows on a host. */
struct WorkbenchPanel {
  public final descriptor:DockPanelDescriptor;
  /** Null for a host that cannot show the panel. */
  public final content:(WorkbenchHost) -> Null<DockPanelContent>;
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
