package materia.cad.scene;

import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.HoleFeature;
import materia.project.JsonText;

typedef CadPlateParameters = {
  var width:Float;
  var height:Float;
  var thickness:Float;
  var holeDiameter:Float;
  var holeX:Float;
  var holeY:Float;
}

class CadPlateHoleEdit {

  public function new(public final fingerprint:TopologyFingerprint,
      public final x:Float,
      public final y:Float,
      public final diameter:Float,
      public var previousOutputId:Int,
      public var holeFeatureId:Int,
      public var cutFeatureId:Int) {}

  public function updateFrom(other:CadPlateHoleEdit):Void {
    previousOutputId = other.previousOutputId;
    holeFeatureId = other.holeFeatureId;
    cutFeatureId = other.cutFeatureId;
  }
}

/** Typed application boundary around a CadKit mounting-plate feature graph. */
class CadPlateModel implements CadSessionModel {
  public static inline final WIDTH:String = "plate.width";
  public static inline final HEIGHT:String = "plate.height";
  public static inline final THICKNESS:String = "plate.thickness";
  public static inline final HOLE_DIAMETER:String = "hole.diameter";
  public static inline final HOLE_X:String = "hole.offsetx";
  public static inline final HOLE_Y:String = "hole.offsety";

  public final document:Document;
  var lastTessellationSeconds:Float = 0;
  var lastGeometryConversionSeconds:Float = 0;

  function new(document:Document) this.document = document;

  public static function create(widthMetres:Float,
      heightMetres:Float,
      thicknessMetres:Float,
      holeDiameterMetres:Float,
      holeXMetres:Float = 0.0,
      holeYMetres:Float = 0.0):CadPlateModel {
    final scale = 1.0 / CadSceneGeometry.METRES_PER_MILLIMETRE;
    final width = widthMetres * scale;
    final height = heightMetres * scale;
    final thickness = thicknessMetres * scale;
    final diameter = holeDiameterMetres * scale;
    final holeX = holeXMetres * scale;
    final holeY = holeYMetres * scale;
    final result = Document();
    try {
      final base = result.add(BlockFeature.corner(width, height, thickness));
      final top = SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);
      final hole = result.add(HoleFeature.plain(base, {
        selection: top,
        xDirection: Vector.X(),
        x: holeX,
        y: holeY
      }, "through-all", diameter));
      final cut = result.add(BooleanFeature(base, hole, BooleanOperation.Cut));
      result.setOutput(cut);
      result.defineTypedParameter(WIDTH, width, ParameterKind.Length, "mm").bind(base.x);
      result.defineTypedParameter(HEIGHT, height, ParameterKind.Length, "mm").bind(base.y);
      result.defineTypedParameter(THICKNESS, thickness, ParameterKind.Length, "mm").bind(base.z);
      result.defineTypedParameter(HOLE_DIAMETER, diameter, ParameterKind.Length, "mm").bind(hole.diameter);
      result.defineTypedParameter(HOLE_X, holeX, ParameterKind.Length, "mm").bind(hole.x);
      result.defineTypedParameter(HOLE_Y, holeY, ParameterKind.Length, "mm").bind(hole.y);
      result.recompute();
      return CadPlateModel(result);
    } catch (error:Exception) {
      result.close();
      throw error;
    }
  }

  public static function decode(graph:String):CadPlateModel return CadPlateModel(CadGraphSnapshot.decode(graph));

  public function encode():String return CadGraphSnapshot.encode(document);

  public function parameters():CadPlateParameters return {
    width: document.parameter(WIDTH).valueIn("m"),
    height: document.parameter(HEIGHT).valueIn("m"),
    thickness: document.parameter(THICKNESS).valueIn("m"),
    holeDiameter: document.parameter(HOLE_DIAMETER).valueIn("m"),
    holeX: document.parameter(HOLE_X).valueIn("m"),
    holeY: document.parameter(HOLE_Y).valueIn("m")
  };

  public function getDocument():Document return document;

  public function sceneDimensions():CadModelDimensions {
    final values = parameters();
    return {width: values.width, height: values.height, depth: values.thickness};
  }

  public function setSceneDimensions(width:Float, height:Float, depth:Float):Void {
    setMetreValues([{name: WIDTH, value: width}, {name: HEIGHT, value: height}, {name: THICKNESS, value: depth}]);
  }

  public function featureNames():Array<String> {
    final result:Array<String> = [];
    for (index in 0...document
      .featureCount()) {
      if (document.featureAt(index).active) result.push(document.featureAt(index).serializationType());
    }
    return result;
  }

  /** Read tree labels from the persisted graph without allocating CAD shapes per UI frame. */
  public static function featureNamesInGraph(graph:String):Array<String> {
    final root = JsonText.parse(graph, "the CAD graph").asObject();
    final features = root?.array("features");
    if (features == null) throw "CAD graph has no features";
    final result:Array<String> = [];
    for (feature in features) {
      final obj = feature.asObject();
      result.push(obj == null ? "null" : '${obj.string("type")}');
    }
    return result;
  }

  public function faceFingerprint(index:Int):TopologyFingerprint {
    return CadModelTopology.faceFingerprint(document.result(), index);
  }

  public function remapFace(fingerprint:TopologyFingerprint):Int {
    return CadModelTopology.remapFace(document.result(), fingerprint);
  }

  /** Adds a through hole on the selected top face. */
  public function addThroughHole(faceIndex:Int, xMetres:Float, yMetres:Float, diameterMetres:Float):CadPlateHoleEdit {
    final face = faceFingerprint(faceIndex);
    if (face.dz < 0.98) throw ParametricError("Select the plate's top planar face");
    final parameters = parameters();
    if (!Math.isFinite(diameterMetres) || diameterMetres <= 0 || !Math.isFinite(xMetres) || !Math.isFinite(yMetres)
      || Math.abs(xMetres) + diameterMetres / 2 >= parameters.width / 2 || Math.abs(yMetres) + diameterMetres / 2
      >= parameters.height / 2) {
      throw ParametricError("Hole must fit inside the plate");
    }
    final source = document.outputFeature();
    final top = SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);
    final scale = 1.0 / CadSceneGeometry.METRES_PER_MILLIMETRE;
    final transaction = document.beginTransaction();
    try {
      final hole = document.add(HoleFeature.plain(source,
        {
          selection: top,
          xDirection: Vector.X(),
          x: xMetres * scale,
          y: yMetres * scale
        },
        "through-all",
        diameterMetres * scale));
      document.trackFeatureCreation(hole);
      final cut = document.add(BooleanFeature(source, hole, BooleanOperation.Cut));
      document.trackFeatureCreation(cut);
      document.setOutputTracked(cut);
      document.recompute();
      transaction.commit();
      return CadPlateHoleEdit(face,
        xMetres,
        yMetres,
        diameterMetres,
        source.id.toInt(),
        hole.id.toInt(),
        cut.id.toInt());
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function setHoleEditActive(edit:CadPlateHoleEdit, active:Bool):Void {
    final hole = document.featureById(edit.holeFeatureId);
    final cut = document.featureById(edit.cutFeatureId);
    if (active && (hole == null || cut == null)) {
      final face = remapFace(edit.fingerprint);
      if (face < 0) throw ParametricError("selected face could not be restored");
      final replayed = addThroughHole(face, edit.x, edit.y, edit.diameter);
      edit.updateFrom(replayed);
      return;
    }
    final previous = document.featureById(edit.previousOutputId);
    if (hole == null
      || cut == null || previous == null) {
      throw ParametricError("hole edit references are unresolved");
    }
    final transaction = document.beginTransaction();
    try {
      document.setFeatureActive(hole, active);
      document.setFeatureActive(cut, active);
      document.setOutputTracked(active ? cut : previous);
      document.recompute();
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  /** All parameter changes are one CadKit transaction; failed recompute restores the graph. */
  public function setMetres(name:String, value:Float):Void {
    setMetreValues([{name: name, value: value}]);
  }

  public function setMetreValues(values:Array<{name:String, value:Float}>):Void {
    final transaction = document.beginTransaction();
    try {
      for (entry in values) document.parameter(entry.name).set(entry.value, "m");
      document.recompute();
      transaction.commit();
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
  }

  public function geometry():nativekit.scene.GeometryData {
    return geometryFor(document.result());
  }

  public function geometryFor(source:Shape, ?preview:Bool):nativekit.scene.GeometryData {
    final values = parameters();
    final centred = source.translate(Geometry.vec3(
      -values.width * 500.0,
      -values.height * 500.0,
      -values.thickness * 500.0));
    final tessellationStarted = std.time.Clock.unixTime();
    var mesh:materia.cad.Mesh;
    try {
      mesh = centred.tessellate(preview == true ? 0.5 : 0.1, preview == true ? 0.75 : 0.35);
      lastTessellationSeconds = std.time.Clock.unixTime() - tessellationStarted;
    } catch (error:Exception) {
      lastTessellationSeconds = std.time.Clock.unixTime() - tessellationStarted;
      centred.close();
      throw error;
    }
    final conversionStarted = std.time.Clock.unixTime();
    try {
      final result = CadSceneGeometry.fromMesh(mesh, source);
      lastGeometryConversionSeconds = std.time.Clock.unixTime() - conversionStarted;
      centred.close();
      return result;
    } catch (error:Exception) {
      lastGeometryConversionSeconds = std.time.Clock.unixTime() - conversionStarted;
      centred.close();
      throw error;
    }
  }

  public function collisionBoundsFor(source:Shape):CadCollisionBounds {
    final values = parameters();
    return CadCollisionBounds.fromKernelBounds(source.bounds(),
      CadSceneGeometry.METRES_PER_MILLIMETRE,
      -values.width * 0.5,
      -values.height * 0.5,
      -values.thickness * 0.5);
  }

  public function tessellationSeconds():Float return lastTessellationSeconds;

  public function geometryConversionSeconds():Float return lastGeometryConversionSeconds;

  public function exportStep(path:String):Void {
    final values = parameters();
    final centred:Shape = document.result().translate(Geometry.vec3(
      -values.width * 500.0,
      -values.height * 500.0,
      -values.thickness * 500.0));
    defer centred.close();
    centred.exportStep(path);
  }

  public function close():Void document.close();
}
