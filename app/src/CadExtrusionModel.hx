package app;

import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.ElementReference;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.features.DefinitionOutputFeature;
import machinekit.document.MachineKitRecipes;
import machinekit.extrusion.ExtrusionLibrary;
import materia.project.FileAccess;
import std.fs.Files;

/** One self-contained extrusion-library occurrence, persisted as an editable recipe graph. */
class CadExtrusionModel extends CadImportedModel {
  public function new(document:Document) super(document);
  static inline var HARDWARE = "machinekit.extrusion.supplier-hardware";
  var hardwareCache:Null<machinekit.extrusion.SupplierHardware>;

  public static function createSupplierHardware(path:String, id:String):CadExtrusionModel {
    var text = FileAccess.readText(path);
    machinekit.extrusion.SupplierHardware.verify(id, text);
    var document = new Document();
    try {
      document.setOutput(document.add(new cadkit.parametric.features.ImportedShapeFeature(text)));
      document.recompute();
      var result = new CadExtrusionModel(document);
      result.setSupplierProduct(machinekit.catalog.MotedisCatalog.product(id));
      var metadata = document.createObject("Verified supplier hardware");
      metadata.setProperty(cadkit.parametric.TypedProperty.text(HARDWARE, id));
      result.component();
      document.clearHistory();
      return result;
    } catch (failure:Exception) {
      document.close();
      throw failure;
    }
  }

  function hardwareOwner():Null<cadkit.parametric.Element> {
    for (element in document.allElements()) if (element.property(HARDWARE) != null) return element;
    return null;
  }

  public function supplierHardware():Null<machinekit.extrusion.SupplierHardware> {
    var owner = hardwareOwner();
    if (owner == null) return null;
    var marker = owner.property(HARDWARE);
    if (marker == null) throw "Supplier hardware marker is missing";
    var id = cast(marker.value, String), product = supplierProduct();
    if (product == null || product.id != id || document.featureCount() != 1
      || !(document.featureAt(0) is cadkit.parametric.features.ImportedShapeFeature)
      || document.outputFeature() != document.featureAt(0) || !document.featureAt(0).active)
      throw "Verified supplier hardware graph or identity was changed";
    var source = cast(document.featureAt(0), cadkit.parametric.features.ImportedShapeFeature);
    var cached = hardwareCache;
    if (cached == null || cached.productId != id || cached.stepText != source.stepText) {
      cached = new machinekit.extrusion.SupplierHardware(id, source.stepText);
      hardwareCache = cached;
    }
    return cached;
  }

  function mateOwner():cadkit.parametric.Element {
    var owner = hardwareOwner();
    return owner == null ? instance() : owner;
  }

  public static function create(partId:String, length:Float):CadExtrusionModel {
    var document = new Document();
    try {
      var instance = new ExtrusionLibrary(document).insert(partId, length);
      document.setOutput(document.add(new DefinitionOutputFeature(new ElementReference(document.id, instance.id),
        "body")));
      document.recompute();
      document.clearHistory();
      var result = new CadExtrusionModel(document);
      var supplier = machinekit.catalog.MotedisCatalog.productForPartId(partId);
      if (supplier != null) result.setSupplierProduct(supplier);
      document.clearHistory();
      return result;
    } catch (error:Exception) {
      MachineKitRecipes.forget(document);
      document.close();
      throw error;
    }
  }

  public static function open(graph:String):CadExtrusionModel {
    MachineKitRecipes.register();
    var document = DocumentCodec.decode(graph);
    try {
      var result = new CadExtrusionModel(document);
      if (result.supplierHardware() == null) {
        var type = document.definition(result.instance().definitionId).recipe;
        if (!type.startsWith("machinekit.extrusion.")) throw "Not an extrusion library recipe";
      }
      result.slotMate();
      return result;
    } catch (error:Exception) {
      MachineKitRecipes.forget(document);
      document.close();
      throw error;
    }
  }

  public function instance():InstanceElement {
    var instances = [for (element in document.allElements()) if (element.kind == "instance") element];
    if (instances.length != 1) throw "Extrusion object requires exactly one component occurrence";
    return cast(instances[0], InstanceElement);
  }

  static inline var SLOT_MATE = "machinekit.extrusion.slot-mate";

  public function slotMate():Null<machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate> {
    var property = mateOwner().property(SLOT_MATE);
    if (property == null) return null;
    return machinekit.extrusion.ExtrusionMount.decode(cast(property.value, String));
  }

  public function setSlotMate(mate:Null<machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate>):Void {
    if (mate == null) mateOwner().removeProperty(SLOT_MATE);
    else mateOwner().setProperty(cadkit.parametric.TypedProperty.text(SLOT_MATE,
      machinekit.extrusion.ExtrusionMount.encode(mate)));
  }

  public function component():machinekit.component.MachineComponent {
    var hardware = supplierHardware();
    return hardware == null ? MachineKitRecipes.component(instance()) : hardware;
  }

  public function length():Null<Float> {
    if (supplierHardware() != null) return null;
    var instance = instance();
    return document.definition(instance.definitionId).recipe == "machinekit.extrusion.member"
      ? instance.resolved("length") : null;
  }

  public function setLength(value:Float):Void {
    if (length() == null || !Math.isFinite(value) || value <= 0) throw "Cut length must be finite and positive";
    var transaction = document.beginTransaction();
    try {
      instance().setOverride("length", value, "mm");
      document.recompute();
      transaction.commit();
    } catch (failure:Exception) {
      transaction.cancel();
      try document.recompute() catch (_:Exception) {
        // `failure` is what is reported; the parameters are back to what they were.
      }
      throw failure;
    }
  }

  override public function setSceneDimensions(width:Float, height:Float, depth:Float):Void
    throw "Edit the component's cut length instead of scaling its section";

  override public function close():Void {
    MachineKitRecipes.forget(document);
    super.close();
  }
}
