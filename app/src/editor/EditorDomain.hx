package app.editor;

import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserSection;
import app.project.ProjectDocumentSession;
import app.project.SceneFileDialogs;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;

/**
 * Runtime editor domain (e.g. Architecture/.hxon, future PCB/CNC/Mechanical modes).
 * Keeps Main.hx domain-agnostic by encapsulating panels, layout sync, tree providers,
 * viewport handles, and selection sync in one cohesive contract.
 */
interface EditorDomain {
  public function isActive(session:ProjectDocumentSession):Bool;
  public function registerPanels(workspace:DockWorkspaceModel,
      contents:Array<DockPanelContent>,
      getSession:() -> ProjectDocumentSession,
      files:Null<SceneFileDialogs>):Void;
  public function syncLayout(workspace:DockWorkspaceModel,
      session:ProjectDocumentSession,
      designMode:Bool,
      floatingHierarchy:Bool,
      hasViewport:Bool):Void;
  public function hierarchyProvider(session:ProjectDocumentSession):Null<SceneHierarchyProvider>;
  public function onSelectionChanged(session:ProjectDocumentSession, key:String):Void;
  public function allowsGenericObjectEdits(session:ProjectDocumentSession):Bool;
  public function supportsSimulation():Bool;
  public function statusSummary(session:ProjectDocumentSession):Null<String>;
  public function tick(session:ProjectDocumentSession,
      viewport:Null<EditorPerspectiveViewport>,
      requestFrame:() -> Void):Void;
  public function onDocumentLoaded(session:ProjectDocumentSession,
      workspace:DockWorkspaceModel,
      viewport:EditorPerspectiveViewport):Void;
  public function attachViewportHandles(session:ProjectDocumentSession,
      viewport:EditorPerspectiveViewport,
      scene:EditorScene):Void;
  public function showPanel(workspace:DockWorkspaceModel, session:ProjectDocumentSession, id:String):Bool;
  public function projectSections(session:ProjectDocumentSession,
      openPanel:(String) -> Void):Null<Array<ProjectBrowserSection>>;
  public function inspectorView(_host:WorkbenchHost, _context:BuildContext):Null<View> return null;
  public function canHandleEscape(_session:ProjectDocumentSession):Bool return false;
  public function handleEscape(_session:ProjectDocumentSession):Bool return false;
  public function designModeOnly(_session:ProjectDocumentSession):Bool return false;
  public function statusGridLabel(_session:ProjectDocumentSession):Null<String> return null;
  public function statusWorldLabel(_session:ProjectDocumentSession, _variantStack:String):Null<String> return null;
}
