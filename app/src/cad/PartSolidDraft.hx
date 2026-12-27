package app.cad;

import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxon.HxonTimelineStep;
import cadkit.parametric.Feature;
import cadkit.parametric.HxonFaceSupport;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.DraftFeature;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.LoftFeature;
import cadkit.parametric.features.MirrorFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.SweepFeature;
import cadkit.sketch.edit.DimensionInput;
import std.json.Json;

typedef SolidOption = {
  final value:String;
  final label:String;
}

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

/** Inputs are restricted to earlier active steps. Preserve untouched HXON references and expressions. */
class PartSolidDraft implements std.Observable implements app.cad.PartFeatureDraft.PartFeatureInput {
  public final id:String;
  public final kind:String;
  public final choices:Array<SolidChoice> = [];
  public private(set) var sections:Null<PartLoftSections>;
  public private(set) var pathLabel:Null<String>;
  public final dimensions:Array<SolidDimension> = [];
  final create:Null<(String) -> Result<String, String>>;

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

  public static function isPath(doc:DocumentHxon, id:String):Bool {
    final feature = doc.featureByBlockId(id);
    return feature is cadkit.parametric.features.ConstrainedSketchFeature
      && feature.openPath;
  }

  public static function inputs(doc:DocumentHxon, steps:Array<HxonTimelineStep>, kind:String,
      ?until:String):Array<SolidOption> {
    final result:Array<SolidOption> = [];
    for (step in steps) {
      if (step.id == until) break;
      if (!step.active || doc.featureByBlockId(step.id) == null) continue;
      final profile = step.kind == "constrained" || step.kind == "sketch" || step.kind == "profile";
      if (profile && kind != "guide" && isPath(doc, step.id)) continue;
      if ((kind == "revolve" || kind == "sweep" || kind == "loft" || kind == "guide") == profile) {
        result.push({
          value: step.id,
          label: step.label + " #" + step.id
        });
      }
    }
    return result;
  }

  public function new(session:HxonDocumentSession, steps:Array<HxonTimelineStep>, id:String, kind:String,
      ?create:(String) -> Result<String, String>, ?preferred:String, ?support:HxonFaceSupport,
      ?edgeSource:HxonTimelineStep) {
    this.id = id;
    this.kind = kind;
    this.create = create;
    final doc = session.partDocument ?? throw new Exception("Missing part");
    final options = inputs(doc, steps, kind, id);
    final block = doc.blockById(id);
    final feature = doc.featureByBlockId(id);
    if (create == null
      && (feature == null || block == null)) {
      throw new Exception("Assign a persistent feature ID first");
    }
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
      final sweep = feature == null ? null : feature as? SweepFeature
        ?? throw new Exception("Expected SweepFeature");
      if (edgeSource != null) pathLabel = edgeSource.label + " #" + edgeSource.id;
      if (sweep != null && sweep.pathEdge != null) {
        final guide = sweep.path;
        final step = steps.find(item -> doc.featureByBlockId(item.id) == guide)
          ?? throw new Exception("Assign a persistent ID to the guide first");
        pathLabel = step.label + " #" + step.id;
      }
      final named = pathLabel != null;
      if (options.length == 0) throw new Exception("Choose a closed section");
      final first = options.find(option -> option.value == preferred) ?? options[0];
      choice("profile", "Section", options, sweep == null ? first.value : reference(sweep.profile));
      if (!named) {
        final guides = inputs(doc, steps, "guide", id);
        final target = if (sweep != null) {
          final path = sweep.path;
          guides.find(option -> doc.featureByBlockId(option.value) == path);
        } else {
          guides.find(option -> option.value == preferred && isPath(doc, option.value))
            ?? guides.find(option -> isPath(doc, option.value))
            ?? guides.find(option -> option.value != first.value);
        }
        if (target == null) throw new Exception("Choose a guide with a persistent ID");
        choice("path", "Guide", guides, target.value);
      }
      return;
    }
    if (kind == "loft") {
      final loft = feature == null ? null : feature as? LoftFeature
        ?? throw new Exception("Expected LoftFeature");
      sections = new PartLoftSections(doc, id, loft, options, reference);
      final ruled = block?.field("ruled");
      choices.push(new SolidChoice("ruled", "Surface", [
        {value: "false", label: "Smooth"},
        {value: "true", label: "Ruled"}
      ],
        loft?.ruled == true ? "true" : "false", ruled == null || ruled.expression.match(Boolean(_))));
      return;
    }
    if (kind == "boolean") {
      if (options.length < 2) throw new Exception("Choose two earlier solids with persistent IDs");
      final operation = feature as? BooleanFeature;
      final output = doc.document.outputFeature();
      final target = options.find(item -> item.value == preferred)
        ?? options.find(item -> doc.featureByBlockId(item.value) == output) ?? options[options.length - 2];
      final other = options[options.length - 1].value == target.value
        ? options[options.length - 2] : options[options.length - 1];
      choice("first", "Target", options, operation == null ? target.value : reference(operation.first));
      choice("second", "Tool", options, operation == null ? other.value : reference(operation.second));
      final mode = operation == null ? "cut" : switch operation.operation {
        case Cut: "cut";
        case Fuse: "fuse";
        case Common: "common";
      };
      choice("operation", "Operation", [
        {value: "cut", label: "Cut"},
        {value: "fuse", label: "Fuse"},
        {value: "common", label: "Intersect"}
      ], mode);
      return;
    }
    function dimension(key:String, label:String, value:Float):Void {
      dimensions.push(new SolidDimension(key, label, value,
        block?.field(key) == null || session.inspectorRow(id, key)?.isEditableLiteral == true));
    }
    final mm = doc.document.metresPerUnit * 1000;
    final directions = ["[1, 0, 0]", "[0, 1, 0]", "[0, 0, 1]"];
    function axisChoice(key:String, label:String, axis:String):Void {
      final names = key == "normal" ? ["YZ", "XZ", "XY"] : ["X", "Y", "Z"];
      final axes:Array<SolidOption> = [for (i => value in directions) {value: value, label: names[i]}];
      if (axes.find(item -> item.value == axis) == null) axes.push({value: axis, label: "Custom " + axis});
      final vector = block?.field(key);
      var editable = true;
      if (vector != null) {
        switch vector.expression {
          case Items(values): for (v in values) {
              if (!v.match(Decimal(_, _) | Negative(Decimal(_, _)))) editable = false;
            }
          default: editable = false;
        }
      }
      choices.push(new SolidChoice(key, label, axes, axis, editable));
    }
    if (kind == "shell") {
      final shell = feature == null ? null : feature as? ShellFeature
        ?? throw new Exception("Expected ShellFeature");
      dimension("thickness", "Thickness (− inward, + outward)", shell == null ? -1 : shell.thickness.value * mm);
      return;
    }
    if (kind == "draft") {
      final taper = feature == null ? null : feature as? DraftFeature
        ?? throw new Exception("Expected DraftFeature");
      final normal = support?.normal ?? taper?.selection?.parallel ?? throw new Exception("Choose a planar wall");
      final up = Math.abs(normal.z) < 0.99 ? Vector.Z() : Vector.Y();
      final pull = taper?.pull ?? up.subtract(normal.scale(normal.dot(up))).normalized();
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
          final line = feature == null ? null : feature as? LinearPatternFeature
            ?? throw new Exception("Expected LinearPatternFeature");
          axisChoice("direction", "Direction", line == null ? directions[0] : vector(line.direction));
          dimension("count", "Instances", line?.count?.value ?? 3);
          dimension("spacing", "Spacing", line == null ? Math.ceil(width * 1.2) : line.spacing.value * mm);
        case "circularPattern":
          final ring = feature == null ? null : feature as? PolarPatternFeature
            ?? throw new Exception("Expected PolarPatternFeature");
          axisChoice("axis", "Axis", ring == null ? directions[2] : vector(ring.axisDirection));
          final orient = block?.field("orient");
          choices.push(new SolidChoice("orient", "Orientation", [
            {value: "true", label: "Rotate with pattern"},
            {value: "false", label: "Keep orientation"}
          ], ring == null || ring.orientInstances ? "true" : "false",
            orient == null || orient.expression.match(Boolean(_))));
          dimension("count", "Instances", ring?.count?.value ?? 6);
          dimension("radius", "Radius",
            ring == null ? Math.ceil(Math.sqrt(width * width + depth * depth) * 1.1) : ring.radius.value * mm);
          dimension("start", "Start (°)", ring == null ? 0 : degrees(ring.startAngle.value * 180 / Math.PI));
          dimension("span", "Span (°)", ring == null ? 360 : degrees(ring.angularSpan.value * 180 / Math.PI));
        case "mirror":
          final mirror = feature == null ? null : feature as? MirrorFeature
            ?? throw new Exception("Expected MirrorFeature");
          axisChoice("normal", "Plane", mirror == null ? directions[0] : vector(mirror.planeNormal));
          choice("mode", "Result", [
            {value: "both", label: "Keep both"},
            {value: "copy", label: "Reflected only"},
            {value: "fuse", label: "Fuse"}
          ], mirror?.mode ?? "both");
          dimension("offset", "Plane offset", mirror == null ? Math.ceil(high.get_x() * mm + width * 0.1)
            : mirror.planeNormal.dot(mirror.planeOrigin) * mm);
        default:
      }
      return;
    }
    if (kind != "revolve" || options.length == 0) throw new Exception("Choose a profile with a persistent ID");
    final rev = feature as? RevolveFeature;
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
      for (i in 1...3) {
        if (hi[i] - lo[i] < hi[normal] - lo[normal]) normal = i;
      }
      final direction = normal == 2 ? 1 : 2;
      axis = directions[direction];
      final radial = 3 - normal - direction;
      origin[normal] = (lo[normal] + hi[normal]) * mm / 2;
      if (lo[radial] < 0 && hi[radial] > 0) origin[radial] = Math.floor(lo[radial] * mm) - 1;
    }
    axisChoice("axis", "Axis", axis);
    dimension("angle", "Angle (°)", rev == null ? 360 : degrees(rev.angle.value * 180 / Math.PI));
    for (i => component in ["x", "y", "z"]) {
      dimension("origin_" + component, "Origin " + component.toUpperCase(),
        origin[i]);
    }
  }

  // Suppress round-trip noise from radians while retaining precise fractional input.
  static function degrees(value:Float):Float {
    final rounded = cadkit.sketch.SketchNumbers.toPlaces(value, 12);
    return Math.abs(value - rounded) <= Math.abs(value) * 1e-15 ? rounded : value;
  }

  public static function validAngle(radians:Float):Bool
    return Math.isFinite(radians) && radians != 0 && Math.abs(radians) <= 2 * Math.PI;

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final insert = create;
    var next = doc.hxon;
    final fields:Array<String> = [];
    if (kind == "boolean" && choices[0].value == choices[1].value) return Err("Choose distinct target and tool solids");
    final literal = sections?.change();
    if (literal != null) {
      if (insert == null) next = try next.setField(id, "sections", literal);
      else fields.push("sections = " + literal);
    }
    for (pick in choices) {
      if (insert == null && pick.value == pick.original) continue;
      if (!pick.editable
        || pick.options.find(option -> option.value == pick.value) == null) {
        return Err("Invalid " + pick.label);
      }
      final value = switch pick.key {
        case "axis", "pull", "normal", "direction", "orient", "ruled": pick.value;
        default: Json.print(Text(pick.value));
      };
      if (insert == null) next = try next.setField(id, pick.key, value);
      else fields.push(pick.key + " = " + value);
    }
    for (field in dimensions) {
      if (insert == null && field.original == field.text) continue;
      if (!field.editable) return Err("Edit the driving expression in HXON");
      final input = DimensionInput.parse(field.text, field.type, doc.part.length_unit);
      if (!input.ok || input.name != null
        || !Math.isFinite(input.canonical)) {
        return Err("Enter a valid " + field.label);
      }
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

  public function validate(doc:DocumentHxon):Void {
    final feature = doc.featureByBlockId(id) ?? throw new Exception("Missing solid feature");
    final shape = feature.currentShape() ?? throw new Exception("Missing result");
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) == 0 || CadKit.shapeValidChecked(shape.borrowHandle()) == 0
      || !(shape.volume() > 0)) {
      throw new Exception("The operation must produce a valid solid");
    }
    final operation = feature as? BooleanFeature;
    if (operation != null) {
      final target = operation.first.currentShape() ?? throw new Exception("Missing target");
      if (operation.operation.match(Cut)
        && shape.volume() >= target.volume()) {
        throw new Exception("The tool misses the target");
      }
    }
  }
}
