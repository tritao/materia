package app;

import app.editor.EqualInputs;
import std.Equatable;
import std.Observable;

import haxeon.ui.properties.PropertyDescriptor;


import bimkit.BimDocument;
import haxeon.ui.editing.EditorDocument;
import cadkit.parametric.Definition;
import cadkit.parametric.ElementId;
import cadkit.parametric.InstanceElement;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Insets;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.IconButton;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.scroll.ScrollView;

/** Reusable editor surface combining spatial/type trees with the generic inspector. */
class BimModelEditor implements Observable {
  public final key:String;
  public final model:BimDocument;
  final projectDocument:Null<EditorDocument>;
  final applyEdit:Null<BimProjectEdit>;
  var undoButton:Null<View> = null;
  var redoButton:Null<View> = null;
  public final spatialTree:BimSpatialTree;
  public final typeTree:BimTypeTree;
  public var showingTypes(default, null):Bool;
  private var selectedElementId:Null<String>;
  private var selectedDefinitionId:Null<String>;
  private static inline final COMPACT_WIDTH:Float = 620.0;

  public function new(key:String, model:BimDocument, ?projectDocument:EditorDocument, ?applyEdit:BimProjectEdit) {
    if (key == null || key.length == 0 || model == null) throw "BIM editor requires a stable key and a document";
    this.key = key;
    this.model = model;
    this.projectDocument = projectDocument;
    this.applyEdit = applyEdit;
    spatialTree = new BimSpatialTree(model);
    typeTree = new BimTypeTree(model);
    showingTypes = false;
    selectedElementId = null;
    selectedDefinitionId = null;
    undoButton = new EqualInputs("bim-undo", new BimHistoryInput(this, false), historyButton);
    redoButton = new EqualInputs("bim-redo", new BimHistoryInput(this, true), historyButton);
  }

  public function showSpatialTree():Void {
    showingTypes = false;
    selectedDefinitionId = null;
  }

  public function showTypeTree():Void {
    showingTypes = true;
    selectedElementId = null;
  }

  static function historyButton(input:BimHistoryInput):View {
    var editor = input.editor;
    var redo = input.redo;
    return new IconButton(redo ? IconName.Redo : IconName.Undo, redo ? "Redo BIM" : "Undo BIM", () -> {
      if (editor.projectDocument == null) {
        if (redo) editor.model.redo();
        else editor.model.undo();
      } else {
        if (redo) editor.projectDocument.redo();
        else editor.projectDocument.undo();
      }
    });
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
    var undo = undoButton;
    if (undo == null) undo = undoButton = new EqualInputs("bim-undo", new BimHistoryInput(this, false), historyButton);
    var redo = redoButton;
    if (redo == null) redo = redoButton = new EqualInputs("bim-redo", new BimHistoryInput(this, true), historyButton);
    var toolbar = new Row([
      new Keyed("spatial", modeButton("Spatial", false, context)),
      new Keyed("types",
        modeButton("Types", true, context)),
      new Keyed("undo", undo),
      new Keyed("redo", redo)
    ], toolbarStyle);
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
    var rootStyle = new LayoutStyle();
    rootStyle.width = LayoutAxis.stretch();
    rootStyle.height = LayoutAxis.grow();
    rootStyle.clipHorizontal = true;
    var root = new Column([new Keyed("mode", toolbar), new Keyed("content", content)], rootStyle).build(context);
    return root;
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
    return new PropertyInspector(descriptors,
      style,
      null,
      null,
      null,
      showingTypes ? "BIM Type Properties" : "BIM Object Properties",
      labelWidth: compact ? 84.0 : 108.0,
      scrollable: false);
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
      var instance:InstanceElement = cast element;
      result = result.concat(BimInspectorDescriptors.forInstanceInputs(instance, applyEdit));
    }
    return result;
  }

  private function selectedSpatialKey():Null<String> return selectedElementId == null
    ? null : BimSpatialTree.ElementPrefix + selectedElementId;

  private function selectedTypeKey():Null<String> return selectedDefinitionId != null
    ? BimTypeTree.DefinitionPrefix + selectedDefinitionId
    : selectedElementId == null ? null : BimTypeTree.InstancePrefix + selectedElementId;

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

/** An editor replacement must replace its history callbacks even when its visible key is unchanged. */
private struct BimHistoryInput implements Equatable {
  public final editor:BimModelEditor;
  public final redo:Bool;
  public function new(editor:BimModelEditor, redo:Bool) {
    this.editor = editor;
    this.redo = redo;
  }
  public function equals(other:BimHistoryInput):Bool
    return editor == other.editor && redo == other.redo;
}
