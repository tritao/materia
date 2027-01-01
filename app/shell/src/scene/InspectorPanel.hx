package app.scene;

import app.project.ProjectUiExtension;

import app.EditorApp;
import app.core.editor.ObjectKindAction;
import app.core.ui.EditorStyles;
import app.core.ui.StudioPanel;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.layout.Box;
import app.scene.EditorScene.EditorSceneObject;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyEditor;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import haxeon.ui.widgets.Icon;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;

/** Selected-object inspector dock panel delegating all domain UI to `Workbench` and `ObjectKindProvider`. */
class InspectorPanel {
  /** The inspector state of the object `key`, kept for the four most recently selected objects. */
  public static function inspectorState(app:EditorApp, key:String):PropertyInspectorController {
    final recent = app.recentInspectors;
    for (index in 0...recent.length) {
      if (recent[index].key == key) {
        final found = recent[index];
        if (index > 0) {
          recent.splice(index, 1);
          recent.unshift(found);
        }
        return found.state;
      }
    }
    final made = RecentInspector(key, PropertyInspectorController());
    recent.unshift(made);
    if (recent.length > 4) recent.pop();
    return made.state;
  }

  /** Base padded surface layout shared by domain and workbench inspector views. */
  static function buildGroupSection(app:EditorApp, groupKey:String,
      group:{label:String, path:String, kind:String, count:Int, shown:Int}, style:LayoutStyle):View {
    final editable = !app.documents.blocked();
    final noun = group.kind.toLowerCase();
    final shown = app.treeModel.visibilityState(groupKey).own;
    final visibility = Button(shown ? "Hide " + noun : "Show " + noun, null, () -> {
      if (!app.documents.blocked()) app.treeModel.toggleVisibility(groupKey);
    }, editable);
    final isolate = Button("Isolate " + noun, null, () -> {
      if (!app.documents.blocked()) app.treeModel.isolateSelected();
    }, editable);
    final rows:Array<Keyed> = [
      Keyed("heading", EditorStyles.sectionHeading(group.label, app.appearance.theme.tokens)),
      Keyed("assembly-summary",
        Text(group.kind + " · " + group.count + " part occurrences · " + group.shown + " shown")),
      Keyed("assembly-path", Text(group.path == "" ? "Root assembly" : group.path)),
      Keyed("frame", app.sceneAction("scene.frame-selected", "Frame " + noun, null)),
      Keyed("visibility", visibility),
      Keyed("isolate", isolate)
    ];
    return EditorStyles.scrollingRows(rows, style);
  }

  static function kindActionTile(app:EditorApp, action:ObjectKindAction):View {
    final isPrimary = action.commandId == "scene.apply-sketch";
    final style = StudioPanel.tileStyle();
    if (isPrimary) {
      style.height = LayoutAxis.fixed(28.0);
      style.padding = Insets(6.0, 0.0, 6.0, 0.0);
    }
    return CommandButton(action.commandId, app.commands, style:,
      variant: isPrimary ? ButtonVariant.Primary : ButtonVariant.Secondary,
      displayLabel: action.label, leadingIcon: action.icon,
      classes: isPrimary ? [] : [EditorStyles.ToolTile],
      iconSize: Length.px(14.0), ellipsizeLabel: true);
  }

  static function appendKindCommands(app:EditorApp, selected:EditorSceneObject, rows:Array<Keyed>):Void {
    final kindProvider = app.scene.objectKinds.find(selected.kind);
    if (kindProvider == null) return;
    final ungrouped:Array<ObjectKindAction> = [];
    final grouped = Map<String, Array<Keyed>>();
    final groupOrder:Array<String> = [];
    for (action in kindProvider.commandActions(app.scene, selected.id)) {
      final group = action.group;
      if (group == null) {
        ungrouped.push(action);
      } else {
        var bucket = grouped.get(group);
        if (bucket == null) {
          bucket = [];
          grouped.set(group, bucket);
          groupOrder.push(group);
        }
        bucket.push(Keyed(action.key, app.sceneAction(action.commandId, action.label, action.icon)));
      }
    }
    if (ungrouped.length == 1) {
      final action = ungrouped[0];
      rows.push(Keyed(action.key, app.sceneAction(action.commandId, action.label, action.icon)));
    } else if (ungrouped.length > 1) {
      final tiles:Array<Keyed> = [for (action in ungrouped) Keyed(action.key, kindActionTile(app, action))];
      rows.push(Keyed("kind-actions", StudioPanel.toolGrid("kind-actions", tiles, 2)));
    }
    for (group in groupOrder) {
      final bucket = grouped.get(group);
      if (bucket == null || bucket.length == 0) continue;
      final rowStyle = EditorStyles.actionRowStyle();
      rowStyle.childGap = 6.0;
      rowStyle.rowGap = 6.0;
      rows.push(Keyed(group, Row(bucket, rowStyle)));
    }
  }

  static function buildSelectedObjectSection(app:EditorApp, selected:EditorSceneObject, context:BuildContext,
      style:LayoutStyle):View {
    final scene = app.scene;
    final session = app.session;
    final playback = app.playback;
    final feature = scene.selectedFeatureKey;
    final modelKey = session.generation + ":" + selected.id.byteLength() + ":" + selected.id + ":"
      + (feature == null ? "-1:" : feature.byteLength() + ":" + feature);
    // The rows edit the selected object: they are made again only when the selection changes, so an equal
    // description keeps the inspector's body.
    var properties = app.sceneProperties;
    if (properties == null || app.inspectorSelectionRevision != scene.selectionRevision
      || app.scenePropertiesKey != modelKey) {
      properties = scene.properties();
      app.sceneProperties = properties;
      app.scenePropertiesKey = modelKey;
      app.inspectorSelectionRevision = scene.selectionRevision;
    }
    final propertyStyle = style;
    propertyStyle.height = LayoutAxis.fit();
    final ownership = session.scriptOwnership;
    final inspectorState = inspectorState(app, modelKey);
    final inspector = PropertyInspector(properties, propertyStyle, null, null, inspectorState,
      "Selected object inspector",
      enabled: ownership == null && !playback.isActive() && !playback.isPreviewOpen()
      && !(app.perspectiveViewport != null && app.perspectiveViewport.dragging()),
      labelWidth: PropertyEditor.AutoLabelWidth,
      scrollable: false);
    app.sceneInspector = inspector;
    final rows:Array<Keyed> = [Keyed("heading", ObservableInspectorHeading(app, selected))];
    if (playback.isActive()) {
      rows.push(Keyed("simulation-hint",
        HierarchyPanel.simulationLockHint(app, context)));
    }
    final assembly = session.projectAssemblyDefinition;
    final instanceId = session.assemblyOccurrenceId(selected.id);
    if (assembly != null && instanceId != null) {
      final jointLines:Array<String> = [];
      for (joint in assembly.joints) {
        if (joint.parent == instanceId || joint.child == instanceId) {
          jointLines.push(joint.id
            + " · " + joint.type + " · " + joint.parentConnector + " → " + joint.childConnector);
        }
      }
      if (jointLines.length > 0) rows.push(Keyed("assembly-joints", EditorStyles.textLines(jointLines)));
    }
    for (row in session.workbenches().collectInspectorSelectedObjectRows(app, selected)) rows.push(row);
    appendKindCommands(app, selected, rows);
    if (ownership != null) {
      rows.push(Keyed("origin",
        EditorStyles.textLines(["Script-owned"].concat(ownership.propertyOrigins(selected.id,
        ["position", "dimensions", "mass", "collisionEnabled", "dynamicBody", "visible"])))));
      rows.push(Keyed("revert", Button("Revert object overrides", null, () -> {
        if (ownership.revertTarget(selected.id)) app.refreshScriptMaterialization("Object overrides reverted");
      })));
    }
    // Each selected object has its own mount and keeps its state (`inspectorState`) when the selection moves away and back.
    rows.push(Keyed("properties:" + modelKey, inspector));
    _ = addProjectSections(app, rows);
    return EditorStyles.scrollingRows(rows, style, inspectorState.scroll);
  }

  /** Retained by the observable fields read by the inspector and workbench panels. */
  public static function build(app:EditorApp, context:BuildContext):View {
    _ = app.perspectiveViewport;
    final workbenchView = app.session.workbenches().findInspectorView(app, context);
    if (workbenchView != null) return workbenchView;
    final style = EditorStyles.inspectorStyle(app.appearance.theme.tokens);
    final groupKey = app.treeModel.selectionKey();
    final group = app.treeModel.groupInfo(groupKey);
    if (group != null) return buildGroupSection(app, groupKey, group, style);
    final selected = app.scene.object(app.scene.selectedId);
    if (selected == null) {
      final tokens = app.appearance.theme.tokens;
      final emptyRows:Array<Keyed> = [Keyed("heading",
        EditorStyles.sectionHeading("INSPECTOR", tokens))];
      // The hint is for an Inspector with nothing else to show.
      if (!addProjectSections(app, emptyRows)) {
        final emptyScene = app.scene.objects.length == 0;
        final cardStyle = LayoutStyle {
          width = LayoutAxis.grow(),
          padding = Insets(12.0, 12.0, 12.0, 12.0),
          childGap = 8.0,
          background = tokens.surfaceSunken,
          radius = CornerRadii.all(8.0)
        };
        final titleRow = Row([
          Keyed("icon", Icon(IconName.Inspect, Length.px(15.0), tokens.textSecondary)),
          Keyed("text", Text("Select an object to edit its properties.", LayoutStyle {width = LayoutAxis.grow()}))
        ], LayoutStyle {
          width = LayoutAxis.grow(),
          childGap = 8.0,
          childAlignY = LayoutAlignmentY.Center
        });
        final cardItems:Array<Keyed> = [
          Keyed("hint", titleRow),
          Keyed("detail", Text(emptyScene
            ? "Add a shape from the Scene panel or open an example project to get started."
            : "Click an object in the 3D viewport or Scene tree to inspect its parameters.",
            LayoutStyle {width = LayoutAxis.grow()}, tokens.textSecondary, TextStyleOverride.text(Length.px(12.0))))
        ];
        if (emptyScene && !app.documents.blocked() && !app.playback.isActive()) {
          final actionsStyle = EditorStyles.actionRowStyle();
          actionsStyle.childGap = 6.0;
          actionsStyle.rowGap = 6.0;
          cardItems.push(Keyed("quick-actions", Row([Keyed("open-examples", Button("Open examples", null, () -> {
            _ = app.commands.execute("workspace.show.start");
            app.invalidateView();
          }, true, ButtonVariant.Secondary, leadingIcon: IconName.FolderOpen)),
            Keyed("command-palette", Button("Command palette", null, () -> {
            _ = app.commands.execute("editor.command-palette");
            app.invalidateView();
          }, true, ButtonVariant.Secondary, leadingIcon: IconName.Search))], actionsStyle)));
        }
        emptyRows.push(Keyed("empty-card", Column(cardItems, cardStyle)));
      }
      return EditorStyles.scrollingRows(emptyRows, style);
    }
    return buildSelectedObjectSection(app, selected, context, style);
  }

  /** Adds the project's own panel and workbench footer sections, each below a divider. */
  static function addProjectSections(app:EditorApp, rows:Array<Keyed>):Bool {
    var added = false;
    final projectPanel = ProjectUiExtension.panelFor(app);
    if (projectPanel != null) {
      rows.push(Keyed("project-ui-divider", sectionDivider(app)));
      rows.push(Keyed("project-ui", projectPanel));
      added = true;
    }
    for (section in app.session.workbenches().collectInspectorFooterSections(app)) {
      rows.push(Keyed(section.key + "-divider", sectionDivider(app)));
      rows.push(Keyed(section.key, section.view));
      added = true;
    }
    return added;
  }

  /** A line with room above and below it, between two sections of the Inspector. */
  static function sectionDivider(app:EditorApp):View {
    final style = LayoutStyle {width = LayoutAxis.grow(), padding = Insets(0.0, 12.0, 0.0, 12.0)};
    return Column([
      Keyed("line",
        Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), app.appearance.theme.tokens.border))
    ], style);
  }
}

/** Rebuilds only the title when the selected object's label changes. */
private struct ObservableInspectorHeading implements View {

  public function new(final app:EditorApp, final selected:EditorSceneObject) {}

  public function build(context:BuildContext):ViewRoot {
    final id = context.id("heading-root");
    return Column([
      Keyed("text", EditorStyles.sectionHeading(selected.label, app.appearance.theme.tokens))
    ]).buildWithId(context, id);
  }
}

/** One recently selected object's inspector state (`EditorApp.recentInspectors`). */
class RecentInspector {
  public function new(public final key:String, public final state:PropertyInspectorController) {}
}
