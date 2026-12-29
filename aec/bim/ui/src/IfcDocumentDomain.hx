package materia.bim.ui;

import materia.bim.ui.BimDocumentOpeners.BimOpenHosts;
import app.core.editor.SceneHierarchyProvider;
import app.core.project.DocumentSessionSurface;
import app.core.project.FileDocumentOpener;
import app.core.project.FileDocumentOpener.FileOpenContext;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.ViewportSurface;
import app.core.workbench.DocumentDomain.DocumentDomainHandler;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;

/** Read-only `.ifc` document domain contributed by `BimWorkbench`: spatial hierarchy, selection and status. */
class IfcDocumentDomain implements DocumentDomainHandler {
  public function new() {}

  public function isActive(session:DocumentSessionSurface):Bool
    return session.extensions.get(IfcSession.DOC_KEY) != null;

  /** Every domain gets this call, so the panels of other documents are left alone. */
  public function syncLayout(workspace:DockWorkspaceModel,
      session:DocumentSessionSurface,
      designMode:Bool,
      floatingHierarchy:Bool,
      _hasViewport:Bool):Void {
    if (!designMode || !isActive(session)) return;
    if (!floatingHierarchy) EditorWorkspaceLayout.showPanel(workspace, "hierarchy");
    EditorWorkspaceLayout.showPanel(workspace, "inspector");
  }

  public function hierarchyProvider(session:DocumentSessionSurface):Null<SceneHierarchyProvider>
    return IfcHierarchyProvider(() -> session.extensions.get(IfcSession.DOC_KEY));

  public function onDocumentLoaded(session:DocumentSessionSurface,
      workspace:DockWorkspaceModel,
      viewport:ViewportSurface):Void {
    if (!isActive(session)) return;
    workspace.activate("perspective");
    viewport.fitAll();
  }

  public function onSelectionChanged(session:DocumentSessionSurface, key:String):Void
    session.extensions.get(IfcSession.DOC_KEY)?.followSelection(key);

  public function allowsGenericObjectEdits(_session:DocumentSessionSurface):Bool return false;

  public function genericObjectEditLockReason(_session:DocumentSessionSurface):Null<String>
    return "This document is an IFC model, which is read-only.";

  public function supportsSimulation():Bool return false;
  public function canSave(_session:DocumentSessionSurface):Bool return false;
  public function canSaveAs(_session:DocumentSessionSurface):Bool return false;
  public function designModeOnly(_session:DocumentSessionSurface):Bool return true;

  public function statusSummary(session:DocumentSessionSurface):Null<String>
    return session.extensions.get(IfcSession.DOC_KEY)?.summary();

  public function statusWorldLabel(session:DocumentSessionSurface, _variantStack:String):Null<String>
    return isActive(session) ? "IFC · Read-only" : null;

  public function tabIcon(session:DocumentSessionSurface):Null<IconName>
    return isActive(session) ? IconName.Building : null;
}

/** Opens `.ifc` files as an `IfcSession`. A file that cannot be parsed leaves the open document as it is. */
class IfcFileOpener implements FileDocumentOpener {
  public static inline final ID = "materia.bim.ifc";

  public function new() {}

  public function id():String return ID;

  public function matches(path:String):Bool return path.toLowerCase().endsWith(".ifc");

  public function open(context:FileOpenContext):Void {
    final host = BimOpenHosts.of(context.session);
    if (host == null) throw Exception("Session does not support IFC documents");
    final opened = switch IfcSession.fromSource(context.text(), context.absolute) {
      case Ok(session): session;
      case Err(reason): throw Exception('Could not read IFC file "${context.absolute}": $reason');
    };
    // Installing a scene replaces the document and clears its extensions, so the session is attached after it.
    final scene = opened.prepareScene();
    host.installSceneRecords(scene.records, scene.meshes, context.absolute, true);
    host.session.extensions.set(IfcSession.DOC_KEY, opened);
  }
}
