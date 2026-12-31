package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.editor.ObjectKindAction;
import app.core.editor.ObjectKindProvider;
import app.core.ui.SceneSurface;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.scene.CadBracketModel;
import materia.cad.scene.CadPartModel;
import materia.cad.scene.CadPlateModel;
import materia.cad.scene.CadSessionModel;
import materia.cad.sheetmetal.FlatBend;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchPoint;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.project.scene.SceneObjectData;
import materia.spatial.Degrees;
import materia.spatial.Radians;
import std.collections.ReadonlyArray;

/** A topology reference of the selected CAD feature that needs a look (plans/TOPOLOGICAL_NAMING.md, TN5). */
typedef CadReferenceIssue = {
  /** The reference's index on its feature (`Feature.topologyReferenceAt`). */
  var index:Int;
  var message:String;
  /** What the reference could mean now, for `repairSelectedReference`; empty when there is nothing to choose. */
  var candidates:Array<String>;
  /** False for a warning only: the reference resolved, but by its shape alone. */
  var broken:Bool;
  /** "face" or "edge": what a replacement must be. */
  var kind:String;
  /** Whether the current face or edge pick could replace it (`repairSelectedReferenceWithPick`). */
  var pickable:Bool;
}

/** Summary of an ambiguous topology-reference edit waiting on a user choice (TN7). */
typedef PendingReferenceChoiceView = {
  var message:String;
  var candidates:Array<String>;
}

/** Minimal CAD object, feature, sheet-metal, and reference-repair capability implemented by `app.ui.EditorScene`. */
interface CadObjectSceneSurface extends CadPartSceneSurface {
  public final sheetAuthoring:SheetMetalAuthoring;
  public var selectedCadFaceIndex:Int {
    get;
  }

  public function cadSession(id:String):CadDocumentSession;
  public function isCadPart(id:String):Bool;
  public function hasCadOutput(id:String):Bool;
  @:borrowed public function selectedCadFeature(id:String):Null<Feature>;
  public function activeSketchEditFor(id:String):Null<CadSketchEditSession>;
  public function setCadParameter(id:String, name:String, value:Float):Void;
  public function setBracketWallThickness(id:String, value:Float):Void;
  public function setBracketHoleRadius(id:String, value:Float):Void;
  public function setExtrusionDepth(id:String, featureId:Int, depth:Float):Void;
  public function setFilletRadius(id:String, featureId:Int, radius:Float):Void;
  public function setCadFeatureParameter(id:String, featureId:Int, parameter:String, value:Float):Void;
  public function setCadSheetFlatView(id:String, flat:Bool):Void;
  public function canAddHoleOnSelectedFace():Bool;
  public function canRollBackToSelectedFeature():Bool;
  public function canRollForward():Bool;
  public function canCreateExtrusion():Bool;
  public function canCreateSheetFlange():Bool;
  public function hasSelectedSheetFeature():Bool;
  public function selectedSheetBends():ReadonlyArray<FlatBend>;
  public function canCreatePocket():Bool;
  public function canCreateVerticalFillet():Bool;
  public function sketchEditSummary():Null<String>;
  public function canAddSketchDraftRectangle():Bool;
  public function canClearSketchDraft():Bool;
  public function pendingReferenceChoice():Null<PendingReferenceChoiceView>;
  public function resolvePendingReferenceChoice(candidate:Int):Bool;
  public function cancelPendingReferenceChoice():Void;
  public function selectedReferenceIssues():Array<CadReferenceIssue>;
  public function repairSelectedReference(referenceIndex:Int, candidateIndex:Int):Bool;
  public function repairSelectedReferenceWithPick(referenceIndex:Int):Bool;
  public function selectedSketchSupportStatus():Null<String>;
  public function selectedElementLabel():Null<String>;
}

/** Contributor appending read-only metadata rows for imported STEP objects. */
typedef StepPropertyContributor = (CadSessionModel, String, Array<PropertyDescriptor>) -> Void;

/** CAD scene object kinds (`cad-part`, `cad-plate`, `cad-bracket`, `cad-step`, `cad-preview`) owned by `CadWorkbench`. */
class CadObjectKinds {
  static final shared:ReadonlyArray<ObjectKindProvider> = [
    CadObjectKind("cad-part", "CAD", "Empty CAD part", "scene.create-part", true, true, []),
    CadObjectKind("cad-plate", "CAD", "Mounting plate", "scene.create-plate", true, true, []),
    CadObjectKind("cad-bracket", "CAD", "L bracket", "scene.create-bracket", true, true, []),
    CadObjectKind("cad-step", "Import", "STEP part", "scene.import-step", true, true, []),
    CadObjectKind("cad-preview", "", "Generated CAD preview", "", false, true, [])
  ];

  public static function all(?stepContributors:Array<StepPropertyContributor>):Array<ObjectKindProvider> {
    if (stepContributors == null || stepContributors.length == 0) return shared.copy();
    final extras = stepContributors.copy();
    return [
      for (kind in shared)
        kind.id() == "cad-step"
        ? CadObjectKind("cad-step", "Import", "STEP part", "scene.import-step", true, true, extras)
        : kind
    ];
  }
}

private typedef DefaultCadRecordSpec = {
  final name:String;
  final width:Float;
  final height:Float;
  final depth:Float;
  final collision:Bool;
  final red:Float;
  final green:Float;
  final blue:Float;
}

private class CadObjectKind implements CadObjectKindProvider {
  public function new(final kind:String, final section:String, final label:String, final command:String,
      final cad:Bool, final faceHover:Bool, final stepContributors:Array<StepPropertyContributor>) {}

  public function id():String return kind;
  public function addSection():String return section;
  public function addLabel():String return label;
  public function addCommand():String return command;
  public function isCad():Bool return cad;
  public function supportsFaceHover():Bool return faceHover;
  public function supportsEdgeHover():Bool return faceHover;
  public function hasGeneratedGeometry():Bool return kind == "cad-preview";
  public function supportsSketchEdit():Bool return kind == "cad-part";
  public function isPrimitive():Bool return false;
  public function showsDimensions():Bool return kind != "cad-step" && kind != "cad-part";

  public function createDefaultRecord(id:String):SceneObjectData {
    switch kind {
      case "cad-part":
        return record(id, {
          name: "Part",
          width: 0.05,
          height: 0.05,
          depth: 0.01,
          collision: false,
          red: 0.66,
          green: 0.68,
          blue: 0.72
        });
      case "cad-plate":
        final model = CadPlateModel.create(0.08, 0.05, 0.006, 0.012);
        final graph = model.encode();
        model.close();
        final result = record(id, {
          name: "Mounting plate",
          width: 0.08,
          height: 0.05,
          depth: 0.006,
          collision: false,
          red: 0.34,
          green: 0.62,
          blue: 0.78
        });
        result.cadGraph = graph;
        return result;
      case "cad-bracket":
        return record(id, {
          name: "L bracket",
          width: 0.06,
          height: 0.04,
          depth: 0.03,
          collision: false,
          red: 0.64,
          green: 0.66,
          blue: 0.70
        });
      default:
        throw 'Object kind "$kind" requires an external source';
    }
  }

  function record(id:String, spec:DefaultCadRecordSpec):SceneObjectData return SceneObjectData {
    id,
    label = spec.name,
    type = kind,
    x = 0.0,
    y = 0.0,
    z = 0.0,
    width = spec.width,
    height = spec.height,
    depth = spec.depth,
    collisionEnabled = spec.collision,
    dynamicBody = false,
    mass = 1.0,
    red = spec.red,
    green = spec.green,
    blue = spec.blue,
    visible = true
  };

  public function createCadSession(graph:Null<String>, width:Float, height:Float,
      depth:Float):Null<CadDocumentSession> {
    if (!cad) return null;
    final model:CadSessionModel = switch kind {
      case "cad-step":
        if (graph == null) throw "Imported STEP object has no persisted source graph";
        CadImportedModel.decode(graph);
      case "cad-part":
        graph == null ? CadPartModel.createEmpty() : CadPartModel.decode(graph);
      case "cad-bracket":
        graph == null ? CadBracketModel.create(width, height, depth) : CadBracketModel.decode(graph);
      case "cad-plate":
        graph == null ? CadPlateModel.create(width, height, depth,
          Math.min(0.012, Math.min(width, height) * 0.5)) : CadPlateModel.decode(graph);
      default:
        throw "Unknown CAD object kind: " + kind;
    };
    try {
      return CadDocumentSession(model);
    } catch (error:Exception) {
      model.close();
      throw error;
    }
  }

  public function properties(surface:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor> {
    final scene = CadSceneSurfaces.of(surface) as? CadObjectSceneSurface;
    if (scene == null) return surface.commonProperties(id, prefix, []);
    final result:Array<PropertyDescriptor> = [];
    if (kind == "cad-step") {
      final model = scene.cadSession(id).model;
      for (contributor in stepContributors) contributor(model, prefix, result);
    }
    switch kind {
      case "cad-plate":
        result.push(CadPropertyFields.plateProperty(scene, id, CadPlateModel.HOLE_DIAMETER, "Hole diameter", false,
          prefix));
        result.push(CadPropertyFields.plateProperty(scene, id, CadPlateModel.HOLE_X, "Hole X", true, prefix));
        result.push(CadPropertyFields.plateProperty(scene, id, CadPlateModel.HOLE_Y, "Hole Y", true, prefix));
      case "cad-bracket":
        result.push(CadPropertyFields.bracketProperty(scene, id, "wall", "Wall thickness",
          model -> model.wallThickness(), value -> scene.setBracketWallThickness(id, value), prefix));
        result.push(CadPropertyFields.bracketProperty(scene, id, "hole-radius", "Hole radius",
          model -> model.holeRadius(), value -> scene.setBracketHoleRadius(id, value), prefix));
      default:
    }
    CadPropertyFields.appendSheetProperties(scene, result, id, prefix);
    final selectedFeature = scene.selectedCadFeature(id);
    if (selectedFeature is ExtrudeFeature && selectedFeature.active) {
      if (selectedFeature.amount != null) {
        result.push(CadPropertyFields.extrusionDepthProperty(scene, id, selectedFeature.id.toInt(), prefix));
      }
    }
    if (selectedFeature != null && selectedFeature.active && (selectedFeature is FilletFeature)) {
      result.push(CadPropertyFields.filletRadiusProperty(scene, id, selectedFeature.id.toInt(), prefix));
    }
    final sketchEdit = scene.activeSketchEditFor(id);
    if (sketchEdit != null) {
      CadPropertyFields.appendSketchDraftProperties(scene, result, id, sketchEdit, prefix);
    }
    return surface.commonProperties(id, prefix, result);
  }

  public function commands(surface:SceneSurface, id:String):Array<String> {
    final scene = CadSceneSurfaces.of(surface) as? CadObjectSceneSurface;
    if (scene == null) return [];
    final result = [for (action in commandActions(surface, id)) action.commandId];
    if (kind == "cad-plate" && scene.canAddHoleOnSelectedFace()) result.push("scene.add-face-hole");
    return result;
  }

  public function commandActions(surface:SceneSurface, _id:String):Array<ObjectKindAction> {
    final scene = CadSceneSurfaces.of(surface) as? CadObjectSceneSurface;
    if (scene == null) return [];
    final actions:Array<ObjectKindAction> = [];
    if (kind == "cad-part") {
      if (scene.canRollBackToSelectedFeature()) {
        actions.push(ObjectKindAction("roll-back-to-feature", "scene.roll-back-to-feature", "Roll back to here",
          IconName.Undo));
      }
      if (scene.canRollForward()) {
        actions.push(ObjectKindAction("roll-forward", "scene.roll-forward", "Roll forward", IconName.Redo));
      }
      if (scene.canCreateSketch()) {
        actions.push(ObjectKindAction("create-sketch", "scene.create-sketch", "Create sketch", IconName.Plus));
      }
      if (scene.canCreateFaceSketch()) {
        actions.push(ObjectKindAction("create-face-sketch", "scene.create-face-sketch", "Sketch on face",
          IconName.Plus));
      }
      if (scene.canCreateExtrusion()) {
        actions.push(ObjectKindAction("create-extrusion", "scene.create-extrusion", "Extrude", IconName.Plus));
        actions.push(ObjectKindAction("create-sheet-base", "scene.create-sheet-base", "Create sheet base",
          IconName.Plus));
      }
      if (scene.canCreateSheetFlange()) {
        actions.push(ObjectKindAction("create-sheet-flange", "scene.create-sheet-flange", "Create edge flange",
          IconName.Plus));
      }
      if (scene.hasSelectedSheetFeature()) {
        actions.push(ObjectKindAction("scene.export-sheet-dxf", "scene.export-sheet-dxf", "Export flat DXF",
          IconName.Save));
        actions.push(ObjectKindAction("scene.export-sheet-svg", "scene.export-sheet-svg", "Export flat SVG",
          IconName.Save));
      }
      if (scene.canCreatePocket()) {
        actions.push(ObjectKindAction("create-pocket", "scene.create-pocket", "Pocket", IconName.Plus));
      }
      if (scene.canCreateVerticalFillet()) {
        actions.push(ObjectKindAction("create-vertical-fillet", "scene.create-vertical-fillet",
          "Fillet vertical edges", IconName.Plus));
      }
    }
    return actions;
  }
}

/** CAD, sheet-metal, and sketch-draft property descriptor builders against `CadObjectSceneSurface`. */
private class CadPropertyFields {
  public static function plateProperty(scene:CadObjectSceneSurface, id:String, name:String, label:String, signed:Bool,
      prefix:String):PropertyDescriptor {
    final inlineAxis:Null<String> = if (!signed) {
      null;
    } else if (name == CadPlateModel.HOLE_X) {
      "X";
    } else {
      "Y";
    };
    final options = PropertyDescriptorOptions {recordHistory = false,
      category = "Geometry",
      unit = "m",
      step = 0.001,
      minimum = signed ? -1000000.0 : 0.000001,
      maximum = 1000000.0,
      inlineGroup = signed ? "Hole position" : null,
      inlineAxis,
      validator = (_, value) -> {
        final number:Null<Float> = switch value {
          case Float(v): v;
          case Int(v): v;
          default: null;
        };
        if (number == null || !Math.isFinite(number) || (!signed && number <= 0)) {
          return signed ? "Position must be finite" : "Dimension must be finite and positive";
        }
        return null;
      }
    };
    return PropertyDescriptor(prefix + name, label, PropertyType.Float, () -> {
      final plate = scene.cadSession(id).model as? CadPlateModel
        ?? throw Exception('Expected CadPlateModel for "$id"');
      final values = plate.parameters();
      return PropertyValue.Float(if (name == CadPlateModel.HOLE_DIAMETER) values.holeDiameter
        else if (name == CadPlateModel.HOLE_X) values.holeX else values.holeY);
    }, (_, value) -> {
      final number:Float = switch value {
        case Float(v): v;
        case Int(v): v;
        default: throw label + " requires a number";
      };
      scene.setCadParameter(id, name, number);
    }, options);
  }

  public static function bracketProperty(scene:CadObjectSceneSurface, id:String, key:String, label:String,
      escaping read:(CadBracketModel) -> Float, escaping write:(Float) -> Void, prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {recordHistory = false,
      category = "Geometry",
      unit = "m",
      step = 0.001,
      minimum = 0.000001,
      maximum = 1000000.0,
      validator = (_, value) -> {
        final number:Null<Float> = switch value {
          case Float(v): v;
          case Int(v): v;
          default: null;
        };
        return number == null || !Math.isFinite(number) || number <= 0
          ? "Dimension must be finite and positive" : null;
      }
    };
    return PropertyDescriptor(prefix + key, label, PropertyType.Float, () -> {
      final bracket = scene.cadSession(id).model as? CadBracketModel
        ?? throw Exception('Expected CadBracketModel for "$id"');
      return PropertyValue.Float(read(bracket));
    }, (_, value) -> {
      final number:Float = switch value {
        case Float(v): v;
        case Int(v): v;
        default: throw label + " requires a number";
      };
      write(number);
    }, options);
  }

  public static function extrusionDepthProperty(scene:CadObjectSceneSurface, id:String, featureId:Int,
      prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {recordHistory = false,
      category = "Feature",
      unit = "mm",
      minimum = 0.000001,
      maximum = 1000000.0,
      step = 1.0,
      validator = (_, value) -> {
        final number:Null<Float> = switch value {
          case PropertyValue.Float(next): next;
          case PropertyValue.Int(next): next;
          default: null;
        };
        return (number == null || !Math.isFinite(number) || number <= 0)
          ? "Extrusion depth must be finite and positive" : null;
      }
    };
    return PropertyDescriptor(prefix + "extrusion-depth", "Extrusion depth", PropertyType.Float, () -> {
      final extrusion = scene.cadSession(id).document.featureById(featureId) as? ExtrudeFeature
        ?? throw Exception("selected extrusion is no longer available");
      if (extrusion.amount == null) throw "extrusion has no editable depth parameter";
      return PropertyValue.Float(extrusion.amount.value);
    }, (_, value) -> {
      final depth:Float = switch value {
        case PropertyValue.Float(next): next;
        case PropertyValue.Int(next): next;
        default: throw "Extrusion depth requires a number";
      };
      scene.setExtrusionDepth(id, featureId, depth);
    }, options);
  }

  public static function filletRadiusProperty(scene:CadObjectSceneSurface, id:String, featureId:Int,
      prefix:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {recordHistory = false,
      category = "Feature",
      unit = "mm",
      minimum = 0.000001,
      maximum = 1000000.0,
      step = 0.5,
      validator = (_, value) -> {
        final number:Null<Float> = switch value {
          case PropertyValue.Float(next): next;
          case PropertyValue.Int(next): next;
          default: null;
        };
        return (number == null || !Math.isFinite(number) || number <= 0)
          ? "Fillet radius must be finite and positive" : null;
      }
    };
    return PropertyDescriptor(prefix + "fillet-radius", "Fillet radius", PropertyType.Float, () -> {
      final fillet = scene.cadSession(id).document.featureById(featureId) as? FilletFeature
        ?? throw Exception("selected fillet is no longer available");
      return PropertyValue.Float(fillet.radius.value);
    }, (_, value) -> {
      final radius:Float = switch value {
        case PropertyValue.Float(next): next;
        case PropertyValue.Int(next): next;
        default: throw "Fillet radius requires a number";
      };
      scene.setFilletRadius(id, featureId, radius);
    }, options);
  }

  public static function appendSheetProperties(scene:CadObjectSceneSurface, result:Array<PropertyDescriptor>,
      id:String, prefix:String):Void {
    final selected = scene.selectedCadFeature(id);
    final base = selected as? SheetBaseFeature;
    final flange = selected as? SheetEdgeFlangeFeature;
    final fields:Array<{name:String, label:String, unit:String}> = [];
    if (base != null) fields.push({name: "sheet.thickness", label: "Sheet thickness", unit: "mm"});
    if (flange != null) {
      fields.push({name: "sheet.length", label: "Flange length", unit: "mm"});
      fields.push({name: "sheet.angle", label: "Bend angle", unit: "deg"});
      if (!flange.useMaterialRadius) fields.push({name: "sheet.radius", label: "Inner bend radius", unit: "mm"});
      for (field in [
        {name: "offset", label: "Flange offset"},
        {name: "gap1", label: "Start gap"},
        {name: "gap2", label: "End gap"},
        {name: "extend1", label: "Start extension"},
        {name: "extend2", label: "End extension"}
      ]) {
        fields.push({name: "sheet." + field.name, label: field.label, unit: "mm"});
      }
    }
    if (selected == null || !selected.active) return;
    final featureId = selected.id.toInt();
    final sheet = selected as? SheetFeature;
    if (sheet != null) {
      final viewSettings = PropertyDescriptorOptions {category = "Sheet metal", recordHistory = false};
      result.push(PropertyDescriptor(prefix + "sheet.flat-view", "Flat pattern",
        PropertyType.Bool, () -> PropertyValue.Bool(scene.cadSession(id).sheetFlatView), (_, value) -> {
          final flat = switch value {
            case Bool(v): v;
            default: throw "Flat pattern requires a boolean";
          };
          scene.setCadSheetFlatView(id, flat);
        }, viewSettings));
    }
    for (field in fields) {
      final entry = field;
      final isDegrees = entry.unit == "deg";
      final settings = PropertyDescriptorOptions {category = "Sheet metal", unit = entry.unit, recordHistory = false};
      result.push(PropertyDescriptor(prefix + entry.name, entry.label, PropertyType.Float, () -> {
        final current = scene.cadSession(id).document.featureById(featureId);
        if (current == null) throw "The sheet feature is no longer available";
        final raw = current.parameter(entry.name).value;
        return PropertyValue.Float(isDegrees ? Radians.of(raw).toDegrees().value : raw);
      }, (_, value) -> {
        final number:Float = switch value {
          case Float(v): v;
          case Int(v): v;
          default: throw "A sheet dimension requires a number";
        };
        scene.setCadFeatureParameter(id, featureId, entry.name,
          isDegrees ? Degrees.of(number).toRadians().value : number);
      }, settings));
    }
  }

  public static function appendSketchDraftProperties(scene:CadObjectSceneSurface, result:Array<PropertyDescriptor>,
      objectId:String, draft:CadSketchEditSession, prefix:String):Void {
    final authored = draft.sketch.snapshot();
    for (point in authored.points()) {
      final pointId = point.id;
      final group = "Point " + pointId;
      result.push(sketchDraftNumberProperty(prefix + "sketch-point-" + pointId + "-x",
        "Point " + pointId + " X", authored.units,
        false, () -> sketchPoint(scene, objectId, pointId).x, value -> editSketchDraft(scene, sketch -> {
          final current = sketchPoint(scene, objectId, pointId);
          sketch.replacePoint(SketchPoint(pointId, value, current.y));
        }), {group: group, axis: "X"}));
      result.push(sketchDraftNumberProperty(prefix + "sketch-point-" + pointId + "-y",
        "Point " + pointId + " Y", authored.units,
        false, () -> sketchPoint(scene, objectId, pointId).y, value -> editSketchDraft(scene, sketch -> {
          final current = sketchPoint(scene, objectId, pointId);
          sketch.replacePoint(SketchPoint(pointId, current.x, value));
        }), {group: group, axis: "Y"}));
    }
    for (constraint in authored.constraints()) {
      if (!SketchConstraint.isDimension(constraint.kind)) continue;
      final constraintId = constraint.id;
      final unit = constraint.kind == "angle" ? "rad" : authored.units;
      final positive = constraint.kind != "angle";
      if (constraint.reference) {
        // A reference dimension shows what the solved sketch measures; it cannot be edited.
        result.push(sketchDraftNumberProperty(prefix + "sketch-dimension-" + constraintId,
          "Reference " + constraintId, unit, false,
          () -> measuredDimension(scene, objectId, constraintId), null));
      } else {
        result.push(sketchDraftNumberProperty(prefix + "sketch-dimension-" + constraintId,
          "Dimension " + constraintId, unit, positive,
          () -> sketchConstraint(scene, objectId, constraintId).value,
          value -> editSketchDraft(scene,
          sketch -> sketch.replaceConstraint(sketchConstraint(scene, objectId, constraintId).withValue(value)))));
      }
      result.push(sketchReferenceProperty(scene, objectId, prefix + "sketch-dimension-" + constraintId + "-reference",
        constraintId));
    }
  }

  /** A reference dimension's measured value in the draft's solution (its stored value until it has one). */
  static function measuredDimension(scene:CadObjectSceneSurface, objectId:String, constraintId:String):Float {
    final solution = scene.sketchControllerRef().solution();
    if (solution != null) {
      try return solution.measured(constraintId) catch (_:Exception) {
        // The solution has no measurement for it yet: the stored value stands.
      }
    }
    return sketchConstraint(scene, objectId, constraintId).value;
  }

  /**
   * Whether a dimension is a reference (measured) one. Made driving again, it takes its measured value, so the
   * sketch does not jump.
   */
  static function sketchReferenceProperty(scene:CadObjectSceneSurface, objectId:String, key:String,
      constraintId:String):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Sketch draft", recordHistory = false};
    return PropertyDescriptor(key, "Reference " + constraintId + " (measured)",
      PropertyType.Bool, () -> PropertyValue.Bool(sketchConstraint(scene, objectId, constraintId).reference),
      (_, value) -> switch value {
        case PropertyValue.Bool(reference):
          final current = sketchConstraint(scene, objectId, constraintId);
          if (current.reference == reference) return;
          final measured = reference ? current.value : measuredDimension(scene, objectId, constraintId);
          editSketchDraft(scene, sketch -> sketch.replaceConstraint(current.withValue(measured)
            .asReference(reference)));
        default:
          throw "A reference setting must be boolean";
      }, options);
  }

  /** A sketch draft number; without `write` it is read-only. */
  static function sketchDraftNumberProperty(key:String, label:String, unit:String, positive:Bool,
      escaping read:() -> Float, escaping write:Null<(Float) -> Void>,
      ?inlineSlot:{final group:String, final axis:String}):PropertyDescriptor {
    final options = PropertyDescriptorOptions {category = "Sketch draft",
      recordHistory = false,
      readOnly = write == null,
      unit,
      minimum = positive ? 0.000001 : null,
      step = 0.1,
      inlineGroup = inlineSlot?.group,
      inlineAxis = inlineSlot?.axis,
      validator = (_, value) -> {
        final number:Null<Float> = switch value {
          case PropertyValue.Float(next): next;
          case PropertyValue.Int(next): next;
          default: null;
        };
        return if (number == null || !Math.isFinite(number) || (positive && number <= 0))
          (if (positive) "Value must be finite and positive" else "Value must be finite")
          else null;
      }
    };
    return PropertyDescriptor(key, label, PropertyType.Float, () -> PropertyValue.Float(read()), (_, value) -> {
      final number:Float = switch value {
        case PropertyValue.Float(next): next;
        case PropertyValue.Int(next): next;
        default: throw "Sketch values must be numeric";
      };
      if (!Math.isFinite(number) || (positive && number <= 0)) {
        throw (positive ? "Value must be finite and positive" : "Value must be finite");
      }
      final apply = write;
      if (apply == null) throw "This value is measured, not edited";
      apply(number);
    }, options);
  }

  static function sketchPoint(scene:CadObjectSceneSurface, objectId:String, id:String):SketchPoint {
    final draft = scene.activeSketchEditFor(objectId);
    if (draft == null) throw "Sketch draft is no longer active";
    for (point in draft.sketch.snapshot().points()) {
      if (point.id == id) return point;
    }
    throw "Sketch draft point no longer exists: " + id;
  }

  static function sketchConstraint(scene:CadObjectSceneSurface, objectId:String, id:String):SketchConstraint {
    final draft = scene.activeSketchEditFor(objectId);
    if (draft == null) throw "Sketch draft is no longer active";
    for (constraint in draft.sketch.snapshot().constraints()) {
      if (constraint.id == id) return constraint;
    }
    throw "Sketch draft constraint no longer exists: " + id;
  }

  static function editSketchDraft(scene:CadObjectSceneSurface, change:(ConstrainedSketch) -> Void):Void
    scene.sketchControllerRef().edit(change);
}
