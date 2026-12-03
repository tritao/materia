package app;

import haxeon.ui.core.RootInputs;
import Observable;
import Equatable;
import haxeon.ui.component.EqualChild;

import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.controls.Select;


import bimkit.BimDocument;
import haxeon.ui.editing.EditorDocument;
import cadkit.parametric.Definition;
import cadkit.parametric.ElementId;
import cadkit.parametric.InstanceElement;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Insets;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.IconButton;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.KeyedView;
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
  final undoButton:View;
  final redoButton:View;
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
    undoButton = new EqualChild("bim-undo", new BimHistoryInput(this, false), historyButton);
    redoButton = new EqualChild("bim-redo", new BimHistoryInput(this, true), historyButton);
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

  public function showTypeTree():Void {
    showingTypes = true;
    selectedElementId = null;
  }

  static function historyButton(input:BimHistoryInput, context:BuildContext):View {
    var editor = input.editor;
    var redo = input.redo;
    return new IconButton(editor.key + (redo ? ":redo" : ":undo"),
      redo ? IconName.Redo : IconName.Undo, redo ? "Redo BIM" : "Undo BIM", function() {
        if (editor.projectDocument == null) {
          if (redo) editor.model.redo(); else editor.model.undo();
        } else {
          if (redo) editor.projectDocument.redo(); else editor.projectDocument.undo();
        }
      });
  }

  /** The editor laid out for `width`, its dock pane's width: narrow panes stack the tree above the inspector. */
  public function atWidth(width:Float):View return new BimEditorWidthView(this, width);

  public function build(context:BuildContext, width:Float):RenderNode {
    var compact = width < COMPACT_WIDTH;
    var toolbarStyle = new LayoutStyle();
    toolbarStyle.width = LayoutAxis.grow();
    toolbarStyle.childGap = 4.0;
    toolbarStyle.padding = new Insets(6.0, 4.0, 6.0, 4.0);
    var toolbar = new Row(key + ":tree-mode",
      [new KeyedView("spatial", modeButton("Spatial", false, context)), new KeyedView(
        "types",
        modeButton("Types", true, context)
      ), new KeyedView("undo", undoButton), new KeyedView("redo", redoButton)], toolbarStyle);
    var treeStyle = new LayoutStyle();
    treeStyle.width = compact ? LayoutAxis.grow() : LayoutAxis.fixed(280.0);
    treeStyle.height = LayoutAxis.grow();
    var tree:TreeView;
    if (showingTypes) {
      var selected = selectedTypeKey();
      tree = new TreeView(key + ":type-tree", typeTree, treeStyle, null, 400, selected, null, function(nodeKey) {
        selectedDefinitionId = typeTree.definitionIdForKey(nodeKey);
        var instanceId = typeTree.instanceIdForKey(nodeKey);
        selectedElementId = instanceId;

      }
      );
    } else {
      var selected = selectedSpatialKey();
      tree = new TreeView(key + ":spatial-tree", spatialTree, treeStyle, null, 400, selected, null, function(nodeKey) {
        var selectedId = spatialTree.elementIdForKey(nodeKey);
        selectedElementId = selectedId == null ? null : selectedId.value;
        selectedDefinitionId = null;

      }
      );
    }
    tree.selectionProvider = showingTypes ? selectedTypeKey : selectedSpatialKey;
    var inspector = buildInspector();
    var inspectorStyle = new LayoutStyle();
    inspectorStyle.width = LayoutAxis.grow();
    inspectorStyle.height = compact ? LayoutAxis.fixed(220.0) : LayoutAxis.grow();
    inspectorStyle.padding = new Insets(6.0, 6.0, 6.0, 6.0);
    inspectorStyle.clipHorizontal = true;
    var inspectorScroll = new ScrollView(key + ":inspector-scroll", inspector, inspectorStyle);
    var contentStyle = new LayoutStyle();
    contentStyle.width = LayoutAxis.grow();
    contentStyle.height = LayoutAxis.grow();
    contentStyle.childGap = 8.0;
    var contentItems:Array<KeyedView> = [new KeyedView("tree", tree), new KeyedView("inspector", inspectorScroll)];
    var content:View = compact ? new Column(key + ":content", contentItems, contentStyle) : new Row(
      key + ":content",
      contentItems,
      contentStyle
    );
    var rootStyle = new LayoutStyle();
    rootStyle.width = LayoutAxis.grow();
    rootStyle.height = LayoutAxis.grow();
    rootStyle.clipHorizontal = true;
    var root = new Column(key,
      [new KeyedView("mode", toolbar), new KeyedView("content", content)], rootStyle).build(context);
    return root;
  }

  private function modeButton(label:String, types:Bool, context:BuildContext):Button {
    var result = new Button(label, null, function() {
      if (types) showTypeTree();
      else showSpatialTree();

    }, key + ":mode:" + label.toLowerCase(), null, ButtonVariant.Secondary
    , showingTypes == types);
    return result;
  }

  private function buildInspector():View {
    var descriptors = inspectorDescriptors();
    if (descriptors.length == 0) return new Text(
      "Select a BIM object or type.",
      null,
      null,
      TextStyleOverride.paragraph(TextWrap.Word)
    );
    return new PropertyInspector(
      key + ":inspector",
      descriptors,
      null,
      null,
      null,
      null,
      showingTypes ? "BIM Type Properties" : "BIM Object Properties"
    );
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

  private function selectedSpatialKey():Null<String> return selectedElementId == null ? null : BimSpatialTree.ElementPrefix + selectedElementId;

  private function selectedTypeKey():Null<String> return selectedDefinitionId != null ? BimTypeTree.DefinitionPrefix + selectedDefinitionId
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
  public function build(context:BuildContext, ?inputs:RootInputs):RenderNode return editor.build(context, width);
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
