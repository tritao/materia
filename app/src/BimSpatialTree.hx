package app;

import bimkit.BimDocument;
import bimkit.BimSchema;
import cadkit.parametric.Element;
import cadkit.parametric.ElementId;
import cadkit.parametric.TypedProperty;
import haxeon.ui.core.View;
import haxeon.ui.widgets.collections.TreeView.TreeRootMetadata;
import haxeon.ui.widgets.collections.TreeView.TreeViewModel;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/** Editor tree projection over BIM aggregate, containment, and host relationships. */
class BimSpatialTree implements TreeViewModel {
  public static inline var ElementPrefix:String = "bim:element:";

  public final model:BimDocument;

  public function new(model:BimDocument) {
    if (model == null) throw "BIM spatial tree needs a document";
    this.model = model;
  }

  public function rootCount():Int return projects().length;

  public function rootRange(start:Int, count:Int):Array<TreeRootMetadata> {
    var result:Array<TreeRootMetadata> = [];
    var values = projects();
    var first = start < 0 ? 0 : start;
    var last = Math.min(values.length, first + count).toInt();
    for (index in first...last) result.push(new TreeRootMetadata(key(values[index].id), true));
    return result;
  }

  public function childCount(parentKey:String):Int return children(parentKey).length;

  public function childKeyAt(parentKey:String, index:Int):String {
    var values = children(parentKey);
    if (index < 0 || index >= values.length) throw "BIM spatial tree child index is out of range";
    return key(values[index].id);
  }

  public function initiallyExpanded(nodeKey:String):Bool {
    var element = elementForKey(nodeKey);
    if (element == null) return false;
    var classification = bimClass(element);
    if (classification == BimSchema.Project || classification == BimSchema.Site
      || classification == BimSchema.Building || classification == BimSchema.Storey) return true;
    return classification == BimSchema.Wall && model.openingsForWall(element.id).length > 0;
  }

  public function estimatedExtent():Float return 26.0;

  public function extentIsUniform():Bool return true;

  public function extentAt(_key:String):Float return 26.0;

  public function buildItem(nodeKey:String):View {
    var element = elementForKey(nodeKey);
    if (element == null) return label(nodeKey, nodeKey);
    var classification = bimClass(element);
    var value = element.name + (classification == "" ? "" : "  ·  " + classification);
    return label(nodeKey, value);
  }

  public function accessibleLabel(nodeKey:String):Null<String> {
    var element = elementForKey(nodeKey);
    return element == null ? null : element.name;
  }

  private function label(key:String, value:String):View {
    var text = new MiddleEllipsisText(value, false);
    var tooltip = new Tooltip(text, new Text(value), fillAnchor: true, onlyWhenTruncated: true);
    return tooltip;
  }

  public function elementIdForKey(nodeKey:String):Null<ElementId> {
    if (nodeKey == null || !nodeKey.startsWith(ElementPrefix)) return null;
    return new ElementId(nodeKey.substr(ElementPrefix.length));
  }

  private function projects():Array<Element> {
    var result:Array<Element> = [];
    for (element in model.cad.allElements()) if (bimClass(element) == BimSchema.Project) result.push(element);
    result.sort((a, b) -> std.Comparison.compare(a.id.value, b.id.value));
    return result;
  }

  private function children(parentKey:String):Array<Element> {
    var parent = elementForKey(parentKey);
    if (parent == null) return [];
    var classification = bimClass(parent);
    if (classification == BimSchema.Project || classification == BimSchema.Site
      || classification == BimSchema.Building) return model.aggregateChildren(parent.id);
    if (classification == BimSchema.Storey) {
      var result:Array<Element> = [];
      for (element in model.containedElements(parent.id)) if (!isHostedOpening(element)) result.push(element);
      return result;
    }
    if (classification == BimSchema.Wall) {
      var result:Array<Element> = [];
      for (opening in model.openingsForWall(parent.id)) result.push(model.cad.element(opening.openingId));
      return result;
    }
    return [];
  }

  private function isHostedOpening(element:Element):Bool {
    var classification = bimClass(element);
    if (classification != BimSchema.Window && classification != BimSchema.Door) return false;
    for (relationship in model.allRelationships()) if (relationship.openingId.value == element.id.value) return true;
    return false;
  }

  private function elementForKey(nodeKey:String):Null<Element> {
    var id = elementIdForKey(nodeKey);
    return id == null ? null : model.cad.findElement(id);
  }

  private function bimClass(element:Element):String {
    var property = element.property("bim.class");
    if (property == null
      || property.type != TypedProperty.TypeToken || property.tokenDomain != BimSchema.ElementClass) return "";
    return cast(property.value, String);
  }

  private function key(id:ElementId):String return ElementPrefix + id.value;

}
