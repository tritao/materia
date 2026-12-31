package materia.machine.extrusion.ui;

import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import app.core.ui.SceneSurface;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadObjectKindProvider;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.machine.extrusion.ExtrusionComponents;
import materia.project.scene.SceneObjectData;

/** Authored library parts retain their recipe and use scene-level history. */
class ExtrusionObjectKind implements CadObjectKindProvider {
  public static inline final KIND = ExtrusionComponents.SCENE_KIND;

  public function new() {}
  public function id():String return KIND;
  public function addSection():String return "CAD";
  public function addLabel():String return "Extrusion library…";
  public function addCommand():String return "extrusion.browse";
  public function isCad():Bool return true;
  public function supportsFaceHover():Bool return true;
  public function supportsEdgeHover():Bool return true;
  public function hasGeneratedGeometry():Bool return false;
  public function supportsSketchEdit():Bool return false;
  public function isPrimitive():Bool return false;
  public function showsDimensions():Bool return false;

  public function commands(surface:SceneSurface, id:String):Array<String> {
    final scene = ExtrusionSceneSurfaces.of(surface);
    if (scene == null) return [];
    if (scene.extrusionPlacementRef().isMounted(id)) return ["extrusion.detach"];
    final model = scene.cadModelFor(id) as? CadExtrusionModel
      ?? throw Exception('Expected CadExtrusionModel for "$id"');
    return (model.component() is materia.machine.extrusion.ExtrusionAccessory) ? ["extrusion.mount-selected"] : [];
  }

  public function createDefaultRecord(id:String):SceneObjectData throw "Choose a part in the extrusion library";

  public function createCadSession(graph:Null<String>,
      width:Float, height:Float, depth:Float):Null<CadDocumentSession> {
    if (graph == null) throw "Extrusion library object has no recipe graph";
    final model = CadExtrusionModel.open(graph);
    try return CadDocumentSession(model) catch (error:Exception) {
      model.close();
      throw error;
    }
  }

  public function properties(surface:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor> {
    final scene = ExtrusionSceneSurfaces.of(surface);
    if (scene == null) return surface.commonProperties(id, prefix, []);
    final result:Array<PropertyDescriptor> = [];
    final model = scene.cadModelFor(id) as? CadExtrusionModel
      ?? throw Exception('Expected CadExtrusionModel for "$id"');
    CadExtrusionModel.appendSupplierProperties(model, prefix,
      model.supplierHardware() != null ? "Pinned supplier hardware CAD and nominal mounting frames"
      : "Verified nominal supplier profile section",
      result);
    if (model.length() != null) {
      final options = PropertyDescriptorOptions {
        category = "Extrusion",
        unit = "mm",
        minimum = 0.001,
        recordHistory = false
      }; // setExtrusionLength owns one scene edit.
      options.validator = (_, value) -> switch value {
        case PropertyValue.Float(v): Math.isFinite(v) && v > 0 ? null : "Enter a positive cut length";
        default: "Cut length requires a number";
      };
      result.push(PropertyDescriptor(prefix + "cut-length", "Cut length", PropertyType.Float, () -> {
        final m = scene.cadModelFor(id) as? CadExtrusionModel
          ?? throw Exception('Expected CadExtrusionModel for "$id"');
        final length = m.length();
        if (length == null) throw "This accessory has no cut length";
        return PropertyValue.Float(length);
      }, (_, value) -> switch value {
        case PropertyValue.Float(v): scene.setExtrusionLength(id, v);
        default: throw "Cut length requires a number";
      }, options));
    }
    final component = model.component();
    final member = component as? materia.machine.extrusion.ExtrusionMember;
    if (member != null) {
      if (materia.machine.extrusion.SupplierExtrusions.has(member.section.spec.designation)) {
        final source = materia.machine.extrusion.SupplierSectionData.info(member.section.spec.designation);
        final info = PropertyDescriptorOptions {category = "Extrusion", readOnly = true};
        result.push(PropertyDescriptor(prefix + "source", "Geometry source", PropertyType.Text,
          () -> PropertyValue.Text(source.cadUrl), (_, _) -> {}, info));
        result.push(PropertyDescriptor(prefix + "verification", "Verification", PropertyType.Text,
          () -> PropertyValue.Text("Nominal CAD section · checked " + source.checkedDate
          + "; alloy, tolerances and load capacity unverified"), (_, _) -> {}, info));
      }
    }
    final hardware = model.supplierHardware();
    if (hardware != null) {
      final source = materia.machine.extrusion.SupplierHardware.info(hardware.productId);
      final info = PropertyDescriptorOptions {category = "Extrusion", readOnly = true};
      result.push(PropertyDescriptor(prefix + "hardware-source", "Geometry source", PropertyType.Text,
        () -> PropertyValue.Text(source.cadUrl), (_, _) -> {}, info));
      result.push(PropertyDescriptor(prefix + "hardware-verification", "Verification", PropertyType.Text,
        () -> PropertyValue.Text("Pinned nominal CAD and mounting references · checked 2026-10-16; " + source.notice
        + "; physical fit, material and load capacity unverified"), (_, _) -> {}, info));
    }
    final mate = model.slotMate();
    if (mate != null) {
      final currentMate = mate;
      final info = PropertyDescriptorOptions {category = "Extrusion", readOnly = true};
      result.push(PropertyDescriptor(prefix + "slot-mate", "Attachment", PropertyType.Text, () -> {
        final current = scene.extrusionPlacementRef().mate(id);
        return PropertyValue.Text(if (current == null) "Detached" else current.parent
          + (if (current.end != null)(if (current.end == 0) " · start end" else " · finish end") else " · face "
          + current.face + " · slot " + current.slot));
      }, (_, _) -> {}, info));
      result.push(PropertyDescriptor(prefix + "mount-status", "Mount status", PropertyType.Text, () -> {
        final diagnostics = scene.extrusionPlacementRef().diagnostics;
        return PropertyValue.Text(if (diagnostics.length == 0)
          (if (currentMate.end == null) "Fixed to slot" else "Fixed to end") else diagnostics.join("; "));
      }, (_, _) -> {}, info));
      if (currentMate.end == null) {
        final position = PropertyDescriptorOptions {category = "Extrusion", unit = "mm", recordHistory = false};
        result.push(PropertyDescriptor(prefix + "slot-distance", "Distance from start", PropertyType.Float, () -> {
          final current = scene.extrusionPlacementRef().mate(id);
          return PropertyValue.Float(current?.distance ?? 0);
        }, (_, value) -> switch value {
          case PropertyValue.Float(v): scene.setExtrusionSlotDistance(id, v);
          default: throw "Slot position requires a number";
        }, position));
      }
    }
    return surface.commonProperties(id, prefix, result);
  }
}
