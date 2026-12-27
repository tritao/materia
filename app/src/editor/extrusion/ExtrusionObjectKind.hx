package app.editor.extrusion;

import app.cad.CadDocumentSession;
import app.cad.CadExtrusionModel;
import app.editor.cad.CadObjectKinds;
import app.ui.EditorScene;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import projectkit.scene.SceneObjectData;

/** Authored library parts retain their recipe and use scene-level history. */
class ExtrusionObjectKind implements ObjectKindProvider {
  public static inline final KIND = "cad-extrusion-library";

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

  public function commands(scene:EditorScene, id:String):Array<String> {
    if (scene.extrusionPlacement.isMounted(id)) return ["extrusion.detach"];
    final model = scene.cadSession(id).model as? CadExtrusionModel
      ?? throw new Exception('Expected CadExtrusionModel for "$id"');
    return (model.component() is machinekit.extrusion.ExtrusionAccessory) ? ["extrusion.mount-selected"] : [];
  }

  public function createDefaultRecord(id:String):SceneObjectData throw "Choose a part in the extrusion library";

  public function createCadSession(graph:Null<String>,
      width:Float, height:Float, depth:Float):Null<CadDocumentSession> {
    if (graph == null) throw "Extrusion library object has no recipe graph";
    var model = CadExtrusionModel.open(graph);
    try return new CadDocumentSession(model) catch (error:Exception) {
      model.close();
      throw error;
    }
  }

  public function properties(scene:EditorScene, id:String, prefix:String):Array<PropertyDescriptor> {
    var result:Array<PropertyDescriptor> = [];
    var model = scene.cadSession(id).model as? CadExtrusionModel
      ?? throw new Exception('Expected CadExtrusionModel for "$id"');
    CadObjectKinds.appendSupplierProperties(scene, id, prefix,
      model.supplierHardware() != null ? "Pinned supplier hardware CAD and nominal mounting frames"
      : "Verified nominal supplier profile section",
      result);
    if (model.length() != null) {
      var options = new PropertyDescriptorOptions {
        category = "Extrusion",
        unit = "mm",
        minimum = 0.001,
        recordHistory = false
      }; // setExtrusionLength owns one scene edit.
      options.validator = (_, value) -> switch value {
        case PropertyValue.Float(v): Math.isFinite(v) && v > 0 ? null : "Enter a positive cut length";
        default: "Cut length requires a number";
      };
      result.push(new PropertyDescriptor(prefix + "cut-length", "Cut length", PropertyType.Float, () -> {
        var m = scene.cadSession(id).model as? CadExtrusionModel
          ?? throw new Exception('Expected CadExtrusionModel for "$id"');
        var length = m.length();
        if (length == null) throw "This accessory has no cut length";
        return PropertyValue.Float(length);
      }, (_, value) -> switch value {
        case PropertyValue.Float(v): scene.setExtrusionLength(id, v);
        default: throw "Cut length requires a number";
      }, options));
    }
    var component = model.component();
    final member = component as? machinekit.extrusion.ExtrusionMember;
    if (member != null) {
      if (machinekit.extrusion.SupplierExtrusions.has(member.section.spec.designation)) {
        var source = machinekit.extrusion.SupplierSectionData.info(member.section.spec.designation);
        var info = new PropertyDescriptorOptions {category = "Extrusion", readOnly = true};
        result.push(new PropertyDescriptor(prefix + "source", "Geometry source", PropertyType.Text,
          () -> PropertyValue.Text(source.cadUrl), (_, _) -> {}, info));
        result.push(new PropertyDescriptor(prefix + "verification", "Verification", PropertyType.Text,
          () -> PropertyValue.Text("Nominal CAD section · checked " + source.checkedDate
          + "; alloy, tolerances and load capacity unverified"), (_, _) -> {}, info));
      }
    }
    var hardware = model.supplierHardware();
    if (hardware != null) {
      var source = machinekit.extrusion.SupplierHardware.info(hardware.productId);
      var info = new PropertyDescriptorOptions {category = "Extrusion", readOnly = true};
      result.push(new PropertyDescriptor(prefix + "hardware-source", "Geometry source", PropertyType.Text,
        () -> PropertyValue.Text(source.cadUrl), (_, _) -> {}, info));
      result.push(new PropertyDescriptor(prefix + "hardware-verification", "Verification", PropertyType.Text,
        () -> PropertyValue.Text("Pinned nominal CAD and mounting references · checked 2026-10-16; " + source.notice
        + "; physical fit, material and load capacity unverified"), (_, _) -> {}, info));
    }
    var mate = model.slotMate();
    if (mate != null) {
      final currentMate = mate;
      var info = new PropertyDescriptorOptions {category = "Extrusion", readOnly = true};
      result.push(new PropertyDescriptor(prefix + "slot-mate", "Attachment", PropertyType.Text, () -> {
        var current = scene.extrusionPlacement.mate(id);
        return PropertyValue.Text(current == null ? "Detached" : current.parent
          + (current.end != null ? (current.end == 0 ? " · start end" : " · finish end")
          : " · face " + current.face + " · slot " + current.slot));
      }, (_, _) -> {}, info));
      result.push(new PropertyDescriptor(prefix + "mount-status", "Mount status", PropertyType.Text, () -> {
        var diagnostics = scene.extrusionPlacement.diagnostics;
        return PropertyValue.Text(diagnostics.length == 0
          ? currentMate.end == null ? "Fixed to slot" : "Fixed to end" : diagnostics.join("; "));
      }, (_, _) -> {}, info));
      if (currentMate.end == null) {
        var position = new PropertyDescriptorOptions {category = "Extrusion", unit = "mm", recordHistory = false};
        result.push(new PropertyDescriptor(prefix + "slot-distance", "Distance from start", PropertyType.Float, () -> {
          var current = scene.extrusionPlacement.mate(id);
          return PropertyValue.Float(current?.distance ?? 0);
        }, (_, value) -> switch value {
          case PropertyValue.Float(v): scene.setExtrusionSlotDistance(id, v);
          default: throw "Slot position requires a number";
        }, position));
      }
    }
    return ScenePropertyProvider.common(scene, id, prefix, result);
  }
}
