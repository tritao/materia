import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneContactRegistration;
import materia.project.SceneContactRegistration.SceneContactFace;
import materia.project.SceneContactRegistration.SceneContactWork;

class ContactWorkTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function rejects(action:() -> Void, message:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, message);
  }
  static function square(axis:Int, size:Float):Array<Array<Array<Float>>> {
    final points = [[-size, -size], [size, -size], [size, size], [-size, size]];
    final vertices = [for (point in points) if (axis == 0) [0.0,
      point[0], point[1]] else if (axis == 1) [
        point[0],
        0.0,
        point[1]
      ] else [
        point[0],
        point[1],
        0.0
      ]];
    return [for (i in 0...4) [vertices[i], vertices[(i + 1) % 4]]];
  }
  static function job():SceneContactWork {
    return {
      frame: "plate",
      nominal: AssemblyFrames.translation(1.7, -0.2, 0.6),
      translation: [0.02, 0.02, 0.0],
      rotation: [
        0.0,
        0.0,
        2 * Math.PI / 180
      ],
      measurementError: 0.00001,
      calibratedError: 0.000002,
      contactOffset: 0.0005,
      faces: [for (axis in 0...3) {
        member: "plate", face: 'face$axis', target: true, normal: [for (i in 0...3) i == axis ? 1.0 : 0.0], centre: [
          0.0,
          0.0,
          0.0
        ], chords: axis == 2 ? square(axis,
          0.05).concat(square(axis,
          0.01)) : square(axis,
          0.05)
      }]
    };
  }
  static function withData(data:SceneArtifactData, ?robotTools:Array<SceneArtifactRobotTool>,
      ?missions:Array<materia.project.SceneArtifact.SceneArtifactMission>):SceneArtifactData return {
        sheets: data.sheets,
        lengthUnit: data.lengthUnit,
        metresPerUnit: data.metresPerUnit,
        parts: data.parts,
        assemblyDefinition: data.assemblyDefinition,
        assemblyState: data.assemblyState,
        presentation: data.presentation,
        recipeDocument: data.recipeDocument,
        recipeDiagnostics: data.recipeDiagnostics,
        machining: data.machining,
        mobileBase: data.mobileBase,
        missions: missions,
        robotTools: robotTools ?? data.robotTools,
        robotSensors: data.robotSensors,
        machineMotion: data.machineMotion,
        controllers: data.controllers,
        signals: data.signals,
        project: data.project,
        printing: data.printing,
        wireCutting: data.wireCutting
      };

  static function withWork(w:SceneContactWork, ?frame:String, ?nominal:AssemblyFrame,
      ?translation:Array<Float>, ?rotation:Array<Float>, ?measurementError:Float, ?calibratedError:Float,
      ?contactOffset:Float, ?faces:Array<SceneContactFace>):SceneContactWork return {
        frame: frame ?? w.frame,
        nominal: nominal ?? w.nominal,
        translation: translation ?? w.translation,
        rotation: rotation ?? w.rotation,
        measurementError: measurementError ?? w.measurementError,
        calibratedError: calibratedError ?? w.calibratedError,
        contactOffset: contactOffset ?? w.contactOffset,
        faces: faces ?? w.faces
      };

  static function withFace(f:SceneContactFace, ?member:String, ?face:String, ?target:Bool, ?normal:Array<Float>,
      ?chords:Array<Array<Array<Float>>>):SceneContactFace return {
        member: member ?? f.member,
        face: face ?? f.face,
        target: target ?? f.target,
        normal: normal ?? f.normal,
        centre: f.centre,
        chords: chords ?? f.chords
      };

  public static function run(data:SceneArtifactData, torch:SceneArtifactRobotTool):Void {
    final work = job();
    final scene = withData(data, [torch], [{steps: [{kind: "findWork", at: torch.contact, contactWork: work}]}]);
    final bytes = SceneArtifact.encode(scene);
    final decodedMissions = SceneArtifact.decode(bytes).missions;
    final restored = decodedMissions == null ? null : decodedMissions[0];
    if (restored == null || restored.steps[0].contactWork == null) throw "Contact mission lost its job";
    final back:SceneContactWork = restored.steps[0].contactWork ?? throw Exception("Missing restored record");
    check(restored.steps[0].kind == "findWork" && back.frame == "plate" && back.nominal.x == 1.7
      && back.nominal.qw == 1,
      "Contact mission preserves nominal assembly/work frame independently of scene millimetres");
    check(back.translation[0] == 0.02
      && back.rotation[2] == 2 * Math.PI / 180 && back.measurementError == 0.00001 && back.contactOffset == 0.0005,
      "Parking and contact calibration round trip in metres/radians");
    check(back.calibratedError == work.calibratedError,
      "Contact work retains the commissioned sensor threshold bound separately from total observation error");
    check(back.faces.length == 3 && back.faces[2].chords.length == 8 && back.faces[2].chords[4][0][0] == -0.01,
      "CAD contour edges preserve the hole and target normals");
    bytes.setInt32(4, 16);
    rejects(() -> SceneArtifact.decode(bytes), "Previous scene schema is rejected without migration");
    function bad(candidate:SceneContactWork, message:String):Void {
      final badScene = withData(data, [torch],
        [{steps: [{kind: "findWork", at: torch.contact, contactWork: candidate}]}]);
      rejects(() -> SceneArtifact.encode(badScene), message);
    }
    final base = job();
    bad(withWork(base, "missing"), "Unknown registration frame is rejected");
    bad(withWork(base, null, AssemblyFrame(base.nominal.x, base.nominal.y, base.nominal.z, base.nominal.qx,
      base.nominal.qy, base.nominal.qz, 2)), "Non-unit nominal frame rotation is rejected");
    bad(withWork(base, null, null, [-0.02, base.translation[1], base.translation[2]]),
      "Negative parking uncertainty is rejected");
    bad(withWork(base, null, null, null, [base.rotation[0], base.rotation[1], Math.PI / 2]),
      "Unsupported angular intervals are rejected");
    bad(withWork(base, null, null, null, null, 0), "Zero observation tolerance is rejected");
    bad(withWork(base, null, null, null, null, null, base.measurementError),
      "Sensor threshold error cannot consume the entire observation budget");
    bad(withWork(base, null, null, null, null, null, null, 0.003), "Unbounded contact calibration offset is rejected");
    bad(withWork(base, null, null, null, null, null, null, null,
      [withFace(base.faces[0], "missing"), base.faces[1], base.faces[2]]), "Unknown face occurrence is rejected");
    bad(withWork(base, null, null, null, null, null, null, null,
      [base.faces[0], withFace(base.faces[1], null, base.faces[0].face), base.faces[2]]),
      "Repeated CAD face identity is rejected");
    bad(withWork(base, null, null, null, null, null, null, null,
      [
        withFace(base.faces[0], null, null, null, [2.0, base.faces[0].normal[1], base.faces[0].normal[2]]),
        base.faces[1],
        base.faces[2]
      ]), "Non-unit CAD plane normal is rejected");
    final offChords = base.faces[0].chords.copy();
    offChords[0] = [[0.001, offChords[0][0][1], offChords[0][0][2]], offChords[0][1]];
    bad(withWork(base, null, null, null, null, null, null, null,
      [withFace(base.faces[0], null, null, null, null, offChords), base.faces[1], base.faces[2]]),
      "Boundary vertices off the CAD plane are rejected");
    final openChords = base.faces[0].chords.copy();
    openChords.pop();
    bad(withWork(base, null, null, null, null, null, null, null,
      [withFace(base.faces[0], null, null, null, null, openChords), base.faces[1], base.faces[2]]),
      "Open CAD contour is rejected");
    bad(withWork(base, null, null, null, null, null, null, null,
      [withFace(base.faces[0], null, null, false), base.faces[1], base.faces[2]]),
      "Unobservable target plane basis is rejected");
    final wrongAtScene = withData(data, [torch],
      [{steps: [{kind: "findWork", at: {occurrence: "plate", connector: "tcp"}, contactWork: job()}]}]);
    rejects(() -> SceneArtifact.encode(wrongAtScene), "Contact probing needs the actual torch connector");
    final valid = std.json.Json.parse(materia.project.CanonicalJson.write(job())).unwrap().asObject();
    if (valid == null) throw "contact work JSON must be an object";
    final malformedFields = [
      for (entry in valid) entry.name == "translation" ? std.json.JsonField("translation",
        std.json.JsonValue.List([
          std.json.JsonValue.Text("0.02"),
          std.json.JsonValue.Number(0.02),
          std.json.JsonValue.Number(0.0)
        ])) : entry
    ];
    rejects(() -> SceneContactRegistration.decode(std.json.JsonValue.Object(std.json.JsonObject.of(malformedFields))),
      "Numeric strings are rejected by the saved contact decoder");
    println('Contact work saved format: $checks assertions passed');
  }
}
