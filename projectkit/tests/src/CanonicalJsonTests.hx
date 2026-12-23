import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;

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
    artifacts(scene);
    return assertions;
  }

  static function values():Void {
    // The same value built in two field orders, one spelling an absent field as null.
    var first = std.json.Json.parse('{"b":1,"a":{"y":null,"x":[1,null,2.5]}}').unwrap();
    var second:Dynamic = {a: {x: ([1.0, null, 2.5]: Array<Dynamic>)}, b: 1.0};
    check(CanonicalJson.encode(first) == '{"a":{"x":[1,null,2.5]},"b":1}',
      "keys sorted, a null field left out, an array's null kept");
    check(CanonicalJson.encode(first) == CanonicalJson.encode(second)
      && CanonicalJson.digest(first) == CanonicalJson.digest(second),
      "field order and null-versus-absent do not change the identity");
    var firstJson = std.json.Json.parse('{"b":1,"a":{"y":null,"x":[1,null,2.5]}}').unwrap();
    var secondJson = std.json.Json.parse('{"a":{"x":[1.0,null,2.5]},"b":1.0}').unwrap();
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

  static function withScene(scene:SceneArtifactData, ?recipeDocument:String,
      ?project:materia.project.SceneArtifact.SceneArtifactProject):SceneArtifactData return {
        sheets: scene.sheets,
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
    var occurrence = scene.parts[0].id;
    var first = withScene(scene, '{"format":"cadkit.document","features":[]}', {
      variant: null,
      histories: [{occurrence: occurrence, document: '{"format":"cadkit.document","version":19,"features":[]}'}],
      dynamicParts: [],
      motions: []
    });
    var spelled = SceneArtifact.encode(first), digest = SceneArtifact.digest(first);
    var second = withScene(scene, '{"format":"cadkit.document","features":[]}', {
      motions: [],
      dynamicParts: [],
      histories: [{occurrence: occurrence, document: '{"features":[],"version":19,"format":"cadkit.document"}'}]
    });
    check(SceneArtifact.encode(second).compare(spelled) != 0, "the artifacts' bytes differ");
    check(SceneArtifact.digest(second) == digest,
      "a scene's identity ignores its JSON sections' key order and null fields, and its history documents'");
    var third = withScene(scene, '{"format":"cadkit.document","features":[]}', {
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
