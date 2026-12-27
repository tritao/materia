package app.editor;

import app.blueprint.RecipeHandles;
import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import app.editor.cad.AssemblyLinkInspector;
import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserSection;
import app.project.ProjectDocumentSession;
import app.project.SceneFileDialogs;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;

/** Mechanical HXON projects use the normal perspective viewport and source-owned placements. */
class RecipeDomain implements EditorDomain {
  public function new() {}
  public function isActive(session:ProjectDocumentSession):Bool return session.mechanical != null;
  public function registerPanels(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      getSession:() -> ProjectDocumentSession, files:Null<SceneFileDialogs>):Void {}
  public function syncLayout(workspace:DockWorkspaceModel, session:ProjectDocumentSession,
      designMode:Bool, floatingHierarchy:Bool, hasViewport:Bool):Void {
    if (!isActive(session) || !hasViewport || !designMode) return;
    if (floatingHierarchy && workspace.isOpen("hierarchy")) workspace.close("hierarchy");
    for (panel in ["bim", "sensors", "console", "telemetry"]) {
      if (workspace.isOpen(panel)) workspace.close(panel);
    }
  }
  public function hierarchyProvider(session:ProjectDocumentSession):Null<SceneHierarchyProvider> {
    final project = session.mechanical;
    return project == null ? null : new RecipeHierarchy(project);
  }
  public function onSelectionChanged(session:ProjectDocumentSession, key:String):Void {
    // An interference pair stays highlighted only while one of its parts is selected. Runs every frame.
    final highlighted = session.scene.highlightedObjects;
    if (isActive(session) && highlighted != null && !highlighted.contains(session.scene.selectedId))
      session.scene.highlightObjects(null);
  }
  public function allowsGenericObjectEdits(session:ProjectDocumentSession):Bool return !isActive(session);
  public function supportsSimulation():Bool return false;
  public function statusSummary(session:ProjectDocumentSession):Null<String> {
    final project = session.mechanical;
    if (project == null) return null;
    return project.current.source.document.roots[0].labels[0] + " · " + session.scene.items().length
      + (session.canSaveAssembly()
      ? " parts · Select a linked part and drag an axis or the yaw ring"
      : session.canSaveRecipeAssembly() ? " parts · Select a motor plate to place screws" : " parts · Read-only");
  }
  public function tick(session:ProjectDocumentSession, viewport:Null<EditorPerspectiveViewport>,
      requestFrame:() -> Void):Void {}
  public function onDocumentLoaded(session:ProjectDocumentSession, workspace:DockWorkspaceModel,
      viewport:EditorPerspectiveViewport):Void {
    if (!isActive(session)) return;
    workspace.activate("perspective");
    viewport.fitAll();
  }
  public function attachViewportHandles(session:ProjectDocumentSession, viewport:EditorPerspectiveViewport,
      scene:EditorScene):Void {
    final project = session.mechanical;
    if (viewport.parameters == null && project != null
      && (project.current.source.hasLinkedParts() || session.canSaveRecipeAssembly())) {
      viewport.parameters = new RecipeHandles(session, project, viewport.previewPlacement);
    }
  }
  public function showPanel(workspace:DockWorkspaceModel, session:ProjectDocumentSession, id:String):Bool return false;
  public function projectSections(session:ProjectDocumentSession,
      openPanel:(String) -> Void):Null<Array<ProjectBrowserSection>> return null;
}

private class RecipeHierarchy implements SceneHierarchyProvider {
  final project:RecipeProject;
  public function new(project:RecipeProject) this.project = project;

  public function build(objectIds:Array<String>, labelOf:(String) -> String):Null<SceneHierarchySnapshot> {
    // Read the current revision: edits add and remove pattern groups.
    final source = project.current.source;
    final root = source.document.roots[0];
    final assembly = "recipe-assembly";
    final groups = new Map<String, SceneHierarchyGroup>();
    final children = new Map<String, Array<String>>();
    final parents = new Map<String, String>();
    final available = [for (id in objectIds) id => true];
    function group(key:String, label:String, kind:String):Array<String> {
      groups.set(key, {
        label: label,
        path: key == assembly ? label : root.labels[0] + " / " + label,
        kind: kind,
        icon: IconName.Hierarchy,
        defaultExpanded: true,
        unitLabel: "parts"
      });
      final members:Array<String> = [];
      children.set(key, members);
      return members;
    }
    final types = group(assembly, root.labels[0], "Assembly");
    for (block in root.children) {
      if (block.kind == "linkedPart") {
        final owner = block.id ?? throw new Exception("Missing linked part ID");
        final id = RecipeScene.objectId(owner);
        if (machinekit.authoring.LinkedPartSuppression.suppressed(source, owner)) {
          final key = AssemblyLinkInspector.SUPPRESSED + owner;
          group(key, block.labels[0] + " (suppressed)", "Suppressed part");
          types.push(key);
          parents.set(key, assembly);
        } else if (available.exists(id)) {
          types.push(id);
          parents.set(id, assembly);
        }
      } else if (block.kind == "linkedAssembly" || machinekit.authoring.OccurrencePattern.isPattern(block.kind)) {
        final owner = block.id ?? throw new Exception("Missing occurrence owner");
        final nested = block.kind == "linkedAssembly";
        final prefix = RecipeScene.objectId(owner) + "/";
        final leaves = objectIds.filter(id -> id.startsWith(prefix));
        // A pattern with every copy suppressed keeps its group, so that it can still be selected and edited.
        if (leaves.length == 0 && nested) continue;
        final key = (nested ? "recipe-assembly:" : "recipe-pattern:") + owner;
        final members = group(key, block.labels[0], nested ? "Linked assembly" : "Pattern");
        types.push(key);
        parents.set(key, assembly);
        for (id in leaves) {
          members.push(id);
          parents.set(id, key);
        }
      } else if (source.binding.isMember(block.kind)) {
        final id = RecipeScene.objectId(block.id ?? throw new Exception("Missing member ID"));
        if (!available.exists(id)) continue;
        final family = source.binding.family(block.kind) ?? throw new Exception("Missing recipe");
        final type = switch family.contract.family.reference(block) {
          case Ok(reference): reference;
          case Err(reason): throw new Exception('Could not read the type of ${block.kind} #${block.id}: $reason');
        };
        final key = "recipe-type:" + type;
        var members = children.get(key);
        if (members == null) {
          final definition = source.document.byId(type) ?? throw new Exception("Missing definition");
          members = group(key, definition.labels[0], "Type");
          types.push(key);
          parents.set(key, assembly);
        }
        members.push(id);
        parents.set(id, key);
      }
    }
    return {groups: groups, children: children, parents: parents, shortLabels: [], rootOrder: [assembly]};
  }
}
