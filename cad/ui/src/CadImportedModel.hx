package materia.cad.ui;

import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.features.ImportedShapeFeature;
import materia.cad.scene.CadCollisionBounds;
import materia.cad.scene.CadGraphSnapshot;
import materia.cad.scene.CadModelDimensions;
import materia.cad.scene.CadModelTopology;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.scene.CadSessionModel;
import materia.project.FileAccess;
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

  /** Attach arbitrary key/value text metadata to this imported CAD document. */
  public function setMetadataText(key:String, value:String, label:String = "Document metadata"):Void {
    final element = document.createObject(label);
    element.setProperty(materia.cad.parametric.TypedProperty.text(key, value));
  }

  /** Read back text metadata attached under `key`, or null if absent. */
  public function metadataText(key:String):Null<String> {
    for (element in document.allElements()) {
      final property = element.property(key);
      if (property != null) return property.value.asString();
    }
    return null;
  }

  public function getDocument():Document return document;

  public function encode():String return CadGraphSnapshot.encode(document);

  public function close():Void document.close();

  public function geometryFor(source:Shape, ?preview:Bool):GeometryData {
    final started = std.time.Clock.unixTime();
    var mesh:materia.cad.Mesh;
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
