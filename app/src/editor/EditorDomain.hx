package app.editor;

import app.core.editor.SceneHierarchyProvider;

import app.core.project.SceneFileDialogs;
import app.core.workbench.Workbench.WorkbenchHost;
import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserSection;
import app.project.ProjectDocumentSession;
import app.project.SceneCollision.SceneCollisionPair;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;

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
  public function hasOpenDocument(session:ProjectDocumentSession):Bool return isActive(session);
  public function tabIcon(_session:ProjectDocumentSession):Null<IconName> return null;
  public function moreMenuCommandIds(_session:ProjectDocumentSession):Array<String> return [];
  public function integrityCollisionPairs(_session:ProjectDocumentSession):Array<SceneCollisionPair> return [];
  public function canSave(_session:ProjectDocumentSession):Bool return true;
  public function canSaveAs(_session:ProjectDocumentSession):Bool return true;
  public function genericObjectEditLockReason(session:ProjectDocumentSession):Null<String>
    return allowsGenericObjectEdits(session) ? null
      : "This project's source file defines its parts. Extrusions can be added to scene documents.";
  public function canDeleteSelection(_host:WorkbenchHost):Bool return false;
  public function deleteSelection(_host:WorkbenchHost):Bool return false;
  public function registerCommands(_commands:CommandRegistry, _host:WorkbenchHost):Void {}
}
