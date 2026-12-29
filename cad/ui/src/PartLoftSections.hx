package materia.cad.ui;

import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.LoftFeature;
import materia.cad.ui.PartSolidDraft.SolidOption;
import std.json.Json;

/** Ordered, distinct profile IDs. Unchanged sections retain authored labels and expressions. */
class PartLoftSections implements std.Observable {
  public final editable:Bool;
  public final values:Array<String> = [];
  final original:Array<String>;

  public function new(doc:DocumentHxon, id:String, loft:Null<LoftFeature>, public final options:Array<SolidOption>,
      reference:(Feature) -> String) {
    if (options.length < 2) throw Exception("Choose at least two sections");
    final field = doc.blockById(id)?.field("sections");
    editable = field == null || switch field.expression {
      case Items(items): items.find(item -> !item.match(Text(_))) == null;
      default: false;
    };
    if (loft == null) {
      for (option in options.slice(0, 2)) values.push(option.value);
    } else {
      for (section in loft.dependencyFeatures()) values.push(reference(section));
    }
    original = loft == null ? [] : values.copy();
  }

  public function choose(index:Int, value:String):Void {
    if (!editable || index < 0 || index >= values.length || options.find(item -> item.value == value) == null) return;
    final other = values.indexOf(value);
    if (other >= 0) values[other] = values[index];
    values[index] = value;
  }

  public function add():Void {
    if (!editable) return;
    final unused = options.find(option -> !values.contains(option.value));
    if (unused != null) values.push(unused.value);
  }

  public function remove(index:Int):Void {
    if (editable && values.length > 2 && index >= 0 && index < values.length) values.splice(index, 1);
  }

  public function change():Null<String> {
    if (values.length == original.length) {
      var same = true;
      for (i => value in values) {
        if (value != original[i]) same = false;
      }
      if (same) return null;
    }
    return "[" + [for (value in values) Json.print(Text(value))].join(", ") + "]";
  }
}
