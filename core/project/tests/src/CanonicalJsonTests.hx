import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.CanonicalJson;
import materia.project.HxonInput;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.wire.JsonWire;

private typedef PlacedRecord = {
  final frame:AssemblyFrame;
  final axes:Array<AssemblyVector>;
  final ?optional:AssemblyFrame;
}

/** Content identities depend on the value, not on how a JSON writer orders its keys or spells an absent field. */
class CanonicalJsonTests {
  static var assertions = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  /** `scene` is a valid artifact with at least one part; its project section is replaced. */
  public static function run(scene:SceneArtifactData):Int {
    assertions = 0;
    values();
    hxonInputs();
    placements();
    artifacts(scene);
    return assertions;
  }

  static function hxonInputs():Void {
    check(HxonInput.choose(null, null).match(Err(MissingInput)), "choose rejects missing path and source");
    check(HxonInput.choose("a.hxon", "part {}").match(Err(AmbiguousInput)), "choose rejects both path and source");
    check(HxonInput.choose("a.hxon", null).match(Ok(FromPath("a.hxon"))), "choose picks path");
    check(HxonInput.choose(null, "part {}").match(Ok(FromSource("part {}"))), "choose picks source");
    check(HxonInput.chooseOptional(null, null).match(Ok(null)), "chooseOptional allows omitted input");
    final roundTripped = CanonicalJson.parseJson('{"k":"v","n":42,"ok":true}');
    check(CanonicalJson.encode(roundTripped) == '{"k":"v","n":42,"ok":true}',
      "CanonicalJson.parseJson and fromJson round-trip dynamic records");
  }

  static function values():Void {
    // The same value built in two field orders, one spelling an absent field as null.
    final first = std.json.Json.parse('{"b":1,"a":{"y":null,"x":[1,null,2.5]}}').unwrap();
    final numbers:Array<Null<Float>> = [1.0, null, 2.5];
    final second = {a: {x: numbers}, b: 1.0};
    check(CanonicalJson.encode(first) == '{"a":{"x":[1,null,2.5]},"b":1}',
      "keys sorted, a null field left out, an array's null kept");
    check(CanonicalJson.encode(first) == CanonicalJson.encode(second)
      && CanonicalJson.digest(first) == CanonicalJson.digest(second),
      "field order and null-versus-absent do not change the identity");
    final firstJson = std.json.Json.parse('{"b":1,"a":{"y":null,"x":[1,null,2.5]}}').unwrap();
    final secondJson = std.json.Json.parse('{"a":{"x":[1.0,null,2.5]},"b":1.0}').unwrap();
    check(std.json.Json.print(firstJson) != std.json.Json.print(secondJson),
      "the JSON writer's text differs for them");
    check(CanonicalJson.digestText('{"b":1,"a":{"y":null,"x":[1,null,2.5]}}') == CanonicalJson.digest(second),
      "JSON text hashes as the value it holds");
    check(CanonicalJson.digest(first) != CanonicalJson.digest({a: {x: [1, 2.5]}, b: 1}),
      "a null inside an array is part of the value");
    check(CanonicalJson.encode({n: -0.0, i: 3, f: 0.1, big: 1e21, small: 1e-7, nan: Math.NaN})
      == '{"big":1e+21,"f":0.1,"i":3,"n":0,"small":1e-7}',
      "numbers as their shortest round-trip digits; a number with no JSON form is absent");
    check(CanonicalJson.encode("q\"\\\n\x01é") == '"q\\"\\\\\\n\\u0001é"', "only what JSON requires is escaped");
    check(CanonicalJson.write({b: null, a: 1}) == '{"a":1,"b":null}', "write spells null fields, keys sorted");
    check(CanonicalJson.digest(first)
      == std.crypto.Sha256.digest(std.bytes.Bytes.ofString(CanonicalJson.encode(first))).toHex(),
      "the digest is the SHA-256 of the canonical text");
  }

  /** Frames and vectors are written as plain records of named numbers, wherever a record holds them. */
  static function placements():Void {
    final frame = AssemblyFrame(1.5, -2, 3, 0, 0, 0.6, 0.8);
    final axis = AssemblyVector(0, 0.5, 1);
    final frameText = '{"qw":0.8,"qx":0,"qy":0,"qz":0.6,"x":1.5,"y":-2,"z":3}';
    check(CanonicalJson.write(frame) == frameText, "a frame alone");
    check(CanonicalJson.write({pose: AssemblyFrames.record(frame)}) == '{"pose":' + frameText + "}",
      "a frame in an untyped record");
    final placed:PlacedRecord = {frame: frame, axes: [axis], optional: frame};
    final absent:PlacedRecord = {frame: frame, axes: []};
    check(CanonicalJson.encode(placed) == '{"axes":[{"x":0,"y":0.5,"z":1}],"frame":' + frameText + ',"optional":'
      + frameText + "}", "frames and vectors in a typed record");
    check(CanonicalJson.encode(absent) == '{"axes":[],"frame":' + frameText + "}", "an absent frame is left out");
    final frameWire = '[["1:x",1.5],["2:y",-2],["3:z",3],["4:qx",0],["5:qy",0],["6:qz",0.6],["7:qw",0.8]]';
    check(JsonWire.encode(frame) == '{"version":1,"value":' + frameWire + "}",
      "a frame's wire text is its tagged fields");
    final text = JsonWire.encode(placed);
    check(text
      == '{"version":1,"value":{"frame":' + frameWire + ',"axes":[[["1:x",0],["2:y",0.5],["3:z",1]]],"optional":'
      + frameWire + "}}", "frames and vectors in a wire record");
    check(CanonicalJson.encode(JsonWire.decode<PlacedRecord>(text).unwrap()) == CanonicalJson.encode(placed),
      "the wire text reads back unchanged");
    check(JsonWire.decode<PlacedRecord>(JsonWire.encode(absent)).unwrap().optional == null,
      "an absent frame reads back absent");
  }

  static function withScene(scene:SceneArtifactData, ?recipeDocument:String,
      ?project:materia.project.SceneArtifact.SceneArtifactProject):SceneArtifactData return {
        extensions: scene.extensions,
        lengthUnit: scene.lengthUnit,
        metresPerUnit: scene.metresPerUnit,
        parts: scene.parts,
        assemblyDefinition: scene.assemblyDefinition,
        assemblyState: scene.assemblyState,
        presentation: scene.presentation,
        recipeDocument: recipeDocument,
        recipeDiagnostics: scene.recipeDiagnostics,
        machining: scene.machining,
        mobileBase: scene.mobileBase,
        missions: scene.missions,
        robotTools: scene.robotTools,
        robotSensors: scene.robotSensors,
        machineMotion: scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: project,
        printing: scene.printing,
        wireCutting: scene.wireCutting
      };

  static function artifacts(scene:SceneArtifactData):Void {
    final occurrence = scene.parts[0].id;
    final first = withScene(scene, '{"format":"cadkit.document","features":[]}', {
      variant: null,
      histories: [{occurrence: occurrence, document: '{"format":"cadkit.document","version":19,"features":[]}'}],
      dynamicParts: [],
      motions: []
    });
    final spelled = SceneArtifact.encode(first);
    final digest = SceneArtifact.digest(first);
    final second = withScene(scene, '{"format":"cadkit.document","features":[]}', {
      motions: [],
      dynamicParts: [],
      histories: [{occurrence: occurrence, document: '{"features":[],"version":19,"format":"cadkit.document"}'}]
    });
    check(SceneArtifact.encode(second).compare(spelled) != 0, "the artifacts' bytes differ");
    check(SceneArtifact.digest(second) == digest,
      "a scene's identity ignores its JSON sections' key order and null fields, and its history documents'");
    final third = withScene(scene, '{"format":"cadkit.document","features":[]}', {
      motions: [],
      dynamicParts: [],
      histories: [{
        occurrence: occurrence,
        document: '{"features":[],"version":19,"format":"cadkit.document","output":1}'
      }]
    });
    check(SceneArtifact.digest(third) != digest, "a changed history document changes the identity");
  }
}
