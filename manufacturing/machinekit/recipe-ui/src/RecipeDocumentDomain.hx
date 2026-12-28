package machinekit.recipe.ui;

import machinekit.recipe.ui.RecipeHostSurface.RecipeHostService;
import machinekit.recipe.ui.RecipeHostSurface.RecipeHostServices;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionSurface;
import machinekit.recipe.ui.RecipeHostSurface.RecipeViewportSurface;
import app.core.editor.SceneHierarchyProvider;
import app.core.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.core.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import app.core.hxon.HxonSchemaInspector;
import app.core.project.DocumentSessionSurface;
import app.core.ui.EditorStyles;
import app.core.ui.SceneSurface;
import app.core.ui.ViewportSurface;
import app.core.workbench.DocumentDomain.DocumentDomainHandler;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.text.Text;

/** Mechanical HXON projects use the normal perspective viewport and source-owned placements, contributed by `AssemblyWorkbench`. */
class RecipeDocumentDomain implements DocumentDomainHandler {
  public function new() {}
  public function isActive(session:DocumentSessionSurface):Bool
    return session is RecipeSessionSurface && session.mechanical != null;
  public function syncLayout(workspace:DockWorkspaceModel, session:DocumentSessionSurface,
      designMode:Bool, floatingHierarchy:Bool, hasViewport:Bool):Void {
    if (!isActive(session) || !hasViewport || !designMode) return;
    if (floatingHierarchy && workspace.isOpen("hierarchy")) workspace.close("hierarchy");
    for (panel in ["bim", "sensors", "console", "telemetry"]) {
      if (workspace.isOpen(panel)) workspace.close(panel);
    }
  }
  public function hierarchyProvider(session:DocumentSessionSurface):Null<SceneHierarchyProvider> {
    if (!(session is RecipeSessionSurface)) return null;
    final project = session.mechanical;
    return project == null ? null : RecipeHierarchy(project);
  }
  public function onSelectionChanged(session:DocumentSessionSurface, _key:String):Void {
    // An interference pair stays highlighted only while one of its parts is selected. Runs every frame.
    final highlighted = session.sceneSurface.highlightedObjects;
    if (isActive(session) && highlighted != null && !highlighted.contains(session.sceneSurface.selectedId))
      session.sceneSurface.highlightObjects(null);
  }
  public function allowsGenericObjectEdits(session:DocumentSessionSurface):Bool return !isActive(session);
  public function supportsSimulation():Bool return false;
  public function statusSummary(session:DocumentSessionSurface):Null<String> {
    if (!(session is RecipeSessionSurface)) return null;
    final project = session.mechanical;
    if (project == null) return null;
    return project.current.source.document.roots[0].labels[0] + " · " + session.recipeScene.sceneItems().length
      + (if (session.canSaveAssembly()) " parts · Select a linked part and drag an axis or the yaw ring"
      else if (session.canSaveRecipeAssembly()) " parts · Select a motor plate to place screws"
      else " parts · Read-only");
  }
  public function onDocumentLoaded(session:DocumentSessionSurface, workspace:DockWorkspaceModel,
      viewport:ViewportSurface):Void {
    if (!isActive(session)) return;
    workspace.activate("perspective");
    viewport.fitAll();
  }
  public function attachViewportHandles(session:DocumentSessionSurface, viewport:ViewportSurface,
      scene:SceneSurface):Void {
    _ = scene;
    if (!(session is RecipeSessionSurface) || !(viewport is RecipeViewportSurface)) return;
    final project = session.mechanical;
    if (viewport.parameters == null && project != null
      && (project.current.source.hasLinkedParts() || session.canSaveRecipeAssembly())) {
      viewport.parameters = RecipeHandles(session, project, viewport.previewPlacement);
    }
  }

  public function canSave(session:DocumentSessionSurface):Bool
    return !(session is RecipeSessionSurface) || session.mechanical == null || session.canSaveRecipeAssembly();

  public function canSaveAs(session:DocumentSessionSurface):Bool
    return !(session is RecipeSessionSurface) || session.mechanical == null;

  /** Registers linked-recipe assembly commands (concentric mating, interference checks, joint conversion). */
  public static function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    final editor = host.extensions.get(RecipeHostServices.HOST);
    if (editor == null) return;
    // Retired generated-assembly mate IDs kept disabled until AssemblyWorkbench.descriptor() drops them.
    for (retired in [
      {id: "assembly.mate-planar", label: "Mate faces: Planar"},
      {id: "assembly.mate-parallel", label: "Mate faces: Parallel"},
      {id: "assembly.mate-perpendicular", label: "Mate faces: Perpendicular"}
    ]) {
      commands.register(Command(retired.id, retired.label, () -> {}, null, () -> false));
    }
    function canMateCoaxial():Bool {
      return editor.recipeViewport != null && !host.isDocumentBlocked()
        && editor.recipeSession.activeInsertion() == null && editor.recipeSession.canSaveAssembly();
    }
    commands.register(Command("assembly.mate-coaxial", "Mate faces: Coaxial", () -> {
      final viewport = editor.recipeViewport;
      if (viewport == null || !canMateCoaxial()) return;
      viewport.beginMatePick(MatePickTool(editor.recipeSession));
    }, null, canMateCoaxial));
    commands.register(Command("assembly.check-interference", "Check interference", () -> {
      try host.log(InterferenceResults.summary(editor.recipeSession.checkInterference()))
      catch (error:Exception) host.log("Could not check interference: " + error.message);
      host.invalidateView();
    }, null, () -> editor.recipeSession.canCheckInterference() && !host.isDocumentBlocked()));
    function canConvert():Bool {
      final id = editor.recipeSession.recipeScene.selectedId;
      return id != null && editor.recipeSession.mechanical != null && !host.isDocumentBlocked()
        && (editor.recipeSession.prismaticCandidate(id) != null || editor.recipeSession.revoluteCandidate(id) != null);
    }
    commands.register(Command("assembly.convert-to-joint", "Make the mates a joint", () -> {
      final id = editor.recipeSession.recipeScene.selectedId;
      final project = editor.recipeSession.mechanical;
      if (id == null || project == null || !canConvert()) return;
      final slide = editor.recipeSession.prismaticCandidate(id);
      final mate = slide ?? editor.recipeSession.revoluteCandidate(id);
      if (mate == null) return;
      final base = project.current.source;
      switch slide != null
        ? editor.recipeSession.makePrismatic(base, mate) : editor.recipeSession.makeRevolute(base, mate) {
        case Ok(_):
          editor.recipeSession.placementError = null;
          host.log('Made a ${slide != null ? "prismatic" : "revolute"} joint from mate ${mate.id}');
        case Err(reason):
          editor.recipeSession.rejectMateEdit(mate.id, reason);
          host.log("Could not make a joint: " + reason);
      }
      host.invalidateView();
    }, null, canConvert));
  }

  public static function inspectorView(host:WorkbenchHost, _context:BuildContext):Null<View> {
    final editor = host.extensions.get(RecipeHostServices.HOST);
    final mechanical = editor?.recipeSession?.mechanical;
    return editor == null || mechanical == null ? null : buildMechanicalSection(host, editor, mechanical);
  }

  static function sceneAction(host:WorkbenchHost, commandId:String, label:String, icon:Null<IconName>):CommandButton
    return CommandButton(commandId, host.commands, variant: ButtonVariant.Secondary, displayLabel: label,
      leadingIcon: icon);

  static function buildMechanicalSection(host:WorkbenchHost, editor:RecipeHostService,
      mechanical:RecipeProject):View {
    final session = editor.recipeSession;
    final scene = session.recipeScene;
    final viewport = editor.recipeViewport;
    final tokens = host.themeTokens();
    final style = EditorStyles.inspectorStyle(tokens);
    final groupKey = host.selectedTreeKey() ?? "";
    final group = editor.selectedGroupLabel();
    final selectKey = (key:String) -> editor.selectTreeKey(key);
    final isStale = () -> editor.recipeSession != session || host.isDocumentBlocked();
    final selected = scene.sceneObject(scene.selectedId);
    final title = if (group != null) group else if (selected == null) "Mechanical assembly" else selected.label;
    final info = mechanical.current.lines().length
      + (if (session.canSaveAssembly()) " BOM lines · Linked placements" else if (session.canSaveRecipeAssembly())
      " BOM lines" else " BOM lines · Read-only");
    final rows = [
      Keyed("heading", EditorStyles.sectionHeading(title, tokens)),
      Keyed("recipe-summary", Text(info))
    ];
    final assembly = mechanical.current.assembly;
    if (assembly != null && selected != null) {
      final path = mechanical.current.memberOf(scene.selectedId);
      final part = path == null ? null : assembly.occurrence(path).part;
      if (part != null) {
        rows.push(Keyed("linked-quantity",
          Text('Part #$part · Quantity in assembly: ${assembly.partQuantity(part)}')));
      }
    }
    _ = scene.contentRevision;
    function warning(key:String, message:Null<String>):Void {
      if (message != null) {
        rows.push(Keyed(key, Text(message, null, tokens.danger,
          TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
    }
    warning("refresh-warning", session.assemblyRefreshError);
    warning("placement-warning", session.placementError);
    final insertion = session.activeInsertion();
    final advisory = session.placementReport;
    if (advisory != null) {
      InterferenceResults.appendPreview(rows, session, advisory, insertion,
        tokens.danger);
    }
    if (insertion != null) {
      AssemblyLinkInspector.placement(rows, session, insertion, viewport,
        selectKey, isStale);
      return EditorStyles.scrollingRows(rows, style);
    }
    final member = mechanical.current.memberOf(scene.selectedId);
    if (componentRows(rows, host, editor, mechanical, member)) return EditorStyles.scrollingRows(rows, style);
    if (member != null && session.canSaveAssembly()) {
      MateInspector.appendFreedom(rows, mechanical.current.source, member);
    }
    AssemblyLinkInspector.append(rows, session, mechanical, groupKey, selectKey,
      () -> isStale() || editor.recipeViewport?.activeMatePick() != null || host.selectedTreeKey() != groupKey);
    if (session.canSaveAssembly()) {
      rows.push(Keyed("concentric",
        sceneAction(host, "assembly.mate-coaxial", "Concentric mate", null)));
    }
    for (mate in mechanical.current.source.coaxialMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child))
        MateInspector.appendConcentric(rows, session, mechanical, mate, isStale);
    }
    for (mate in mechanical.current.source.coaxialMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child)) {
        final joint = mechanical.current.source.prismaticJoints().find(other -> other.mate.id == mate.id);
        if (joint != null) MateInspector.appendPrismatic(rows, session, mechanical, joint, isStale);
        else if (session.prismaticCandidate(RecipeScene.objectId(mate.child))?.id == mate.id) {
          rows.push(Keyed("convert-mates-to-joint",
            sceneAction(host, "assembly.convert-to-joint", "Make Prismatic joint", IconName.Plus)));
        } else if (session.canSaveAssembly() && mate.twist == null && mate.offset == null) {
          rows.push(Keyed("prismatic-hint", Text("Set a twist to allow a prismatic joint")));
        }
        final turn = mechanical.current.source.revoluteJoints().find(other -> other.mate.id == mate.id);
        if (turn != null) MateInspector.appendRevolute(rows, session, mechanical, turn, isStale);
        else if (session.revoluteCandidate(RecipeScene.objectId(mate.child))?.id == mate.id) {
          rows.push(Keyed("convert-mates-to-joint",
            sceneAction(host, "assembly.convert-to-joint", "Make Revolute joint", IconName.Plus)));
        }
      }
    }
    for (mate in mechanical.current.source.faceMates()) {
      if (scene.selectedId == RecipeScene.objectId(mate.child))
        MateInspector.append(rows, session, mechanical, mate, isStale, viewport);
    }
    RecipeInspectorSections.appendFasteners(rows, session, mechanical, isStale);
    RecipeInspectorSections.appendPatterns(rows, session, mechanical, groupKey, selectKey,
      isStale, () -> host.invalidateView());
    RecipeInspectorSections.appendRelations(rows, session, mechanical, selectKey, isStale);
    if (session.canCheckInterference()) {
      rows.push(Keyed("interference", sceneAction(host, "assembly.check-interference", "Check interference", null)));
      InterferenceResults.append(rows, session, isStale, tokens.danger);
    }
    rows.push(Keyed("frame", sceneAction(host, "scene.frame-selected", "Frame selection", null)));
    return EditorStyles.scrollingRows(rows, style);
  }

  /** Only a directly authored recipe occurrence owns editable parameters. */
  static function componentRows(rows:Array<Keyed>, host:WorkbenchHost, editor:RecipeHostService,
      project:RecipeProject, member:Null<String>):Bool {
    final session = editor.recipeSession;
    final draft = session.recipeDraft;
    if (draft != null && !draft.live(session)) draft.cancel();
    if (member == null || !session.canSaveRecipeAssembly()) return false;
    final source = project.current.source;
    final block = source.document.byId(member);
    if (block == null || !source.binding.isMember(block.kind)) return false;
    function available():Bool return editor.recipeSession == session && session.mechanical == project
      && project.current.source == source && project.current.memberOf(session.recipeScene.selectedId) == member
      && !host.isDocumentBlocked() && !host.isSimulationActive() && session.canSaveRecipeAssembly();
    if (draft == null || !draft.live(session)) {
      rows.push(Keyed("edit-component", Button("Edit component", null, () -> {
        if (available()) session.recipeDraft = RecipeInspector(project, member);
      }, available())));
      return false;
    }
    final fields = draft.rows();
    if (fields.length > 0) {
      rows.push(Keyed("component-fields",
        HxonSchemaInspector.render(fields, null, {
          label: "Component parameters",
          style: LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()},
          enabled: available(),
          labelWidth: 112.0,
          scrollable: false
        })));
    }
    function current():Bool return available() && session.recipeDraft == draft && draft.live(session);
    rows.push(Keyed("component-apply", Button("Apply", null, () -> {
      if (!current()) return;
      switch draft.apply() {
        case Rejected(reason): session.rejectEdit(reason);
        case Applied | Unchanged: session.recipeDraft = null;
        case Pending(_):
      }
    }, available() && draft.hasChanges())));
    rows.push(Keyed("component-cancel", Button("Cancel", null, () -> {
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
    final groups = Map<String, SceneHierarchyGroup>();
    final children = Map<String, Array<String>>();
    final parents = Map<String, String>();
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
        final owner = block.id ?? throw Exception("Missing linked part ID");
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
        final owner = block.id ?? throw Exception("Missing occurrence owner");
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
        final id = RecipeScene.objectId(block.id ?? throw Exception("Missing member ID"));
        if (!available.exists(id)) continue;
        final family = source.binding.family(block.kind) ?? throw Exception("Missing recipe");
        final type = switch family.contract.family.reference(block) {
          case Ok(reference): reference;
          case Err(reason): throw Exception('Could not read the type of ${block.kind} #${block.id}: $reason');
        };
        final key = "recipe-type:" + type;
        var members = children.get(key);
        if (members == null) {
          final definition = source.document.byId(type) ?? throw Exception("Missing definition");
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
