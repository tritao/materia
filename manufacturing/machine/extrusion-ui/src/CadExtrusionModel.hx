package materia.machine.extrusion.ui;

import materia.cad.ui.CadImportedModel;

import materia.cad.parametric.Document;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.features.DefinitionOutputFeature;
import materia.cad.scene.CadGraphSnapshot;
import materia.cad.scene.CadSessionModel;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.machine.document.MachineKitRecipes;
import materia.machine.extrusion.ExtrusionLibrary;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.JsonText;
import std.fs.Files;

/** One self-contained extrusion-library occurrence, persisted as an editable recipe graph. */
class CadExtrusionModel extends CadImportedModel {
  static inline final PRODUCT = "supplier.motedis.product";
  static inline final HARDWARE = "machinekit.extrusion.supplier-hardware";
  var hardwareCache:Null<materia.machine.extrusion.SupplierHardware>;

  public function new(document:Document) super(document);

  public static function writeSupplierProduct(model:CadImportedModel,
      product:materia.machine.catalog.MotedisCatalog.MotedisProduct):Void
    model.setMetadataText(PRODUCT, std.json.Json.print(CanonicalJson.toJsonValue({version: 1, product: product})),
      "Supplier product identity");

  public static function readSupplierProduct(model:CadImportedModel):Null<materia.machine.catalog.MotedisCatalog.MotedisProduct> {
    final text = model.metadataText(PRODUCT);
    if (text == null) return null;
    final payload = JsonText.parse(text, "the supplier identity snapshot").asObject();
    if (payload == null || payload.int("version") != 1) throw "Unsupported supplier identity snapshot";
    final product = payload.object("product");
    final sku = product?.string("sku");
    if (product == null || sku == null || product.string("id") != "motedis:" + sku)
      throw "Invalid supplier identity snapshot";
    return materia.machine.catalog.MotedisProductCodec
      .decode(CanonicalJson.fromJson(std.json.JsonValue.Object(product)));
  }

  /** Appends read-only supplier metadata rows for imported STEP or supplier extrusion models. */
  public static function appendSupplierProperties(model:CadSessionModel, prefix:String, correspondence:String,
      result:Array<PropertyDescriptor>):Void {
    if (!(model is CadImportedModel)) return;
    final product = readSupplierProduct(model);
    if (product == null) return;
    final supplierOptions = PropertyDescriptorOptions {category = "Supplier", readOnly = true};
    function field(key:String, label:String, text:String):Void result.push(PropertyDescriptor(prefix + key, label,
      PropertyType.Text, () -> PropertyValue.Text(text), (_, _) -> {}, supplierOptions));
    field("supplier-sku", "Motedis SKU", product.sku);
    field("supplier-article", "Article number", product.articleNumber);
    field("supplier-url", "Product page", product.productUrl);
    field("supplier-cad", "CAD correspondence", correspondence);
  }

  public function setSupplierProduct(product:materia.machine.catalog.MotedisCatalog.MotedisProduct):Void
    writeSupplierProduct(this, product);

  public function supplierProduct():Null<materia.machine.catalog.MotedisCatalog.MotedisProduct>
    return readSupplierProduct(this);

  public static function createSupplierHardware(path:String, id:String):CadExtrusionModel {
    final text = FileAccess.readText(path);
    materia.machine.extrusion.SupplierHardware.verify(id, text);
    final document = Document();
    try {
      document.setOutput(document.add(materia.cad.parametric.features.ImportedShapeFeature(text)));
      document.recompute();
      final result = CadExtrusionModel(document);
      result.setSupplierProduct(materia.machine.catalog.MotedisCatalog.product(id));
      final metadata = document.createObject("Verified supplier hardware");
      metadata.setProperty(materia.cad.parametric.TypedProperty.text(HARDWARE, id));
      result.component();
      document.clearHistory();
      return result;
    } catch (failure:Exception) {
      document.close();
      throw failure;
    }
  }

  function hardwareOwner():Null<materia.cad.parametric.Element> {
    for (element in document.allElements()) {
      if (element.property(HARDWARE) != null) return element;
    }
    return null;
  }

  public function supplierHardware():Null<materia.machine.extrusion.SupplierHardware> {
    final owner = hardwareOwner();
    if (owner == null) return null;
    final marker = owner.property(HARDWARE);
    if (marker == null) throw "Supplier hardware marker is missing";
    final id = marker.value.asString();
    final product = supplierProduct();
    final source = document.featureCount() == 1
      ? document.featureAt(0) as? materia.cad.parametric.features.ImportedShapeFeature : null;
    if (product == null || product.id != id || source == null || document.outputFeature() != source || !source.active)
      throw "Verified supplier hardware graph or identity was changed";
    var cached = hardwareCache;
    if (cached == null || cached.productId != id || cached.stepText != source.stepText) {
      cached = materia.machine.extrusion.SupplierHardware(id, source.stepText);
      hardwareCache = cached;
    }
    return cached;
  }

  function mateOwner():materia.cad.parametric.Element {
    final owner = hardwareOwner();
    return owner ?? instance();
  }

  public static function create(partId:String, length:Float):CadExtrusionModel {
    final document = Document();
    try {
      final instance = ExtrusionLibrary(document).insert(partId, length);
      document.setOutput(document.add(DefinitionOutputFeature(ElementReference(document.id, instance.id),
        "body")));
      document.recompute();
      document.clearHistory();
      final result = CadExtrusionModel(document);
      final supplier = materia.machine.extrusion.SupplierExtrusions.productForPartId(partId);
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
    materia.machine.extrusion.ExtrusionComponents.registerDefault();
    MachineKitRecipes.register();
    final document = CadGraphSnapshot.decode(graph);
    try {
      final result = CadExtrusionModel(document);
      if (result.supplierHardware() == null) {
        final type = document.definition(result.instance().definitionId).recipe;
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
    final instances = [for (element in document.allElements()) if (element is InstanceElement) element];
    if (instances.length != 1) throw "Extrusion object requires exactly one component occurrence";
    return instances[0];
  }

  static inline final SLOT_MATE = "machinekit.extrusion.slot-mate";

  public function slotMate():Null<materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate> {
    final property = mateOwner().property(SLOT_MATE);
    if (property == null) return null;
    return materia.machine.extrusion.ExtrusionMount.decode(property.value.asString());
  }

  public function setSlotMate(mate:Null<materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate>):Void {
    if (mate == null) mateOwner().removeProperty(SLOT_MATE);
    else mateOwner().setProperty(materia.cad.parametric.TypedProperty.text(SLOT_MATE,
      materia.machine.extrusion.ExtrusionMount.encode(mate)));
  }

  public function component():materia.machine.component.MachineComponent {
    final hardware = supplierHardware();
    return hardware ?? MachineKitRecipes.component(instance());
  }

  public function length():Null<Float> {
    if (supplierHardware() != null) return null;
    final instance = instance();
    return document.definition(instance.definitionId).recipe == "machinekit.extrusion.member"
      ? instance.resolved("length") : null;
  }

  public function setLength(value:Float):Void {
    if (length() == null || !Math.isFinite(value) || value <= 0) throw "Cut length must be finite and positive";
    final transaction = document.beginTransaction();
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
