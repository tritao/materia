package materia.cad.ui;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartHole;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.HxonFaceSupport;
import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.FaceWorkplane;
import materia.cad.sketch.edit.DimensionInput;
import std.document.Block;

/** Optional initial defaults and placement context for a new `PartHoleDraft`. */
typedef PartHoleDraftOptions = {
  ?diameterMm:Float,
  ?targetId:String,
  ?placementPlane:Plane
}

/** Face-local coordinates and lengths use canonical mm. Bare lengths follow the document unit. */
class PartHoleDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public final kind:String = "hole";
  public final targetId:String;
  public final placementPlane:Null<Plane>;
  public var style:String;
  public var mode:String;
  public var throughAll:Bool {
    get return mode == "through-all";
    set(value) {
      mode = value ? "through-all" : "blind";
      return value;
    }
  }
  public var boltCircleEnabled:Bool;
  public final fields:Array<HoleInput>;
  public final styleEditable:Bool;
  public final modeEditable:Bool;
  final originalStyle:String;
  final originalMode:String;
  final originalBoltCircle:Bool;
  final create:Null<(String) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, ?create:(String) -> Result<String, String>,
      x:Float = 0, y:Float = 0, ?options:PartHoleDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    final tool = create == null ? doc.holeByBlockId(id) : null;
    final hxonHole = create == null ? findHxonHole(doc, id) : null;
    if (create == null && tool == null && hxonHole == null) throw Exception("Give the hole a persistent ID first");
    final block = doc.blockById(id);
    final mm = doc.document.metresPerUnit * 1000.0;
    this.create = create;
    final optTarget = options?.targetId;
    targetId = if (optTarget != null) optTarget else if (hxonHole != null) hxonHole.target else "";
    placementPlane = options?.placementPlane ?? resolvePlacementPlane(doc, tool, hxonHole, block);

    originalStyle = resolveInitialStyle(tool, hxonHole);
    originalMode = resolveInitialMode(tool, hxonHole, block);
    originalBoltCircle = hxonHole != null
      && (hxonHole.bolt_circle_diameter != null || hxonHole.bolt_circle_radius != null);
    mode = originalMode;
    style = originalStyle;
    boltCircleEnabled = originalBoltCircle;

    final styleField = block?.field("style");
    final modeField = block?.field("mode");
    final throughField = block?.field("through_all");
    styleEditable = styleField == null || styleField.expression.match(Text(_));
    modeEditable = (modeField == null || modeField.expression.match(Text(_)))
      && (throughField == null || throughField.expression.match(Boolean(_)));

    function field(key:String, label:String, value:Float, ?altKeys:Array<String>):HoleInput {
      var editable = true;
      final checkKeys = altKeys == null ? [key] : [key].concat(altKeys);
      for (k in checkKeys) {
        if (block?.field(k) != null && session.inspectorRow(id, k)?.isEditableLiteral != true) {
          editable = false;
          break;
        }
      }
      return HoleInput(key, label, value, editable);
    }

    final initX = if (tool != null) tool.x.value * mm else if (hxonHole != null) hxonHole.x.value else x;
    final initY = if (tool != null) tool.y.value * mm else if (hxonHole != null) hxonHole.y.value else y;
    final initDia = if (tool != null) tool.diameter.value * mm else if (hxonHole != null) hxonHole.diameter.value
      else (options?.diameterMm ?? 5.0);
    final hasExplicitDepth = block?.field("depth") != null;
    final initDepth = if (create != null || (originalMode != "blind" && !hasExplicitDepth)) 5.0
      else if (tool != null) tool.depth.value * mm
      else if (hxonHole != null) hxonHole.depth.value
      else 5.0;

    final cbDia = hxonHole?.counterbore_diameter;
    final cbRad = hxonHole?.counterbore_radius;
    final csDia = hxonHole?.countersink_diameter;
    final csRad = hxonHole?.countersink_radius;
    final initRecessDia = if (create != null) {
      Math.max(9.0, (initDia * 1.8).roundTo(1));
    } else if (cbDia != null) {
      cbDia.value;
    } else if (cbRad != null) {
      cbRad.value * 2.0;
    } else if (csDia != null) {
      csDia.value;
    } else if (csRad != null) {
      csRad.value * 2.0;
    } else if (tool != null && (originalStyle != "plain" || block?.field("recess_diameter") != null)) {
      tool.recessDiameter.value * mm;
    } else if (hxonHole != null && (originalStyle != "plain" || block?.field("recess_diameter") != null)) {
      hxonHole.recess_diameter.value;
    } else {
      Math.max(9.0, (initDia * 1.8).roundTo(1));
    };

    final cbDep = hxonHole?.counterbore_depth;
    final initRecessDepth = if (create != null) {
      2.0;
    } else if (cbDep != null) {
      cbDep.value;
    } else if (tool != null && (originalStyle == "counterbore" || block?.field("recess_depth") != null)) {
      tool.recessDepth.value * mm;
    } else if (hxonHole != null && (originalStyle == "counterbore" || block?.field("recess_depth") != null)) {
      hxonHole.recess_depth.value;
    } else {
      2.0;
    };

    final csAng = hxonHole?.countersink_angle;
    final initIncAngle = if (create != null) {
      90.0;
    } else if (csAng != null) {
      csAng.value * 180.0 / Math.PI;
    } else if (tool != null) {
      tool.includedAngle.value * 180.0 / Math.PI;
    } else if (hxonHole != null) {
      hxonHole.included_angle.value * 180.0 / Math.PI;
    } else {
      90.0;
    };

    final bcdField = hxonHole?.bolt_circle_diameter;
    final bcrField = hxonHole?.bolt_circle_radius;
    final initBcd = if (bcdField != null) {
      bcdField.value;
    } else if (bcrField != null) {
      bcrField.value * 2.0;
    } else {
      20.0;
    };
    final hxonCount = hxonHole?.count;
    final initCount = hxonCount != null ? hxonCount * 1.0 : 6.0;
    final initStartAngle = hxonHole != null ? hxonHole.start_angle.value * 180.0 / Math.PI : 0.0;
    final initSpanAngle = hxonHole != null ? hxonHole.span_angle.value * 180.0 / Math.PI : 360.0;

    fields = [
      field("x", "X", initX),
      field("y", "Y", initY),
      field("diameter", "Diameter", initDia),
      field("depth", "Depth", initDepth),
      field("recess_diameter", "Recess Ø", initRecessDia, ["counterbore_diameter", "countersink_diameter"]),
      field("recess_depth", "Recess depth", initRecessDepth, ["counterbore_depth"]),
      field("included_angle", "Angle", initIncAngle, ["countersink_angle"]),
      field("bolt_circle_diameter", "Bolt circle Ø", initBcd, ["bolt_circle_radius"]),
      field("count", "Count", initCount),
      field("start_angle", "Start angle", initStartAngle),
      field("span_angle", "Span angle", initSpanAngle)
    ];
  }

  /** Look up an editable field by canonical key or Wave 5-6 alias (`counterbore_diameter`, `countersink_angle`, ...). */
  public function field(key:String):Null<HoleInput> {
    final canonical = switch key {
      case "counterbore_diameter", "countersink_diameter": "recess_diameter";
      case "counterbore_depth": "recess_depth";
      case "countersink_angle": "included_angle";
      default: key;
    };
    return fields.find(f -> f.key == canonical);
  }

  /** Set a field value by key or Wave 5-6 alias; returns true when found and editable. */
  public function setField(key:String, value:String):Bool {
    final target = field(key);
    if (target == null || !target.editable) return false;
    if (key == "counterbore_diameter" || key == "counterbore_depth"
      || key == "countersink_diameter" || key == "countersink_angle") {
      target.preferredKey = key;
    }
    target.text = value;
    return true;
  }

  /** Enable and configure a bolt-circle pattern around the hole center. */
  public function setBoltCircle(diameterMm:Float, count:Int, startAngleDeg:Float = 0.0,
      spanAngleDeg:Float = 360.0):Void {
    boltCircleEnabled = true;
    _ = setField("bolt_circle_diameter", diameterMm + " mm");
    _ = setField("count", "" + count);
    _ = setField("start_angle", startAngleDeg + " deg");
    _ = setField("span_angle", spanAngleDeg + " deg");
  }

  public function visible(key:String):Bool return switch key {
    case "depth": !throughAll;
    case "recess_diameter": style != "plain";
    case "recess_depth": style == "counterbore";
    case "included_angle": style == "countersink";
    case "bolt_circle_diameter", "count", "start_angle", "span_angle": boltCircleEnabled;
    default: true;
  };

  public function candidate(doc:DocumentHxon):Result<String, String> {
    if (style != "plain" && style != "counterbore" && style != "countersink") return Err("Unknown hole style");
    if (mode != "blind" && mode != "through-all") return Err("Unknown hole depth mode");
    if ((!styleEditable && style != originalStyle) || (!modeEditable && mode != originalMode)) {
      return Err("Edit the driving expression in HXON");
    }
    final insert = create;
    var next = doc.hxon;
    final existingBlock = insert == null ? doc.blockById(id) : null;
    final values = ['style = "$style"', 'through_all = ${throughAll ? "true" : "false"}'];

    if (insert == null) {
      if (mode != originalMode) {
        next = try next.setField(id, "through_all", throughAll ? "true" : "false");
        if (existingBlock?.field("mode") != null) {
          next = try next.setField(id, "mode", '"$mode"');
        }
      }
      if (style != originalStyle) {
        next = try next.setField(id, "style", '"$style"');
        if (style != "counterbore") {
          if (existingBlock?.field("counterbore_diameter") != null)
            next = try next.removeField(id, "counterbore_diameter");
          if (existingBlock?.field("counterbore_radius") != null) next = try next.removeField(id, "counterbore_radius");
          if (existingBlock?.field("counterbore_depth") != null) next = try next.removeField(id, "counterbore_depth");
        }
        if (style != "countersink") {
          if (existingBlock?.field("countersink_diameter") != null)
            next = try next.removeField(id, "countersink_diameter");
          if (existingBlock?.field("countersink_radius") != null) next = try next.removeField(id, "countersink_radius");
          if (existingBlock?.field("countersink_angle") != null) next = try next.removeField(id, "countersink_angle");
        }
      }
      if (!boltCircleEnabled && originalBoltCircle) {
        for (bcKey in ["bolt_circle_diameter", "bolt_circle_radius", "count", "start_angle", "span_angle"]) {
          if (existingBlock?.field(bcKey) != null) next = try next.removeField(id, bcKey);
        }
      }
    }

    for (entry in fields) {
      final key = entry.key;
      if (!visible(key) || !entry.editable) continue;
      final hxonKey = resolveOutputKey(entry, style, existingBlock, insert != null);
      if (insert == null && entry.text == entry.original) {
        final introduced = switch key {
          case "depth": originalMode != "blind";
          case "recess_diameter": originalStyle == "plain" || originalStyle != style;
          case "recess_depth": originalStyle != "counterbore";
          case "included_angle": originalStyle != "countersink";
          case "bolt_circle_diameter", "count", "start_angle", "span_angle": !originalBoltCircle;
          default: false;
        };
        if (!introduced || existingBlock?.field(hxonKey) != null) continue;
      }
      final paramKind = if (isAngleKey(key)) ParameterKind.Angle else if (key == "count") ParameterKind.Count
        else ParameterKind.Length;
      final parsed = DimensionInput.parse(entry.text, paramKind, doc.part.length_unit);
      if (!parsed.ok || parsed.name != null || !Math.isFinite(parsed.canonical)) {
        return Err("Enter a valid " + entry.label);
      }
      if (key == "count") {
        if (parsed.canonical < 1) return Err("Count must be at least 1");
      } else if (key == "span_angle") {
        if (parsed.shown <= 0.0 || parsed.shown > 360.0 + 1e-6) return Err("Span angle must be in (0, 360] deg");
      } else if (key != "x" && key != "y" && key != "start_angle" && parsed.canonical <= 0.0) {
        return Err(entry.label + " must be positive");
      }
      final formatted = if (isAngleKey(key)) parsed.shown + "deg"
        else if (key == "count") "" + Math.round(parsed.canonical)
        else parsed.canonical + "mm";
      if (insert == null) {
        next = try next.setField(id, hxonKey, formatted);
      } else {
        values.push(hxonKey + " = " + formatted);
      }
    }
    return insert == null ? Ok(next.source) : insert(values.join(" "));
  }

  static function isAngleKey(key:String):Bool
    return key == "included_angle" || key == "start_angle" || key == "span_angle";

  static function resolveOutputKey(entry:HoleInput, style:String, existingBlock:Null<Block>,
      isCreate:Bool):String {
    if (entry.preferredKey != null) return entry.preferredKey;
    final key = entry.key;
    if (isCreate) {
      return switch key {
        case "recess_diameter": style == "countersink" ? "countersink_diameter" : "counterbore_diameter";
        case "recess_depth": "counterbore_depth";
        case "included_angle": "countersink_angle";
        default: key;
      };
    }
    return switch key {
      case "recess_diameter":
        if (existingBlock?.field("counterbore_diameter") != null) "counterbore_diameter"
        else if (existingBlock?.field("countersink_diameter") != null) "countersink_diameter"
        else "recess_diameter";
      case "recess_depth":
        existingBlock?.field("counterbore_depth") != null ? "counterbore_depth" : "recess_depth";
      case "included_angle":
        existingBlock?.field("countersink_angle") != null ? "countersink_angle" : "included_angle";
      default: key;
    };
  }

  static function resolveInitialStyle(tool:Null<materia.cad.parametric.features.HoleFeature>,
      hxonHole:Null<HxonPartHole>):String {
    if (tool != null) return tool.style;
    if (hxonHole == null) return "plain";
    if (hxonHole.counterbore_diameter != null || hxonHole.counterbore_radius != null
      || hxonHole.counterbore_depth != null) {
      return "counterbore";
    }
    if (hxonHole.countersink_diameter != null || hxonHole.countersink_radius != null
      || hxonHole.countersink_angle != null) {
      return "countersink";
    }
    return hxonHole.style;
  }

  static function resolveInitialMode(tool:Null<materia.cad.parametric.features.HoleFeature>,
      hxonHole:Null<HxonPartHole>, block:Null<Block>):String {
    if (block?.field("through_all") != null && hxonHole != null) {
      return hxonHole.through_all ? "through-all" : "blind";
    }
    if (tool != null) return tool.mode;
    return hxonHole?.mode ?? "through-all";
  }

  static function resolvePlacementPlane(doc:DocumentHxon, tool:Null<materia.cad.parametric.features.HoleFeature>,
      hxonHole:Null<HxonPartHole>, block:Null<Block>):Null<Plane> {
    try {
      if (tool != null) {
        final targetShape = tool.target.currentShape();
        if (targetShape != null) {
          return FaceWorkplane.resolve(targetShape, tool.selection, tool.xDirection, tool.offset, tool.flipped,
            EvaluationContext(doc.document));
        }
      }
      if (hxonHole != null) {
        final targetShape = doc.featureByBlockId(hxonHole.target)?.currentShape();
        if (targetShape != null && hxonHole.face_axis.length == 3) {
          final axis = Vector(hxonHole.face_axis[0], hxonHole.face_axis[1], hxonHole.face_axis[2]).normalized();
          final sel = HxonFaceSupport.recipe(axis, hxonHole.face_name, hxonHole.face_position,
            block?.field("face_position") != null);
          return FaceWorkplane.resolve(targetShape, sel, DocumentHxon.holeXDirection(axis), 0.0, false,
            EvaluationContext(doc.document));
        }
      }
    } catch (_:Exception) {
      return null;
    }
    return null;
  }

  static function findHxonHole(doc:DocumentHxon, id:String):Null<HxonPartHole> {
    for (h in doc.part.hole) {
      if (h.header.id == id) return h;
    }
    for (body in doc.part.body) {
      for (h in body.hole) {
        if (h.header.id == id) return h;
      }
    }
    return null;
  }
}

class HoleInput implements std.Observable {
  public final original:String;
  public var text:String;
  @:unobservable internal var preferredKey:Null<String> = null;

  public function new(public final key:String, public final label:String, value:Float, public final editable:Bool) {
    original = if (key == "included_angle" || key == "start_angle" || key == "span_angle") {
      value + " deg";
    } else if (key == "count") {
      "" + Math.round(value);
    } else {
      value + " mm";
    };
    text = original;
  }
}
