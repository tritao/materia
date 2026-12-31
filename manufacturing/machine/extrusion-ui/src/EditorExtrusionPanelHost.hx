package materia.machine.extrusion.ui;

import app.core.ui.CatalogBrowser;
import app.core.workbench.ForwardingWorkbenchHost;
import app.core.workbench.HostServices;
import app.core.workbench.HostServices.DocumentTabsHostService;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.parametric.Document;
import materia.machine.extrusion.ui.ExtrusionEditing.ExtrusionEditingSurface;
import materia.machine.extrusion.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Observable;
import std.bytes.Bytes;

/** A workbench host, with the host's tabs and catalog, as the extrusion library and frame panels see it. */
class EditorExtrusionPanelHost extends ForwardingWorkbenchHost implements ExtrusionPanelHost implements Observable {
  public final catalogBrowser:CatalogBrowser;

  public function new(final host:WorkbenchHost, final tabs:DocumentTabsHostService) {
    super(host);
    catalogBrowser = host.extensions.get(HostServices.CATALOG) ?? throw "The host has no catalog";
  }

  public var extrusionBrowser:ExtrusionBrowser {
    get return ExtrusionBrowser.of(this);
  }
  public var extrusionScene:ExtrusionEditingSurface {
    get return host.sceneSurface.extensions.get(ExtrusionSceneSurfaces.KEY) as? ExtrusionEditingSurface
      ?? throw "The scene has no extrusion surface";
  }
  public var extrusionFrameSession:ExtrusionFrameSessionSurface {
    get return host.documentSession.extensions.get(ExtrusionFrameEditing.SESSION_KEY)
      ?? throw "The document has no frame session";
  }

  public function isKinematicPreviewOpen():Bool
    return host.extensions.get(SimulationHostServices.HOST)?.isGeometryPreviewOpen() == true;
  public function extrusionDocumentLock():Null<String> return tabs.documentEditLock();
  public function extrusionPendingReason():Null<String> return tabs.pendingDocumentReason();
  public function requestNewSceneTab():Void tabs.requestNewSceneTab();
  public function isEmptyUntitledTab():Bool return tabs.isEmptyUntitledTab();
  public function hasOpenDocumentPath(path:String):Bool return tabs.hasOpenDocumentPath(path);
  public function extrusionRecipeDocument():Null<Document> return extrusionFrameSession.recipeDocument;
  public function openGeneratedFrameArtifact(bytes:Bytes, path:String):Void tabs.openGeneratedArtifact(bytes, path);
  public function beginExtrusionPick(onPick:(String, Array<Float>) -> Bool, onCancel:() -> Void):Void
    tabs.beginPointPick(onPick, onCancel, "Pick a profile mounting surface (Esc cancels)");
  public function cancelExtrusionPick():Void tabs.cancelPointPick();
}
