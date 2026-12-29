import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureCodec;
import materia.cad.parametric.FeatureCodecContext;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.FeatureTypeRegistry;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.TimelineModel;
import materia.cad.parametric.TopologyReference;
import materia.cad.parametric.features.BlockFeature;
import std.Int64;
import std.collections.ReadonlyArray;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** A feature type defined outside CadKit: a vertical drill at the source's origin corner, `depth` deep. */
class CornerDrillFeature extends Feature {
  public var radius:Parameter {
    get {
      final value = _radius;
      if (value == null) throw "CornerDrillFeature.radius not initialized";
      return value;
    }
  }
  public var depth:Parameter {
    get {
      final value = _depth;
      if (value == null) throw "CornerDrillFeature.depth not initialized";
      return value;
    }
  }
  var _radius:Null<Parameter> = null;
  var _depth:Null<Parameter> = null;

  public function new(public final source:Feature, radius:Float, depth:Float, public final note:String) {
    super();
    this._radius = Parameter(this, "drill.radius", radius, 0.0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    this._depth = Parameter(this, "drill.depth", depth, 0.0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
  }

  override public function serializationType():String return "test-corner-drill";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final tool = Shape.cylinder(radius.value, depth.value);
    final result = context.shape(source).cutOperation(tool);
    tool.close();
    return EvaluationResult.fromOperation(result);
  }
}

class CornerDrillCodec implements FeatureCodec {
  public function new() {}

  public function type():String return "test-corner-drill";

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final drill = cast(feature, CornerDrillFeature);
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(drill.source)))),
      JsonField("radius", JsonValue.Number(drill.radius.value)),
      JsonField("depth", JsonValue.Number(drill.depth.value)),
      JsonField("note", JsonValue.Text(drill.note))
    ]);
  }

  public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return CornerDrillFeature(context.feature(context.integer(data,
    "source")),
    context.number(data, "radius"),
    context.number(data, "depth"),
    context.string(data, "note"));

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return "Corner drill";
}

/** Same type name as `CornerDrillCodec`, a different codec: must be refused. */
class RivalCodec extends CornerDrillCodec {
  public function new() super();
}

/** Tries to take a sheet-metal name, which CadKit registers itself. */
class SheetNameCodec extends CornerDrillCodec {
  public function new() super();
  override public function type():String return "sheet-base";
}

/** Tries to take a built-in name. */
class ConstrainedSketchNameCodec extends CornerDrillCodec {
  public function new() super();
  override public function type():String return "constrained-sketch";
}

/** A feature type registered from outside CadKit saves, restores, recomputes and names its row. */
class FeatureRegistrySmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "FeatureRegistrySmoke: " + message;
  }

  static function throws(action:() -> Void, expected:String, what:String):Void {
    var message:Null<String> = null;
    try action() catch (error:Exception) message = '$error';
    if (message == null) throw "FeatureRegistrySmoke: " + what + " did not throw";
    check(message.contains(expected), what + ' threw "$message", expected "$expected"');
  }

  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "FeatureRegistrySmoke: expected feature shape";
    return shape;
  }

  static function expectedVolume(width:Float, depth:Float, height:Float, radius:Float):Float
    return width * depth * height - Math.PI * radius * radius * height / 4;

  public static function run():Void {
    // Unknown types fail to decode, naming the type; this runs before registration on purpose.
    final probe = Document();
    final box = probe.add(BlockFeature.corner(20, 20, 10));
    probe.add(CornerDrillFeature(box, 4, 10, "probe"));
    throws(() -> DocumentCodec.encode(probe), "unsupported feature type: test-corner-drill",
      "encoding an unregistered type");
    probe.close();

    final codec = CornerDrillCodec();
    FeatureTypeRegistry.register(codec);
    FeatureTypeRegistry.register(codec);
    check(FeatureTypeRegistry.isRegistered("test-corner-drill"), "type is registered");
    throws(() -> FeatureTypeRegistry.register(RivalCodec()), "already registered: test-corner-drill",
      "a second codec");
    throws(() -> FeatureTypeRegistry.register(ConstrainedSketchNameCodec()),
      "feature type is already registered: constrained-sketch",
      "a name CadKit registers itself");

    // Every type, CadKit's own included, arrives through the registry.
    materia.cad.sheetmetal.SheetFeatureTypes.register();
    for (type in [
      "extrude",
      "constrained-sketch",
      "hole",
      "sheet-base",
      "sheet-edge-flange",
      "sheet-hem",
      "sheet-rip",
      "sheet-corner",
      "sheet-cut",
      "sheet-holes"
    ]) {
      check(FeatureTypeRegistry.isRegistered(type), '$type is registered');
    }
    throws(() -> FeatureTypeRegistry.register(SheetNameCodec()), "already registered: sheet-base",
      "a sheet-metal name");

    final document = Document();
    final plate = document.add(BlockFeature.corner(20, 20, 10));
    final drill = document.add(CornerDrillFeature(plate, 4, 10, "keeps its own data"));
    final radius = document.defineParameter("drill.r", 4);
    radius.bind(drill.parameter("drill.radius"));
    document.setOutput(drill);
    document.recompute();
    final volume = shapeOf(document.outputFeature()).volume();
    check(Math.abs(volume - expectedVolume(20, 20, 10, 4)) < 1e-6, 'drilled volume $volume');

    final rows = TimelineModel.of(document);
    check(rows.count(row -> row.label == "Corner drill") == 1, "the history row uses the codec's label");

    final text = DocumentCodec.encode(document);
    check(text.contains('"type":"test-corner-drill"'), "saved under its type");
    check(text.contains('"note":"keeps its own data"'), "payload saved");
    document.close();

    final restored = DocumentCodec.decode(text);
    final restoredDrill = restored.outputFeature() as? CornerDrillFeature;
    if (restoredDrill == null) throw "FeatureRegistrySmoke: not restored as the registered class";
    check(restoredDrill.note == "keeps its own data", "payload restored");
    check(restoredDrill.source == restored.featureAt(0), "dependency restored by id");
    final again = shapeOf(restored.outputFeature()).volume();
    check(Math.abs(again - volume) < 1e-6, 'restored volume $again vs $volume');
    check(DocumentCodec.encode(restored) == text, "save after restore is identical");

    // The named parameter binding survives the round trip and drives the registered feature.
    restored.parameter("drill.r").set(6);
    restored.recompute();
    final bigger = shapeOf(restored.outputFeature()).volume();
    check(Math.abs(bigger - expectedVolume(20, 20, 10, 6)) < 1e-6, 'recomputed volume $bigger');
    restored.close();

    // A document naming a type nobody registered is rejected, not skipped.
    final unknown = text.replace('"type":"test-corner-drill"', '"type":"test-unknown"');
    throws(() -> DocumentCodec.decode(unknown), "unsupported feature type: test-unknown", "decoding an unknown type");

    println("FeatureRegistrySmoke: registered type saves, restores, recomputes and labels its row");
  }

  public static function main():Void run();
}
