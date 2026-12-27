package app.editor;

import app.Main.ReferenceEditorApp;
import app.editor.chrome.StyledBox;
import app.ui.EditorScene.EditorSceneObject;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;

/** Selected-object inspector dock panel delegating all domain UI to `EditorDomain`, `Workbench`, and `ObjectKindProvider`. */
class InspectorPanel {
  /** Base padded surface layout shared by domain and workbench inspector views. */
  internal static function contentStyle(app:ReferenceEditorApp):LayoutStyle {
    final style = ReferenceEditorApp.fillStyle();
    style.padding = new Insets(10.0, 10.0, 10.0, 10.0);
    style.background = app.appearance.theme.tokens.surface;
    return style;
  }

  static function buildGroupSection(app:ReferenceEditorApp, groupKey:String,
      group:{label:String, path:String, kind:String, count:Int, shown:Int}, style:LayoutStyle):View {
    final editable = !app.documents.blocked();
    final noun = group.kind.toLowerCase();
    final shown = app.treeModel.visibilityState(groupKey).own;
    final visibility = new Button(shown ? "Hide " + noun : "Show " + noun, null, () -> {
      if (!app.documents.blocked()) app.treeModel.toggleVisibility(groupKey);
    }, editable);
    final isolate = new Button("Isolate " + noun, null, () -> {
      if (!app.documents.blocked()) app.treeModel.isolateSelected();
    }, editable);
    final rows:Array<Keyed> = [
      new Keyed("heading", app.sectionHeading(group.label)),
      new Keyed("assembly-summary",
        new Text(group.kind + " · " + group.count + " part occurrences · " + group.shown + " shown")),
      new Keyed("assembly-path", new Text(group.path == "" ? "Root assembly" : group.path)),
      new Keyed("frame", app.sceneAction("scene.frame-selected", "Frame " + noun, null)),
      new Keyed("visibility", visibility),
      new Keyed("isolate", isolate)
    ];
    return scrollingRows(rows, style);
  }

  static function appendKindCommands(app:ReferenceEditorApp, selected:EditorSceneObject, rows:Array<Keyed>):Void {
    final kindProvider = ObjectKindRegistry.find(selected.kind);
    if (kindProvider == null) return;
    final grouped = new Map<String, Array<Keyed>>();
    final groupOrder:Array<String> = [];
    for (action in kindProvider.commandActions(app.scene, selected.id)) {
      final button = new Keyed(action.key, app.sceneAction(action.commandId, action.label, action.icon));
      final group = action.group;
      if (group == null) {
        rows.push(button);
      } else {
        var bucket = grouped.get(group);
        if (bucket == null) {
          bucket = [];
          grouped.set(group, bucket);
          groupOrder.push(group);
        }
        bucket.push(button);
      }
    }
    for (group in groupOrder) {
      final bucket = grouped.get(group);
      if (bucket == null || bucket.length == 0) continue;
      final rowStyle = ReferenceEditorApp.actionRowStyle();
      rowStyle.childGap = 6.0;
      rowStyle.rowGap = 6.0;
      rows.push(new Keyed(group, new Row(bucket, rowStyle)));
    }
  }

  static function buildSelectedObjectSection(app:ReferenceEditorApp, selected:EditorSceneObject, context:BuildContext,
      style:LayoutStyle):View {
    final scene = app.scene;
    final session = app.session;
    final simulation = app.simulation;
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
    final widthClass = app.viewportWidth < 760.0 ? 0 : app.viewportWidth < 1180.0 ? 1 : 2;
    final ownership = session.scriptOwnership;
    final inspectorState = app.inspectorState(modelKey);
    final inspector = new PropertyInspector(properties, propertyStyle, null, null, inspectorState,
      "Selected object inspector",
      enabled: ownership == null && !simulation.isActive() && app.kinematicPreview == null
      && !(app.perspectiveViewport != null && app.perspectiveViewport.dragging()),
      labelWidth: widthClass == 0 ? 56.0 : widthClass == 1 ? 76.0 : 108.0,
      scrollable: false);
    app.sceneInspector = inspector;
    final rows:Array<Keyed> = [new Keyed("heading", new ObservableInspectorHeading(app, selected))];
    if (simulation.isActive()) {
      rows.push(new Keyed("simulation-hint",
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
      if (jointLines.length > 0) rows.push(new Keyed("assembly-joints", ReferenceEditorApp.textLines(jointLines)));
    }
    if (instanceId != null) {
      // When the part's mates leave it one turn or slide, offer the joint they amount to.
      final mateJoint = session.assemblyMateJoint(selected.id);
      final mateJointType = mateJoint?.type;
      if (session.assemblyPartStillFree(selected.id)) {
        rows.push(new Keyed("mate-freedom",
          new Text("Still free to move under its mates", null, app.appearance.theme.tokens.textSecondary,
          TextStyleOverride.text(Length.px(12.0)))));
      }
      if (mateJointType != null) {
        rows.push(new Keyed("convert-mates-to-joint",
          app.sceneAction("assembly.convert-to-joint", "Make " + mateJointType + " joint", IconName.Plus)));
      }
    }
    for (row in session.workbenches().collectInspectorSelectedObjectRows(app, selected)) rows.push(row);
    appendKindCommands(app, selected, rows);
    if (ownership != null) {
      rows.push(new Keyed("origin",
        ReferenceEditorApp.textLines(["Script-owned"].concat(ownership.propertyOrigins(selected.id,
        ["position", "dimensions", "mass", "collisionEnabled", "dynamicBody", "visible"])))));
      rows.push(new Keyed("revert", new Button("Revert object overrides", null, () -> {
        if (ownership.revertTarget(selected.id)) app.refreshScriptMaterialization("Object overrides reverted");
      })));
    }
    // Each selected object has its own mount and keeps its state (`inspectorState`) when the selection moves away and back.
    rows.push(new Keyed("properties:" + modelKey, inspector));
    _ = addProjectSections(app, rows);
    return scrollingRows(rows, style, inspectorState.scroll);
  }

  /** Retained by the observable fields read by the inspector, domain, and workbench panels. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    _ = app.perspectiveViewport;
    for (domain in app.domains) {
      final view = domain.inspectorView(app, context);
      if (view != null) return view;
    }
    final workbenchView = app.session.workbenches().findInspectorView(app, context);
    if (workbenchView != null) return workbenchView;
    final style = contentStyle(app);
    final groupKey = app.treeModel.selectionKey();
    final group = app.treeModel.groupInfo(groupKey);
    if (group != null) return buildGroupSection(app, groupKey, group, style);
    final selected = app.scene.object(app.scene.selectedId);
    if (selected == null) {
      final emptyRows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("INSPECTOR"))];
      // The hint is for an Inspector with nothing else to show.
      if (!addProjectSections(app, emptyRows))
        emptyRows.push(new Keyed("hint", new Text("Select an object to edit its properties.")));
      return scrollingRows(emptyRows, style);
    }
    return buildSelectedObjectSection(app, selected, context, style);
  }

  /** Adds the project's own panel and workbench footer sections, each below a divider. */
  static function addProjectSections(app:ReferenceEditorApp, rows:Array<Keyed>):Bool {
    var added = false;
    final projectPanel = app.projectUiPanel();
    if (projectPanel != null) {
      rows.push(new Keyed("project-ui-divider", sectionDivider(app)));
      rows.push(new Keyed("project-ui", projectPanel));
      added = true;
    }
    for (section in app.session.workbenches().collectInspectorFooterSections(app)) {
      rows.push(new Keyed(section.key + "-divider", sectionDivider(app)));
      rows.push(new Keyed(section.key, section.view));
      added = true;
    }
    return added;
  }

  /** A line with room above and below it, between two sections of the Inspector. */
  static function sectionDivider(app:ReferenceEditorApp):View {
    final style = new LayoutStyle {width = LayoutAxis.grow(), padding = new Insets(0.0, 12.0, 0.0, 12.0)};
    return new Column([
      new Keyed("line",
        new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), app.appearance.theme.tokens.border))
    ], style);
  }

  /** Metadata and property editors share one scroll document, so wrapping can grow naturally. */
  internal static function scrollingRows(rows:Array<Keyed>, style:LayoutStyle,
      ?controller:ScrollController):View {
    final contentStyle = style;
    contentStyle.height = LayoutAxis.fit();
    final viewportStyle = style;
    viewportStyle.padding = new Insets(0, 0, 0, 0);
    viewportStyle.childGap = 0;
    return new ScrollView(new Column(rows, contentStyle),
      viewportStyle, ScrollAxis.Vertical, controller);
  }
}

/** Rebuilds only the title when the selected object's label changes. */
private struct ObservableInspectorHeading implements View {
  final app:ReferenceEditorApp;
  final selected:EditorSceneObject;

  public function new(app:ReferenceEditorApp, selected:EditorSceneObject) {
    this.app = app;
    this.selected = selected;
  }

  public function build(context:BuildContext):ViewRoot {
    final id = context.id("heading-root");
    return new Column([
      new Keyed("text", app.sectionHeading(selected.label))
    ]).buildWithId(context, id);
  }
}
