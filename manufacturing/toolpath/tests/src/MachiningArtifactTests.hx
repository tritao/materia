import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneArtifactProgram;
import materia.toolpath.machining.SceneMachining.SceneArtifactController;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachining;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningTarget;
import materia.toolpath.machining.SceneMachining.SceneArtifactTool;
import materia.toolpath.machining.SceneMachining.SceneArtifactWorkOffset;
import materia.toolpath.printing.PrintingArtifact;
import std.bytes.Bytes;

/** Machining jobs on scene artifacts, checked by their owner. */
class MachiningArtifactTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  /** What a loader does: decode the artifact, then check it with the owners' validators. */
  static function load(data:SceneArtifactData):SceneArtifactData {
    final decoded = SceneArtifact.decode(SceneArtifact.encode(data));
    SceneArtifactExtensions.validateWith(decoded,
      ValidateExtensions([MachiningArtifact.validator(), PrintingArtifact.validator()]));
    return decoded;
  }

  public static function run():Int {
    job();
    return checks;
  }

  /** A machining job travels with its machine and names only what the scene has. */
  static function job():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    function part(id:String):materia.project.SceneArtifact.SceneArtifactPart return {
      id: id,
      name: id,
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: 4,
      indexCount: 12,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: []
    };
    final frame = AssemblyFrames.identity();
    function slide(id:String, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
      id: id,
      type: AssemblyJointType.Prismatic,
      role: AssemblyJointRole.Tree,
      parent: parent,
      parentConnector: "pin",
      child: child,
      childConnector: "pin",
      axis: AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    };
    final machine:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "machine",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "bed",
        "gantry",
        "carriage",
        "spindle",
        "rotary"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        slide("y", "bed", "gantry"),
        slide("x", "gantry", "carriage"),
        slide("z", "carriage", "spindle"),
        slide("a", "bed", "rotary")
      ]
    };
    final job:SceneArtifactMachining = {
      program: "G0 X1\nM2\n",
      axes: ["x", "y", "z"],
      spindle: "spindle",
      channelScope: "cabinet/process",
      workOffset: [0.1, 0.1, -0.05],
      tools: [{
        number: 1,
        length: 0.03,
        profile: [[0.0, 0.0, 0.0, 0.0, 0.003, 0.0], [0.0, 0.0, 0.003, 0.0, 0.003, 0.02]]
      }],
      stocks: ["bed"],
      sacrificial: ["gantry"],
      toolPart: "spindle",
      loadedTool: 1,
      target: "finished",
      loop: true,
      controller: {stepTickHz: 40000},
      rotaryAxis: "a"
    };
    function withJob(j:SceneArtifactMachining, ?program:String, clearProgram:Bool = false,
        ?axes:Array<String>, ?spindle:String, ?tools:Array<SceneArtifactTool>, ?loadedTool:Int,
        ?target:String, clearTarget:Bool = false, ?controller:SceneArtifactController, clearCtrl:Bool = false,
        ?rotaryAxis:String, ?workOffsets:Array<SceneArtifactWorkOffset>, ?stockSpacing:Float,
        ?targets:Array<SceneArtifactMachiningTarget>, ?programFile:String,
        ?programSha256:String):SceneArtifactMachining return {
          program: clearProgram ? null : (program ?? j.program),
          axes: axes ?? j.axes,
          spindle: spindle ?? j.spindle,
          channelScope: j.channelScope,
          workOffset: j.workOffset,
          tools: tools ?? j.tools,
          stocks: j.stocks,
          sacrificial: j.sacrificial,
          toolPart: j.toolPart,
          loadedTool: loadedTool ?? j.loadedTool,
          target: clearTarget ? null : (target ?? j.target),
          loop: j.loop,
          controller: clearCtrl ? null : (controller ?? j.controller),
          rotaryAxis: rotaryAxis ?? j.rotaryAxis,
          workOffsets: workOffsets ?? j.workOffsets,
          stockSpacing: stockSpacing ?? j.stockSpacing,
          targets: targets ?? j.targets,
          programFile: programFile ?? j.programFile,
          programSha256: programSha256 ?? j.programSha256
        };
    function jobScene(j:SceneArtifactMachining, clearDef:Bool = false):SceneArtifactData
      return MachiningArtifact.attach({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: [part("body"), part("finished")],
        assemblyDefinition: clearDef ? null : machine
      }, j);
    final restored = MachiningArtifact.machining(load(jobScene(job)).extensions);
    if (restored == null) throw "machining job round trip lost the job";
    final restoredSacrificial = restored.sacrificial;
    check(restored.program == job.program && restored.axes.join(",") == "x,y,z"
      && restored.channelScope == "cabinet/process" && restored.spindle == "spindle" && restored.toolPart == "spindle"
      && restored.loadedTool == 1 && restored.stocks.length == 1 && restored.stocks[0] == "bed"
      && restoredSacrificial != null && restoredSacrificial[0] == "gantry" && restored.target == "finished"
      && restored.loop == true && restored.rotaryAxis == "a",
      "machining job round trip");
    rejects(() -> load(jobScene(withJob(job, null, false, null, null, null, null, null, false, null,
      false, "x"))), "a rotary axis that is one of the linear axes");
    check(restored.tools.length == 1
      && restored.tools[0].number == 1 && restored.tools[0].length == 0.03 && restored.tools[0].profile[1][5] == 0.02,
      "machining tool table round trip");
    final wiring = restored.controller;
    check(wiring != null && wiring.stepTickHz == 40000, "machining controller round trip");
    check(!materia.project.CanonicalJson.write(restored.controller).contains("microsteps"),
      "machining jobs do not save driver microstepping");
    rejects(() -> load(jobScene(withJob(job, null, false, null, null, null, null, null, false,
      {stepTickHz: 0}))), "machining controller with no step rate");
    final bare = MachiningArtifact.machining(load(jobScene(withJob(job, null, false, null, null, null, null,
      null, false, null, true))).extensions);
    check(bare != null && bare.controller == null, "a job names no controller unless it is given one");
    rejects(() -> load(jobScene(withJob(job, null, false, null, "missing"))),
      "machining spindle outside the assembly");
    rejects(() -> load(jobScene(withJob(job, null, false, ["x", "x", "z"]))),
      "repeated machining axis");
    rejects(() -> load(jobScene(withJob(job, null, false, null, null, [job.tools[0], job.tools[0]]))),
      "duplicate machining tool number");
    rejects(() -> load(jobScene(withJob(job, null, false, null, null, null, 2))),
      "machining job starting with a tool it lacks");
    rejects(() -> load(jobScene(withJob(job, null, false, null, null, null, null, "absent"))),
      "machining target outside the scene");
    final workOffsets = [{number: 55, offset: [0.2, 0.3, 0.4]}];
    final machiningTargets:Array<SceneArtifactMachiningTarget> = [{
      id: "door-1",
      part: "finished",
      stock: "bed",
      position: [0.1, 0.2, 0.0],
      angle: 1.5707963267948966
    }];
    final sheetJob = withJob(job, null, false, null, null, null, null, null, true, null, false, null, workOffsets,
      0.001, machiningTargets);
    var sheet:SceneArtifactMachining =
      MachiningArtifact.machining(load(jobScene(sheetJob)).extensions)
      ?? throw Exception("Missing sheet machining");
    final sheetOffsets = sheet.workOffsets;
    final sheetTargets = sheet.targets;
    check(sheetOffsets != null && sheetOffsets[0].number == 55 && sheetOffsets[0].offset[2] == 0.4
      && sheet.stockSpacing == 0.001 && sheetTargets != null && sheetTargets[0].id == "door-1"
      && sheetTargets[0].position[0] == 0.1,
      "sheet machining metadata round trip");
    rejects(() -> load(jobScene(withJob(sheetJob, null, false, null, null, null, null, null, false,
      null, false, null, [workOffsets[0], workOffsets[0]]))), "duplicate work offsets");
    rejects(() -> load(jobScene(withJob(sheetJob, null, false, null, null, null, null, null, false,
      null, false, null, null, 0))), "zero stock spacing");
    rejects(() -> load(jobScene(withJob(sheetJob, null, false, null, null, null, null, null, false,
      null, false, null, null, 0.0005, [{
        id: "door-1",
        part: "finished",
        stock: "absent",
        position: [0.1, 0.2, 0.0],
        angle: 1.5707963267948966
      }]))), "target outside declared blanks");
    final program = Bytes.alloc(20000000);
    for (i in 0...program.length) program.set(i, i % 10 == 9 ? 10 : 32);
    final sha = SceneArtifactProgram.digest(program);
    final sidecarJob = withJob(sheetJob, null, true, null, null, null, null, null, false, null, false, null, null,
      0.0005, null, "programs/cabinet.nc", sha);
    final packet = SceneArtifact.encode(jobScene(sidecarJob));
    check(packet.length < 100000, "large program is outside the metadata section");
    sheet = MachiningArtifact.machining(SceneArtifact.decode(packet).extensions)
      ?? throw Exception("Missing sidecar machining");
    check(SceneArtifactProgram.resolve(sheet, p -> program).byteLength() == 20000000,
      "20 MB program loads by checked sidecar");
    rejects(() -> SceneArtifactProgram.resolve(sheet, p -> Bytes.ofString("changed")),
      "changed program digest");
    rejects(() -> SceneArtifactProgram.resolve(sheet), "missing program reader");
    rejects(() -> load(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, "../cabinet.nc"))), "program path traversal");
    rejects(() -> load(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, null, sha.toUpperCase()))), "uppercase SHA-256 digest");
    rejects(() -> load(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, null, sha.slice(sha.startIndex(), sha.indexBefore(sha.endIndex()))))),
      "short SHA-256 digest");
    rejects(() -> load(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, null, "g" + sha.slice(sha.indexAfter(sha.startIndex()))))),
      "non-hex SHA-256 digest");
    rejects(() -> load(jobScene(withJob(sidecarJob, "M2"))), "ambiguous program source");
    rejects(() -> load(jobScene(sheetJob, true)), "machining job without its machine");
    final unmarked = jobScene(job);
    for (item in unmarked.parts) item.comparisonTarget = null;
    rejects(() -> load(unmarked), "a machining target that is not marked as a comparison target");
  }
}
