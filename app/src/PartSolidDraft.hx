package app;

import cadkit.parametric.DocumentHxd;
import cadkit.parametric.DocumentHxd.HxdTimelineStep;
import cadkit.parametric.Feature;
import cadkit.parametric.HxdFaceSupport;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.DraftFeature;
import cadkit.parametric.ParameterKind;
import cadkit.modeling.Vector;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.features.MirrorFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.RevolveFeature;
import cadkit.sketch.edit.DimensionInput;
import std.json.Json;
import cadkit.parametric.features.LoftFeature;
import cadkit.parametric.features.SweepFeature;

typedef SolidOption = { final value:String; final label:String; }

class SolidChoice implements std.Observable {
  public final key:String;
  public final label:String;
  public final options:Array<SolidOption>;
  public final original:String;
  public final editable:Bool;
  public var value:String;

  public function new(key:String, label:String, options:Array<SolidOption>, value:String, editable:Bool) {
    this.key = key;
    this.label = label;
    this.options = options;
    original = value;
    this.value = value;
    this.editable = editable;
  }
}

class SolidDimension implements std.Observable {
  public final key:String;
  public final label:String;
  public final original:String;
  public final editable:Bool;
  public final type:String;
  public var text:String;

  public function new(key:String, label:String, value:Float, editable:Bool) {
    this.key = key;
    this.label = label;
    this.editable = editable;
    type = switch key {
      case "count": ParameterKind.Count;
      case "angle", "start", "span": ParameterKind.Angle;
      default: ParameterKind.Length;
    };
    original = value + (type == ParameterKind.Angle ? " deg" : type == ParameterKind.Count ? "" : " mm");
    text = original;
  }
}

/** Inputs are restricted to earlier active steps. Preserve untouched HXD references and expressions. */
class PartSolidDraft implements std.Observable implements app.PartFeatureDraft.PartFeatureInput {
  public final id:String;
  public final kind:String;
  public final choices:Array<SolidChoice> = [];
  public final sections:Array<SolidChoice> = [];
  final originalSections:Array<String> = [];

  public function chooseSection(index:Int, value:String):Void {
    final current = sections[index];
    if (!current.editable) return;
    final other = sections.find(item -> item.value == value);
    if (other != null) other.value = current.value;
    current.value = value;
  }

  public function addSection():Void {
    if (sections.length == 0 || !sections[0].editable) return;
    final options = sections[0].options;
    final unused = options.find(option -> sections.find(item -> item.value == option.value) == null);
    if (unused != null) appendSection(options, unused.value, true);
  }

  function appendSection(options:Array<SolidOption>, value:String, editable:Bool):Void {
    final number = sections.length + 1;
    sections.push(new SolidChoice("section-" + number, "Section " + number, options, value, editable));
  }

  public final dimensions:Array<SolidDimension> = [];
  final create:Null<String->Result<String,String>>;

  public static function title(kind:String):String return switch kind {
    case "revolve": "Revolve";
    case "sweep": "Sweep";
    case "loft": "Loft";
    case "boolean": "Boolean";
    case "linearPattern": "Linear pattern";
    case "circularPattern": "Circular pattern";
    case "mirror": "Mirror";
    case "shell": "Shell";
    case "draft": "Draft";
    default: "";
  }

  public static function needsFace(kind:String):Bool return kind == "shell" || kind == "draft";

  public static function inputs(doc:DocumentHxd, steps:Array<HxdTimelineStep>, kind:String, ?until:String):Array<SolidOption> {
    final result:Array<SolidOption> = [];
    for (step in steps) {
      if (step.id == until) break;
      if (!step.active || doc.featureByBlockId(step.id) == null) continue;
      final profile = step.kind == "constrained" || step.kind == "sketch" || step.kind == "profile";
      if ((kind == "revolve" || kind == "sweep" || kind == "loft") == profile) result.push({value:step.id, label:step.label + " #" + step.id});
    }
    return result;
  }

  public function new(session:HxdDocumentSession, steps:Array<HxdTimelineStep>, id:String, kind:String,
      ?create:String->Result<String,String>, ?preferred:String, ?support:HxdFaceSupport, edgePath:Bool = false) {
    this.id = id;
    this.kind = kind;
    this.create = create;
    final doc = session.partDocument ?? throw new Exception("Missing part");
    final options = inputs(doc, steps, kind, id);
    final block = doc.blockById(id);
    final feature = doc.featureByBlockId(id);
    if (create == null && (feature == null || block == null)) throw new Exception("Assign a persistent feature ID first");
    function choice(key:String, label:String, items:Array<SolidOption>, value:String):Void {
      final field = block?.field(key);
      choices.push(new SolidChoice(key, label, items, value, field == null || field.expression.match(Text(_))));
    }
    function reference(input:Feature):String {
      final match = options.find(item -> doc.featureByBlockId(item.value) == input);
      if (match == null) throw new Exception("Assign persistent IDs to the input features first");
      return match.value;
    }
    if (kind == "sweep") {
      final sweep:Null<SweepFeature> = cast feature;
      final named = edgePath || sweep?.pathEdge != null;
      if (options.length < (named ? 1 : 2)) throw new Exception("Choose a section and a path");
      final first = options.find(option -> option.value == preferred) ?? options[0];
      choice("profile", "Section", options, sweep == null ? first.value : reference(sweep.profile));
      if (!named) {
        final other = options.find(option -> option.value != first.value) ?? throw new Exception("Missing sweep path");
        choice("path", "Guide profile", options, sweep == null ? other.value : reference(sweep.path));
      }
      return;
    }
    if (kind == "loft") {
      if (options.length < 2) throw new Exception("Choose at least two sections");
      final loft:Null<LoftFeature> = cast feature;
      final field = block?.field("sections");
      final editable = field == null || switch field.expression {
        case Items(values): values.find(item -> !item.match(Text(_))) == null;
        default: false;
      };
      if (loft == null) {
        for (option in options.slice(0, 2)) appendSection(options, option.value, true);
      } else for (section in loft.dependencyFeatures()) {
        final value = reference(section);
        originalSections.push(value);
        appendSection(options, value, editable);
      }
      final ruled = block?.field("ruled");
      choices.push(new SolidChoice("ruled", "Surface", [{value:"false", label:"Smooth"}, {value:"true", label:"Ruled"}],
        loft?.ruled == true ? "true" : "false", ruled == null || ruled.expression.match(Boolean(_))));
      return;
    }
    if (kind == "boolean") {
      if (options.length < 2) throw new Exception("Choose two earlier solids with persistent IDs");
      final operation:Null<BooleanFeature> = feature is BooleanFeature ? cast feature : null;
      final output = doc.document.outputFeature();
      final target = options.find(item -> item.value == preferred)
        ?? options.find(item -> doc.featureByBlockId(item.value) == output) ?? options[options.length - 2];
      final other = options[options.length - 1].value == target.value ? options[options.length - 2] : options[options.length - 1];
      choice("first", "Target", options, operation == null ? target.value : reference(operation.first));
      choice("second", "Tool", options, operation == null ? other.value : reference(operation.second));
      final mode = operation == null ? "cut" : switch operation.operation {
        case Cut: "cut";
        case Fuse: "fuse";
        case Common: "common";
      };
      choice("operation", "Operation", [{value:"cut", label:"Cut"}, {value:"fuse", label:"Fuse"},
        {value:"common", label:"Intersect"}], mode);
      return;
    }
    function dimension(key:String, label:String, value:Float):Void {
      dimensions.push(new SolidDimension(key, label, value, block?.field(key) == null || session.inspectorRow(id, key)?.isEditableLiteral == true));
    }
    final mm = doc.document.metresPerUnit * 1000;
    final directions = ["[1, 0, 0]", "[0, 1, 0]", "[0, 0, 1]"];
    function axisChoice(key:String, label:String, axis:String):Void {
      final names = key == "normal" ? ["YZ", "XZ", "XY"] : ["X", "Y", "Z"];
      final axes:Array<SolidOption> = [for (i => value in directions) {value:value, label:names[i]}];
      if (axes.find(item -> item.value == axis) == null) axes.push({value:axis, label:"Custom " + axis});
      final vector = block?.field(key);
      var editable = true;
      if (vector != null) switch vector.expression {
        case Items(values): for (v in values) if (!v.match(Decimal(_, _) | Negative(Decimal(_, _)))) editable = false;
        default: editable = false;
      }
      choices.push(new SolidChoice(key, label, axes, axis, editable));
    }
    if (kind == "shell") {
      final shell:Null<ShellFeature> = cast feature;
      dimension("thickness", "Thickness (− inward, + outward)", shell == null ? -1 : shell.thickness.value * mm);
      return;
    }
    if (kind == "draft") {
      final taper:Null<DraftFeature> = cast feature;
      final normal = support?.normal ?? taper?.selection?.parallel ?? throw new Exception("Choose a planar wall");
      final up = Math.abs(normal.z) < 0.99 ? Vector.Z() : Vector.Y();
      final pull = taper == null ? up.subtract(normal.scale(normal.dot(up))).normalized() : taper.pull;
      axisChoice("pull", "Pull direction", '[${pull.x}, ${pull.y}, ${pull.z}]');
      dimension("angle", "Draft angle (°)", taper == null ? 3 : degrees(taper.angle.value * 180 / Math.PI));
      dimension("offset", "Neutral plane offset", taper == null ? 0 : taper.offset.value * mm);
      return;
    }
    if (kind == "linearPattern" || kind == "circularPattern" || kind == "mirror") {
      if (options.length == 0) throw new Exception("Choose a solid with a persistent ID");
      final output = doc.document.outputFeature();
      final initial = options.find(item -> item.value == preferred)
        ?? options.find(item -> doc.featureByBlockId(item.value) == output) ?? options[options.length - 1];
      final seed = feature == null ? initial.value : reference(feature.dependencyFeatures()[0]);
      choice("source", "Source solid", options, seed);
      final shape = doc.featureByBlockId(seed)?.currentShape() ?? throw new Exception("Missing source solid");
      final bounds = shape.bounds();
      final low = bounds.get_min(), high = bounds.get_max();
      final width = (high.get_x() - low.get_x()) * mm;
      final depth = (high.get_y() - low.get_y()) * mm;
      function vector(v:Vector):String return '[${v.x}, ${v.y}, ${v.z}]';
      switch kind {
        case "linearPattern":
          final line:Null<LinearPatternFeature> = cast feature;
          axisChoice("direction", "Direction", line == null ? directions[0] : vector(line.direction));
          dimension("count", "Instances", line == null ? 3 : line.count.value);
          dimension("spacing", "Spacing", line == null ? Math.ceil(width * 1.2) : line.spacing.value * mm);
        case "circularPattern":
          final ring:Null<PolarPatternFeature> = cast feature;
          axisChoice("axis", "Axis", ring == null ? directions[2] : vector(ring.axisDirection));
          final orient = block?.field("orient");
          choices.push(new SolidChoice("orient", "Orientation", [{value:"true", label:"Rotate with pattern"},
            {value:"false", label:"Keep orientation"}], ring == null || ring.orientInstances ? "true" : "false",
            orient == null || orient.expression.match(Boolean(_))));
          dimension("count", "Instances", ring == null ? 6 : ring.count.value);
          dimension("radius", "Radius", ring == null ? Math.ceil(Math.sqrt(width*width + depth*depth) * 1.1) : ring.radius.value * mm);
          dimension("start", "Start (°)", ring == null ? 0 : degrees(ring.startAngle.value * 180 / Math.PI));
          dimension("span", "Span (°)", ring == null ? 360 : degrees(ring.angularSpan.value * 180 / Math.PI));
        case "mirror":
          final mirror:Null<MirrorFeature> = cast feature;
          axisChoice("normal", "Plane", mirror == null ? directions[0] : vector(mirror.planeNormal));
          choice("mode", "Result", [{value:"both", label:"Keep both"}, {value:"copy", label:"Reflected only"},
            {value:"fuse", label:"Fuse"}], mirror == null ? "both" : mirror.mode);
          dimension("offset", "Plane offset", mirror == null ? Math.ceil(high.get_x() * mm + width * 0.1)
            : mirror.planeNormal.dot(mirror.planeOrigin) * mm);
        default:
      }
      return;
    }
    if (kind != "revolve" || options.length == 0) throw new Exception("Choose a profile with a persistent ID");
    final rev:Null<RevolveFeature> = feature is RevolveFeature ? cast feature : null;
    final initial = options.find(item -> item.value == preferred) ?? options[options.length - 1];
    choice("source", "Profile", options, rev == null ? initial.value : reference(rev.source));
    var origin = [0.0, 0.0, 0.0];
    var axis = directions[2];
    if (rev != null) {
      origin = [rev.originX.value * mm, rev.originY.value * mm, rev.originZ.value * mm];
      axis = '[${rev.axisX.value}, ${rev.axisY.value}, ${rev.axisZ.value}]';
    } else {
      // Start on a line in the profile plane. Offset it for profiles straddling the world axis.
      final shape = doc.featureByBlockId(initial.value)?.currentShape() ?? throw new Exception("Missing profile");
      final bounds = shape.bounds();
      final low = bounds.get_min(), high = bounds.get_max();
      final lo = [low.get_x(), low.get_y(), low.get_z()], hi = [high.get_x(), high.get_y(), high.get_z()];
      var normal = 0;
      for (i in 1...3) if (hi[i] - lo[i] < hi[normal] - lo[normal]) normal = i;
      final direction = normal == 2 ? 1 : 2;
      axis = directions[direction];
      final radial = 3 - normal - direction;
      origin[normal] = (lo[normal] + hi[normal]) * mm / 2;
      if (lo[radial] < 0 && hi[radial] > 0) origin[radial] = Math.floor(lo[radial] * mm) - 1;
    }
    axisChoice("axis", "Axis", axis);
    dimension("angle", "Angle (°)", rev == null ? 360 : degrees(rev.angle.value * 180 / Math.PI));
    for (i => component in ["x","y","z"]) dimension("origin_" + component, "Origin " + component.toUpperCase(), origin[i]);
  }

  // Suppress round-trip noise from radians while retaining precise fractional input.
  static function degrees(value:Float):Float {
    final rounded = cadkit.sketch.SketchNumbers.toPlaces(value, 12);
    return Math.abs(value - rounded) <= Math.abs(value) * 1e-15 ? rounded : value;
  }

  public static function validAngle(radians:Float):Bool
    return Math.isFinite(radians) && radians != 0 && Math.abs(radians) <= 2 * Math.PI;

  public function candidate(doc:DocumentHxd):Result<String,String> {
    final insert = create;
    var next = doc.hxd;
    final fields:Array<String> = [];
    if (kind == "boolean" && choices[0].value == choices[1].value) return Err("Choose distinct target and tool solids");
    if (kind == "loft") {
      final values = [for (section in sections) section.value];
      if (values.length < 2) return Err("Choose at least two sections");
      if (values.join(",") != originalSections.join(",")) {
        if (!sections[0].editable) return Err("Edit the driving expression in HXD");
        final literal = "[" + [for (value in values) Json.print(Text(value))].join(", ") + "]";
        if (insert == null) next = try next.setField(id, "sections", literal);
        else fields.push("sections = " + literal);
      }
    }
    for (pick in choices) {
      if (insert == null && pick.value == pick.original) continue;
      if (!pick.editable || pick.options.find(option -> option.value == pick.value) == null) return Err("Invalid " + pick.label);
      final value = switch pick.key {
        case "axis", "pull", "normal", "direction", "orient", "ruled": pick.value;
        default: Json.print(Text(pick.value));
      };
      if (insert == null) next = try next.setField(id, pick.key, value);
      else fields.push(pick.key + " = " + value);
    }
    for (field in dimensions) {
      if (insert == null && field.original == field.text) continue;
      if (!field.editable) return Err("Edit the driving expression in HXD");
      final input = DimensionInput.parse(field.text, field.type, doc.part.length_unit);
      if (!input.ok || input.name != null || !Math.isFinite(input.canonical)) return Err("Enter a valid " + field.label);
      final value = switch field.type {
        case ParameterKind.Count:
          if (input.canonical < 2) return Err("Choose at least two instances");
          "" + input.canonical;
        case ParameterKind.Angle:
          if (kind == "draft" && (input.canonical == 0 || Math.abs(input.canonical) >= Math.PI / 2))
            return Err("Choose a nonzero draft angle below 90°");
          if (field.key != "start" && !validAngle(input.canonical)) return Err("Choose a nonzero angle up to 360°");
          degrees(input.shown) + "deg";
        default: input.canonical + "mm";
      };
      if (insert == null) next = try next.setField(id, field.key, value);
      else fields.push(field.key + " = " + value);
    }
    return insert == null ? Ok(next.source) : insert(fields.join(" "));
  }

  public function validate(doc:DocumentHxd):Void {
    final feature = doc.featureByBlockId(id) ?? throw new Exception("Missing solid feature");
    final shape = feature.currentShape() ?? throw new Exception("Missing result");
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) == 0 || CadKit.shapeValidChecked(shape.borrowHandle()) == 0
        || !(shape.volume() > 0)) throw new Exception("The operation must produce a valid solid");
    if (feature is BooleanFeature) {
      final operation:BooleanFeature = cast feature;
      final target = operation.first.currentShape() ?? throw new Exception("Missing target");
      if (operation.operation.match(Cut) && shape.volume() >= target.volume()) throw new Exception("The tool misses the target");
    }
  }
}
