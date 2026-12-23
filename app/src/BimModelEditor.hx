package app;

import std.Observable;

import haxeon.ui.properties.PropertyDescriptor;


import bimkit.BimDocument;
import cadkit.parametric.Definition;
import cadkit.parametric.ElementId;
import cadkit.parametric.InstanceElement;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;

/** Reusable editor surface combining spatial/type trees with the generic inspector. */
class BimModelEditor implements Observable {
  public final key:String;
  public final model:BimDocument;
  final applyEdit:Null<BimProjectEdit>;
  public final spatialTree:BimSpatialTree;
  public final typeTree:BimTypeTree;
  public var showingTypes(default, null):Bool;
  private var selectedElementId:Null<String>;
  private var selectedDefinitionId:Null<String>;
  private static inline final COMPACT_WIDTH:Float = 620.0;

  /** Edits go through `applyEdit` into the project's history, which the main toolbar undoes and redoes. */
  public function new(key:String, model:BimDocument, ?projectDocument:EditorDocument, ?applyEdit:BimProjectEdit) {
    if (key == null || key.length == 0 || model == null) throw "BIM editor requires a stable key and a document";
    this.key = key;
    this.model = model;
    this.applyEdit = applyEdit;
    spatialTree = new BimSpatialTree(model);
    typeTree = new BimTypeTree(model);
    showingTypes = false;
    selectedElementId = null;
    selectedDefinitionId = null;
  }

  public function showSpatialTree():Void {
    showingTypes = false;
    selectedDefinitionId = null;
  }

  /** The selected element stays selected, and an instance is found again under its type. */
  public function showTypeTree():Void showingTypes = true;

  function goToType(instance:InstanceElement):Void {
    showingTypes = true;
    selectedDefinitionId = instance.definitionId.value;
    selectedElementId = null;
  }

  /** The editor laid out for `width`, its dock pane's width: narrow panes stack the tree above the inspector. */
  public function atWidth(width:Float):View return new BimEditorWidthView(this, width);

  public function build(context:BuildContext, width:Float):ViewRoot {
    var compact = width < COMPACT_WIDTH;
    var toolbarStyle = new LayoutStyle();
    toolbarStyle.width = LayoutAxis.stretch();
    toolbarStyle.wrapMode = LayoutWrapMode.Wrap;
    toolbarStyle.childGap = 4.0;
    toolbarStyle.rowGap = 4.0;
    toolbarStyle.padding = new Insets(6.0, 4.0, 6.0, 4.0);
    var toolbar = new Row([
      new Keyed("spatial", modeButton("Spatial", false, context)),
      new Keyed("types",
        modeButton("Types", true, context))
    ], toolbarStyle);
    var rootStyle = new LayoutStyle();
    rootStyle.width = LayoutAxis.stretch();
    rootStyle.height = LayoutAxis.grow();
    rootStyle.clipHorizontal = true;
    if (spatialTree.rootCount() == 0 && typeTree.rootCount() == 0)
      return new Column([new Keyed("empty", emptyState())], rootStyle).build(context);
    var treeStyle = new LayoutStyle();
    treeStyle.width = compact ? LayoutAxis.stretch() : LayoutAxis.fixed(280.0);
    treeStyle.height = LayoutAxis.grow();
    var tree:TreeView;
    if (showingTypes) {
      var selected = selectedTypeKey();
      tree = new TreeView(typeTree, treeStyle, null, 400, selected, null, nodeKey -> {
        selectedDefinitionId = typeTree.definitionIdForKey(nodeKey);
        var instanceId = typeTree.instanceIdForKey(nodeKey);
        selectedElementId = instanceId;
      });
    } else {
      var selected = selectedSpatialKey();
      tree = new TreeView(spatialTree, treeStyle, null, 400, selected, null, nodeKey -> {
        var selectedId = spatialTree.elementIdForKey(nodeKey);
        selectedElementId = selectedId == null ? null : selectedId.value;
        selectedDefinitionId = null;
      });
    }
    var inspector = buildInspector(compact);
    var inspectorStyle = new LayoutStyle();
    inspectorStyle.width = compact ? LayoutAxis.stretch() : LayoutAxis.grow();
    inspectorStyle.height = compact ? LayoutAxis.fixed(220.0) : LayoutAxis.grow();
    inspectorStyle.padding = new Insets(6.0, 6.0, 6.0, 6.0);
    inspectorStyle.clipHorizontal = true;
    var inspectorScroll = new ScrollView(inspector, inspectorStyle);
    var contentStyle = new LayoutStyle();
    contentStyle.width = LayoutAxis.stretch();
    contentStyle.height = LayoutAxis.grow();
    contentStyle.childGap = 8.0;
    var contentItems:Array<Keyed> = [
      // The two trees are two trees: each keeps its own selection and expansion.
      new Keyed(showingTypes ? "type-tree" : "spatial-tree", tree),
      new Keyed("inspector", inspectorScroll)
    ];
    var content:View = compact ? new Column(contentItems, contentStyle) : new Row(contentItems,
      contentStyle);
    var root = new Column([new Keyed("mode", toolbar), new Keyed("content", content)], rootStyle).build(context);
    return root;
  }

  /** What the panel is for and where buildings come from, while the scene has nothing to list. */
  private function emptyState():View {
    var actionStyle = new LayoutStyle();
    actionStyle.width = LayoutAxis.stretch();
    actionStyle.wrapMode = LayoutWrapMode.Wrap;
    actionStyle.childGap = 6.0;
    actionStyle.rowGap = 6.0;
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.height = LayoutAxis.fit();
    style.childGap = 8.0;
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    var scrollStyle = new LayoutStyle();
    scrollStyle.width = LayoutAxis.stretch();
    scrollStyle.height = LayoutAxis.grow();
    return new ScrollView(new Column([
      new Keyed("title", new Text("This scene has no BIM objects", null, null,
        TextStyleOverride.paragraph(TextWrap.Word))),
      new Keyed("purpose",
        new Text("This panel lists and edits the storeys, walls, openings and types saved in a scene. "
        + "It does not add new ones.", null, null, TextStyleOverride.paragraph(TextWrap.Word))),
      new Keyed("building", new Text("To draw a building, choose Empty, House or Apartment on the Start page, "
        + "or open an .hxd building.", null, null, TextStyleOverride.paragraph(TextWrap.Word))),
      new Keyed("actions", new Row([
        new Keyed("new", new CommandButton("start.show", displayLabel: "Go to Start page")),
        new Keyed("open", new CommandButton("editor.open", displayLabel: "Open building"))
      ], actionStyle))
    ], style), scrollStyle);
  }

  private function modeButton(label:String, types:Bool, context:BuildContext):Button {
    var result = new Button(label, null, () -> {
      if (types) showTypeTree();
      else showSpatialTree();

    }, null, ButtonVariant.Secondary, showingTypes == types);
    return result;
  }

  private function buildInspector(compact:Bool):View {
    var descriptors = inspectorDescriptors();
    if (descriptors.length == 0) return new Text("Select a BIM object or type.",
      null,
      null,
      TextStyleOverride.paragraph(TextWrap.Word));
    var style = new LayoutStyle();
    style.width = LayoutAxis.stretch();
    style.height = LayoutAxis.fit();
    var properties = new PropertyInspector(BimInspectorDescriptors.advancedLast(descriptors),
      style,
      null,
      null,
      null,
      selectedDefinitionId != null ? "BIM Type Properties" : "BIM Object Properties",
      labelWidth: compact ? 84.0 : 108.0,
      scrollable: false);
    var instance = selectedInstance();
    if (instance == null) return properties;
    var linkStyle = new LayoutStyle();
    linkStyle.width = LayoutAxis.stretch();
    linkStyle.wrapMode = LayoutWrapMode.Wrap;
    linkStyle.childGap = 4.0;
    linkStyle.rowGap = 4.0;
    var links = [new Keyed("type", new Button("Go to type", null, () -> goToType(instance)))];
    if (showingTypes) links.push(new Keyed("place", new Button("Show in Spatial", null, () -> showSpatialTree())));
    var columnStyle = new LayoutStyle();
    columnStyle.width = LayoutAxis.stretch();
    columnStyle.height = LayoutAxis.fit();
    columnStyle.childGap = 6.0;
    return new Column([new Keyed("links", new Row(links, linkStyle)), new Keyed("properties", properties)],
      columnStyle);
  }

  private function selectedInstance():Null<InstanceElement> {
    var id = selectedElementId;
    var element = id == null ? null : model.cad.findElement(new ElementId(id));
    return element == null || element.kind != "instance" ? null : cast(element, InstanceElement);
  }

  private function inspectorDescriptors():Array<haxeon.ui.properties.PropertyDescriptor> {
    var result:Array<haxeon.ui.properties.PropertyDescriptor> = [];
    if (selectedDefinitionId != null) {
      var definition = findDefinition(selectedDefinitionId);
      if (definition != null) result = BimInspectorDescriptors.forDefinition(definition, applyEdit);
      return result;
    }
    if (selectedElementId == null) return result;
    var element = model.cad.findElement(new ElementId(selectedElementId));
    if (element == null) return result;
    result = BimInspectorDescriptors.forElement(element, applyEdit);
    if (element.kind == "instance") {
      var instance = cast(element, InstanceElement);
      result = result.concat(BimInspectorDescriptors.forInstanceInputs(instance, applyEdit));
    }
    return result;
  }

  private function selectedSpatialKey():Null<String> return selectedElementId == null
    ? null : BimSpatialTree.ElementPrefix + selectedElementId;

  private function selectedTypeKey():Null<String> return selectedDefinitionId != null
    ? BimTypeTree.DefinitionPrefix + selectedDefinitionId
    : selectedInstance() == null ? null : BimTypeTree.InstancePrefix + selectedElementId;

  private function findDefinition(id:String):Null<Definition> {
    for (definition in model.cad.allDefinitions()) if (definition.id.value == id) return definition;
    return null;
  }
}

private class BimEditorWidthView implements View {
  final editor:BimModelEditor;
  final width:Float;
  public function new(editor:BimModelEditor, width:Float) {
    this.editor = editor;
    this.width = width;
  }
  public function build(context:BuildContext):ViewRoot return editor.build(context, width);
}
