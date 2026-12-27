package app.cad;

import cadkit.parametric.DocumentHxon;
import cadkit.parametric.ParameterKind;
import cadkit.sketch.edit.DimensionInput;

/** Face-local coordinates and lengths use canonical mm. Bare lengths follow the document unit. */
class PartHoleDraft implements std.Observable implements app.cad.PartFeatureDraft.PartFeatureInput {
  public final id:String;
  public final kind:String = "hole";
  public var style:String;
  public var mode:String;
  public final fields:Array<HoleInput>;
  public final styleEditable:Bool;
  public final modeEditable:Bool;
  final originalStyle:String;
  final originalMode:String;
  final create:Null<(String) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, id:String, ?create:(String) -> Result<String, String>, x:Float = 0,
      y:Float = 0) {
    final doc = session.partDocument ?? throw new Exception("Missing part");
    final tool = create == null ? doc.holeByBlockId(id) : null;
    if (create == null && tool == null) throw new Exception("Give the hole a persistent ID first");
    final block = doc.blockById(id);
    final mm = doc.document.metresPerUnit * 1000;
    this.id = id;
    this.create = create;
    originalStyle = tool?.style ?? "plain";
    originalMode = tool?.mode ?? "through-all";
    mode = originalMode;
    style = originalStyle;
    final styleField = block?.field("style");
    final modeField = block?.field("mode");
    styleEditable = styleField == null || styleField.expression.match(Text(_));
    modeEditable = modeField == null || modeField.expression.match(Text(_));
    function field(key:String, label:String, value:Float):HoleInput {
      final editable = block?.field(key) == null || session.inspectorRow(id, key)?.isEditableLiteral == true;
      return new HoleInput(key, label, value, editable);
    }
    fields = [
      field("x", "X", tool == null ? x : tool.x.value * mm),
      field("y", "Y", tool == null ? y : tool.y.value * mm),
      field("diameter", "Diameter", tool == null ? 5 : tool.diameter.value * mm),
      field("depth", "Depth",
        tool == null || (tool.mode != "blind" && block?.field("depth") == null) ? 5 : tool.depth.value * mm),
      field("recess_diameter", "Recess Ø", (tool == null
        || (tool.style == "plain" && block?.field("recess_diameter") == null)) ? 9 : tool.recessDiameter.value * mm),
      field("recess_depth", "Recess depth", (tool == null
        || (tool.style != "counterbore" && block?.field("recess_depth") == null)) ? 2 : tool.recessDepth.value * mm),
      field("included_angle", "Angle", tool == null ? 90 : tool.includedAngle.value * 180 / Math.PI)
    ];
  }

  public function visible(key:String):Bool return switch key {
    case "depth": mode == "blind";
    case "recess_diameter": style != "plain";
    case "recess_depth": style == "counterbore";
    case "included_angle": style == "countersink";
    default: true;
  };

  public function candidate(doc:DocumentHxon):Result<String, String> {
    if (style != "plain" && style != "counterbore" && style != "countersink") return Err("Unknown hole style");
    if (mode != "blind" && mode != "through-all") return Err("Unknown hole depth mode");
    if ((!styleEditable && style != originalStyle) || (!modeEditable && mode != originalMode))
      return Err("Edit the driving expression in HXON");
    final insert = create;
    var next = doc.hxon;
    final values = ['style = "$style"', 'mode = "$mode"'];
    if (insert == null) {
      if (mode != originalMode) next = try next.setField(id, "mode", '"$mode"');
      if (style != originalStyle) next = try next.setField(id, "style", '"$style"');
    }
    for (field in fields) {
      final key = field.key;
      if (!visible(key) || !field.editable) continue;
      // Untouched defaults stay implicit unless changing style activates a new dimension.
      if (insert == null && field.text == field.original) {
        final introduced = switch key {
          case "depth": originalMode != "blind";
          case "recess_diameter": originalStyle == "plain";
          case "recess_depth": originalStyle != "counterbore";
          default: false;
        };
        if (!introduced || doc.blockById(id)?.field(key) != null) continue;
      }
      final angle = key == "included_angle";
      final input = DimensionInput.parse(field.text, angle ? ParameterKind.Angle : ParameterKind.Length,
        doc.part.length_unit);
      if (!input.ok || input.name != null
        || !Math.isFinite(input.canonical)) {
        return Err("Enter a valid " + field.label);
      }
      if (key != "x" && key != "y" && input.canonical <= 0) return Err(field.label + " must be positive");
      final value = angle ? input.shown + "deg" : input.canonical + "mm";
      if (insert == null) next = try next.setField(id, key, value);
      else values.push(key + " = " + value);
    }
    return insert == null ? Ok(next.source) : insert(values.join(" "));
  }
}

class HoleInput implements std.Observable {
  public final key:String;
  public final label:String;
  public final original:String;
  public final editable:Bool;
  public var text:String;
  public function new(key:String, label:String, value:Float, editable:Bool) {
    this.key = key;
    this.label = label;
    this.editable = editable;
    original = value + (key == "included_angle" ? " deg" : " mm");
    text = original;
  }
}
