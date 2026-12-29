import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.DocumentCodecError;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.SketchFeature;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.TempDir;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Targeted coverage for `DocumentCodec.tryDecode`/`encodeBytes`/`tryDecodeBytes`, `Document.tryRecompute`, and `Shape.try*Step`. */
class DocumentCodecResultSmoke {
  static function expect(condition:Bool, label:String):Void {
    if (!condition) throw 'DocumentCodecResultSmoke failed: $label';
  }

  public static function run():Void {
    // 1. DocumentCodec.tryDecode — Ok & typed MessagePack round-trip fidelity.
    final doc = Document();
    defer doc.close();
    final sketch = doc.add(SketchFeature("rectangle", 20, 10, Plane.XY()));
    final solid = doc.add(ExtrudeFeature(sketch, 0, 0, 5));
    final tool = doc.add(BlockFeature(6, 4, 5));
    final cut = doc.add(BooleanFeature(solid, tool, BooleanOperation.Cut));
    doc.setOutput(cut);
    final recomputeResult = doc.tryRecompute();
    expect(recomputeResult.isOk(), "Document.tryRecompute succeeds on valid document");
    final cutShape = cut.shape;
    if (cutShape == null) throw "expected cut shape";
    final originalVolume = cutShape.volume();
    final encoded = DocumentCodec.encode(doc);

    final decoded = switch DocumentCodec.tryDecode(encoded) {
      case Ok(value): value;
      case Err(error): throw 'expected Ok from tryDecode, got $error';
    };
    defer decoded.close();
    expect(decoded.featureCount() == doc.featureCount(), "tryDecode preserves feature count");
    final decodedShape = decoded.outputFeature().shape;
    if (decodedShape == null) throw "expected decoded output shape";
    expect(Math.abs(decodedShape.volume() - originalVolume) < 1e-6, "tryDecode preserves solid volume");
    expect(DocumentCodec.encode(decoded) == encoded, "tryDecode round-trips identically");

    // 2. DocumentCodec.encodeBytes / tryDecodeBytes (@:wire MessagePack envelope).
    final binary = DocumentCodec.encodeBytes(doc);
    final fromBinary = switch DocumentCodec.tryDecodeBytes(binary) {
      case Ok(value): value;
      case Err(error): throw 'expected Ok from tryDecodeBytes, got $error';
    };
    defer fromBinary.close();
    expect(DocumentCodec.encode(fromBinary) == encoded, "MessagePack binary envelope round-trips identically");
    final binaryShape = fromBinary.outputFeature().shape;
    if (binaryShape == null) throw "expected binary output shape";
    expect(binaryShape.volume() == decodedShape.volume(), "MessagePack binary envelope preserves solid volume");

    final badBinary = DocumentCodec.tryDecodeBytes(Bytes.ofString("not-msgpack-document"));
    expect(switch badBinary {
      case Err(InvalidStructure(_)): true;
      case _: false;
    }, "tryDecodeBytes rejects damaged bytes as InvalidStructure");

    // 3. DocumentCodec.tryDecode — Err variants.
    expect(switch DocumentCodec.tryDecode("{invalid") {
      case Err(InvalidJson(_)): true;
      case _: false;
    }, "tryDecode reports InvalidJson for malformed JSON");

    expect(switch DocumentCodec.tryDecode("[]") {
      case Err(InvalidStructure(_)): true;
      case _: false;
    }, "tryDecode reports InvalidStructure for non-object root");

    final parsed = Json.parse(encoded).unwrap().asObject();
    if (parsed == null) throw "expected JSON object";
    final wrongFormat = Json.print(JsonValue.Object(JsonObject.of([
      for (entry in parsed) JsonField(entry.name,
        entry.name == "format" ? JsonValue.Text("other.format") : entry.value)
    ])));
    expect(switch DocumentCodec.tryDecode(wrongFormat) {
      case Err(UnsupportedFormat("other.format")): true;
      case _: false;
    }, "tryDecode reports UnsupportedFormat");

    final wrongVersion = Json.print(JsonValue.Object(JsonObject.of([
      for (entry in parsed) JsonField(entry.name,
        entry.name == "version" ? JsonValue.Integer(std.Int64.ofInt(999)) : entry.value)
    ])));
    expect(switch DocumentCodec.tryDecode(wrongVersion) {
      case Err(UnsupportedVersion(999, v)) if (v == DocumentCodec.VERSION): true;
      case _: false;
    }, "tryDecode reports UnsupportedVersion");

    // 4. Document.tryRecompute — Err(FeatureFailed), Err(Cancelled), Err(InvalidDocument).
    final broken = Document();
    defer broken.close();
    final box = broken.add(BlockFeature(2, 2, 2));
    final hugeFillet = broken.add(FilletFeature(box, 100));
    broken.setOutput(hugeFillet);
    expect(switch broken.tryRecompute() {
      case Err(FeatureFailed(error)): error.feature.toInt() == hugeFillet.id.toInt();
      case _: false;
    }, "Document.tryRecompute reports FeatureFailed on invalid fillet");

    expect(switch DocumentCodec.tryDecode(DocumentCodec.encode(broken)) {
      case Err(RecomputeFailed(_)): true;
      case _: false;
    }, "DocumentCodec.tryDecode reports RecomputeFailed when evaluate fails");

    final cancelledDoc = Document();
    defer cancelledDoc.close();
    cancelledDoc.add(BlockFeature(5, 5, 5));
    cancelledDoc.evaluationCancellationCheck = () -> true;
    expect(switch cancelledDoc.tryRecompute() {
      case Err(Cancelled(_)): true;
      case _: false;
    }, "Document.tryRecompute reports Cancelled when cancellation check trips");

    final closedDoc = Document();
    closedDoc.close();
    expect(switch closedDoc.tryRecompute() {
      case Err(InvalidDocument(_)): true;
      case _: false;
    }, "Document.tryRecompute reports InvalidDocument on closed document");

    // 5. Shape.tryExportStep / tryImportStep / tryImportStepText — Ok & Err paths.
    final dir = switch TempDir.create("cadkit-step-result-") {
      case Ok(value): value;
      case Err(error): throw 'failed to create temp dir: $error';
    };
    defer dir.dispose();
    final stepPath = dir.path.join("block.step");
    final sample = Shape.box(10, 20, 30);
    defer sample.close();

    final exported = sample.tryExportStep(stepPath.toString());
    expect(exported.isOk(), "Shape.tryExportStep succeeds for valid path");
    final badExport = sample.tryExportStep(dir.path.join("missing-dir/block.step").toString());
    expect(badExport.isErr(), "Shape.tryExportStep returns Err for unwritable path");

    final imported = switch Shape.tryImportStep(stepPath.toString()) {
      case Ok(shape): shape;
      case Err(error): throw 'expected Ok from tryImportStep, got ${error.message}';
    };
    defer imported.close();
    expect(Math.abs(imported.volume() - sample.volume()) < 1e-3, "tryImportStep preserves volume");

    final missingImport = Shape.tryImportStep(dir.path.join("does-not-exist.step").toString());
    expect(missingImport.isErr(), "Shape.tryImportStep returns Err for missing file");

    final stepText = Files.readText(stepPath).unwrap();
    final importedText = switch Shape.tryImportStepText(stepText) {
      case Ok(shape): shape;
      case Err(error): throw 'expected Ok from tryImportStepText, got ${error.message}';
    };
    defer importedText.close();
    expect(Math.abs(importedText.volume() - sample.volume()) < 1e-3, "tryImportStepText preserves volume");

    final badStepText = Shape.tryImportStepText("NOT A VALID STEP FILE");
    expect(badStepText.isErr(), "Shape.tryImportStepText returns Err for invalid STEP payload");
  }
}
