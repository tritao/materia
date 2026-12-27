package app.editor;

import app.Main.ReferenceEditorApp;
import app.blueprint.RecipeHandles;
import app.blueprint.RecipeInspector;
import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import app.editor.blueprint.HxonSchemaInspector;
import app.editor.cad.AssemblyLinkInspector;
import app.editor.cad.FastenerInspector;
import app.editor.cad.InterferenceResults;
import app.editor.cad.MateInspector;
import app.editor.cad.PatternInspector;
import app.editor.cad.RelationsInspector;
import app.editor.chrome.ProjectBrowserPanel.ProjectBrowserSection;
import app.project.ProjectDocumentSession;
import app.project.SceneFileDialogs;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.text.Text;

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

  public function canSave(session:ProjectDocumentSession):Bool
    return session.mechanical == null || session.canSaveRecipeAssembly();

  public function canSaveAs(session:ProjectDocumentSession):Bool
    return session.mechanical == null;

  public function inspectorView(host:WorkbenchHost, _context:BuildContext):Null<View> {
    if (!(host is ReferenceEditorApp)) return null;
    final mechanical = host.session.mechanical;
    if (mechanical == null) return null;
    final groupKey = host.treeModel.selectionKey();
    final group = host.treeModel.groupInfo(groupKey);
    return buildMechanicalSection(host, mechanical, groupKey, group, InspectorPanel.contentStyle(host));
  }

  static function buildMechanicalSection(app:ReferenceEditorApp, mechanical:RecipeProject, groupKey:String,
      group:Null<{label:String, path:String, kind:String, count:Int, shown:Int}>, style:LayoutStyle):View {
    final scene = app.scene;
    final session = app.session;
    final selected = scene.object(scene.selectedId);
    final title = group != null ? group.label : selected == null ? "Mechanical assembly" : selected.label;
    final info = mechanical.current.lines().length
      + (session.canSaveAssembly() ? " BOM lines · Linked placements"
      : session.canSaveRecipeAssembly() ? " BOM lines" : " BOM lines · Read-only");
    final rows = [
      new Keyed("heading", app.sectionHeading(title)),
      new Keyed("recipe-summary", new Text(info))
    ];
    final assembly = mechanical.current.assembly;
    if (assembly != null && selected != null) {
      final path = mechanical.current.memberOf(scene.selectedId);
      final part = path == null ? null : assembly.occurrence(path).part;
      if (part != null) {
        rows.push(new Keyed("linked-quantity",
          new Text('Part #$part · Quantity in assembly: ${assembly.partQuantity(part)}')));
      }
    }
    _ = scene.contentRevision;
    function warning(key:String, message:Null<String>):Void {
      if (message != null) {
        rows.push(new Keyed(key, new Text(message, null, app.appearance.theme.tokens.danger,
          TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
    }
    warning("refresh-warning", session.assemblyRefreshError);
    warning("placement-warning", session.placementError);
    final insertion = session.activeInsertion();
    final advisory = session.placementReport;
    if (advisory != null) {
      InterferenceResults.appendPreview(rows, session, advisory, insertion,
        app.appearance.theme.tokens.danger);
    }
    if (insertion != null) {
      AssemblyLinkInspector.placement(rows, session, insertion, app.perspectiveViewport,
        key -> app.treeModel.selectKey(key),
        () -> app.session != session || app.documents.blocked());
      return InspectorPanel.scrollingRows(rows, style);
    }
    final member = mechanical.current.memberOf(scene.selectedId);
    if (componentRows(rows, app, mechanical, member)) return InspectorPanel.scrollingRows(rows, style);
    if (member != null && session.canSaveAssembly()) {
      MateInspector.appendFreedom(rows, mechanical.current.source, member);
    }
    AssemblyLinkInspector.append(rows, session, mechanical, groupKey, key -> app.treeModel.selectKey(key),
      () -> app.session != session || app.documents.blocked() || app.perspectiveViewport?.activeMatePick() != null
      || app.treeModel.selectionKey() != groupKey);
    if (session.canSaveAssembly()) {
      rows.push(new Keyed("concentric",
        app.sceneAction("assembly.mate-coaxial", "Concentric mate", null)));
    }
    final isStale = () -> app.session != session || app.documents.blocked();
    for (mate in mechanical.current.source.coaxialMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child))
        MateInspector.appendConcentric(rows, session, mechanical, mate, isStale);
    }
    for (mate in mechanical.current.source.coaxialMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child)) {
        final joint = mechanical.current.source.prismaticJoints().find(other -> other.mate.id == mate.id);
        if (joint != null) MateInspector.appendPrismatic(rows, session, mechanical, joint, isStale);
        else if (session.prismaticCandidate(RecipeScene.objectId(mate.child))?.id == mate.id) {
          rows.push(new Keyed("convert-mates-to-joint",
            app.sceneAction("assembly.convert-to-joint", "Make Prismatic joint", IconName.Plus)));
        } else if (session.canSaveAssembly() && mate.twist == null && mate.offset == null) {
          rows.push(new Keyed("prismatic-hint", new Text("Set a twist to allow a prismatic joint")));
        }
        final turn = mechanical.current.source.revoluteJoints().find(other -> other.mate.id == mate.id);
        if (turn != null) MateInspector.appendRevolute(rows, session, mechanical, turn, isStale);
        else if (session.revoluteCandidate(RecipeScene.objectId(mate.child))?.id == mate.id) {
          rows.push(new Keyed("convert-mates-to-joint",
            app.sceneAction("assembly.convert-to-joint", "Make Revolute joint", IconName.Plus)));
        }
      }
    }
    for (mate in mechanical.current.source.faceMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child))
        MateInspector.append(rows, session, mechanical, mate, isStale, app.perspectiveViewport);
    }
    FastenerInspector.append(rows, session, mechanical, isStale);
    PatternInspector.append(rows, session, mechanical, groupKey, key -> app.treeModel.selectKey(key), isStale,
      () -> app.invalidateView());
    RelationsInspector.append(rows, session, mechanical, key -> app.treeModel.selectKey(key), isStale);
    if (session.canCheckInterference()) {
      rows.push(new Keyed("interference", app.sceneAction("assembly.check-interference", "Check interference", null)));
      InterferenceResults.append(rows, session, isStale, app.appearance.theme.tokens.danger);
    }
    rows.push(new Keyed("frame", app.sceneAction("scene.frame-selected", "Frame selection", null)));
    return InspectorPanel.scrollingRows(rows, style);
  }

  /** Only a directly authored recipe occurrence owns editable parameters. */
  static function componentRows(rows:Array<Keyed>, app:ReferenceEditorApp, project:RecipeProject,
      member:Null<String>):Bool {
    final session = app.session;
    final draft = session.recipeDraft;
    if (draft != null && !draft.live(session)) draft.cancel();
    if (member == null || !session.canSaveRecipeAssembly()) return false;
    final source = project.current.source;
    final block = source.document.byId(member);
    if (block == null || !source.binding.isMember(block.kind)) return false;
    function available():Bool return app.session == session && session.mechanical == project
      && project.current.source == source && project.current.memberOf(session.scene.selectedId) == member
      && !app.documents.blocked() && !app.simulation.isActive() && session.canSaveRecipeAssembly();
    if (draft == null || !draft.live(session)) {
      rows.push(new Keyed("edit-component", new Button("Edit component", null, () -> {
        if (available()) session.recipeDraft = new RecipeInspector(project, member);
      }, available())));
      return false;
    }
    final fields = draft.rows();
    if (fields.length > 0) {
      rows.push(new Keyed("component-fields",
        HxonSchemaInspector.render(fields, label: "Component parameters",
        style: new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()},
        enabled: available(), labelWidth: 112.0, scrollable: false)));
    }
    function current():Bool return available() && session.recipeDraft == draft && draft.live(session);
    rows.push(new Keyed("component-apply", new Button("Apply", null, () -> {
      if (!current()) return;
      switch draft.apply() {
        case Rejected(reason): session.rejectEdit(reason);
        case Applied | Unchanged: session.recipeDraft = null;
        case Pending(_):
      }
    }, available() && draft.hasChanges())));
    rows.push(new Keyed("component-cancel", new Button("Cancel", null, () -> {
      if (!current()) return;
      draft.cancel();
      session.recipeDraft = null;
      session.placementError = null;
    }, available())));
    return true;
  }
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
