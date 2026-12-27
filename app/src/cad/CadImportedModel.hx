package app.cad;

import cadkit.Shape;
import cadkit.parametric.Document;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.features.ImportedShapeFeature;
import cadkit.scene.CadCollisionBounds;
import cadkit.scene.CadGraphSnapshot;
import cadkit.scene.CadModelDimensions;
import cadkit.scene.CadModelTopology;
import cadkit.scene.CadSceneGeometry;
import cadkit.scene.CadSessionModel;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.JsonText;
import nativekit.scene.GeometryData;

/** Adapter for a self-contained STEP-import feature graph in an editor session. */
class CadImportedModel implements CadSessionModel {
  public final document:Document;
  var lastTessellationSeconds:Float = 0;
  var lastGeometryConversionSeconds:Float = 0;

  public function new(document:Document) this.document = document;

  public static function create(path:String):CadImportedModel {
    final stepText = FileAccess.readText(path);
    final document = Document();
    try {
      document.setOutput(document.add(ImportedShapeFeature(stepText)));
      document.recompute();
      return CadImportedModel(document);
    } catch (error:Exception) {
      document.close();
      throw error;
    }
  }

  public static function decode(graph:String):CadImportedModel return CadImportedModel(CadGraphSnapshot.decode(graph));

  static inline final PRODUCT = "supplier.motedis.product";

  public function setSupplierProduct(product:machinekit.catalog.MotedisCatalog.MotedisProduct):Void {
    final element = document.createObject("Supplier product identity");
    element.setProperty(cadkit.parametric.TypedProperty.text(PRODUCT,
      std.json.Json.print(CanonicalJson.toJsonValue({version: 1, product: product}))));
  }

  public function supplierProduct():Null<machinekit.catalog.MotedisCatalog.MotedisProduct> {
    for (element in document.allElements()) {
      final property = element.property(PRODUCT);
      if (property != null) {
        final payload = JsonText.parse(property.value.asString(), "the supplier identity snapshot").asObject();
        if (payload == null || payload.int("version") != 1) throw "Unsupported supplier identity snapshot";
        final product = payload.object("product");
        final sku = product?.string("sku");
        if (product == null || sku == null || product.string("id") != "motedis:" + sku)
          throw "Invalid supplier identity snapshot";
        return machinekit.catalog.MotedisProductCodec
          .decode(CanonicalJson.fromJson(std.json.JsonValue.Object(product)));
      }
    }
    return null;
  }

  public function getDocument():Document return document;

  public function encode():String return CadGraphSnapshot.encode(document);

  public function close():Void document.close();

  public function geometryFor(source:Shape, ?preview:Bool):GeometryData {
    final started = std.time.Clock.unixTime();
    var mesh:cadkit.Mesh;
    try {
      mesh = source.tessellate(preview == true ? 0.5 : 0.1, preview == true ? 0.75 : 0.35);
      lastTessellationSeconds = std.time.Clock.unixTime() - started;
    } catch (error:Exception) {
      lastTessellationSeconds = std.time.Clock.unixTime() - started;
      throw error;
    }
    final conversionStarted = std.time.Clock.unixTime();
    try {
      final result = CadSceneGeometry.fromMesh(mesh, source);
      lastGeometryConversionSeconds = std.time.Clock.unixTime() - conversionStarted;
      return result;
    } catch (error:Exception) {
      lastGeometryConversionSeconds = std.time.Clock.unixTime() - conversionStarted;
      throw error;
    }
  }

  public function collisionBoundsFor(source:Shape):CadCollisionBounds return CadCollisionBounds.fromKernelBounds(source.bounds(),
    CadSceneGeometry.METRES_PER_MILLIMETRE);

  public function tessellationSeconds():Float return lastTessellationSeconds;

  public function geometryConversionSeconds():Float return lastGeometryConversionSeconds;

  public function sceneDimensions():CadModelDimensions {
    return CadSceneGeometry.dimensionsOf(document.result());
  }

  public function setSceneDimensions(width:Float,
      height:Float,
      depth:Float):Void throw "Imported STEP geometry has fixed dimensions; edit it with authored features";

  public function featureNames():Array<String> return [for (index in 0
    ...document.featureCount()) if (document.featureAt(index).active) document.featureAt(index).serializationType()];

  public function faceFingerprint(index:Int):TopologyFingerprint return CadModelTopology.faceFingerprint(document.result(),
    index);

  public function remapFace(fingerprint:TopologyFingerprint):Int return CadModelTopology.remapFace(document.result(),
    fingerprint);

  public function exportStep(path:String):Void document.result().exportStep(path);
}
