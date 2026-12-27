import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
import ProjectKitTestSupport.rejectsSheet;
import ProjectKitTestSupport.sceneData;
import ProjectKitTestSupport.withData;
import ProjectKitTestSupport.withDef;
import ProjectKitTestSupport.withFrame;
import ProjectKitTestSupport.withJoint;
import ProjectKitTestSupport.withLimits;
import ProjectKitTestSupport.withMotion;
import ProjectKitTestSupport.withOcc;
import ProjectKitTestSupport.withPart;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactSuction.SuctionModels;
import materia.project.ScrewEntrySearchBounds;
import std.bytes.Bytes;
import std.wire.JsonWire;

/** Process tools in a scene artifact: the welding torch and force-guided screw entry. */
class SceneProcessToolTests {
  /** A torch tool carries its welder with it, and names only what the assembly has. */
  public static function torchTool():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    final frame = AssemblyFrames.identity();
    final cell:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "tcp", frame: frame}]
      }],
      occurrences: [for (id in [
        "torch",
        "plate",
        "upright"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: []
    };
    function welder():materia.project.SceneArtifact.SceneArtifactTorch return {
      wireSpeedChannel: "tool/torch.wire_speed",
      voltageChannel: "tool/torch.voltage",
      groundedWork: ["plate", "upright"],
      maxCurrentA: 350.0,
      efficiency: 0.88,
      wireDiameterMm: 1.2,
      stickoutMm: 15.0,
      maxWireSpeedMPerMin: 20.0,
      depositionEfficiency: 0.95
    };
    function torch():materia.project.SceneArtifact.SceneArtifactRobotTool return {
      kind: "torch",
      members: ["torch"],
      contact: {occurrence: "torch", connector: "tcp"},
      channel: "tool/torch.arc",
      sensor: "tool/torch.weld",
      torch: welder()
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: cell,
      robotTools: [torch()]
    };
    final restored = SceneArtifact.decode(SceneArtifact.encode(data)).robotTools;
    if (restored == null
      || restored.length != 1 || restored[0].torch == null) {
      throw "torch tool round trip lost the tool";
    }
    final back:materia.project.SceneArtifact.SceneArtifactTorch = restored[0].torch
      ?? throw Exception("Missing restored record");
    check(restored[0].kind == "torch" && restored[0].channel == "tool/torch.arc"
      && restored[0].sensor == "tool/torch.weld"
      && restored[0].contact.connector == "tcp" && back.wireSpeedChannel == "tool/torch.wire_speed"
      && back.voltageChannel == "tool/torch.voltage" && back.groundedWork.join(",") == "plate,upright"
      && back.maxCurrentA == 350.0 && back.efficiency == 0.88 && back.wireDiameterMm == 1.2 && back.stickoutMm == 15.0,
      "torch tool round trip");
    // A suction tool beside it keeps working, and the torch's channels may not collide with it.
    final bothData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false, [
      torch(),
      {
        kind: "suction",
        members: ["plate"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "plate", connector: "tcp"},
        suctionContacts: [{occurrence: "plate", connector: "tcp"}],
        channel: "cup.enable"
      }
    ]);
    final both = SceneArtifact.decode(SceneArtifact.encode(bothData)).robotTools;
    check(both != null && both.length == 2, "torch beside a suction tool");
    function withTorchTool(t:SceneArtifactRobotTool, ?kind:String, ?sensor:String, clearSensor:Bool = false,
        ?connector:String, ?w:SceneArtifactTorch, clearTorch:Bool = false):SceneArtifactRobotTool return {
          kind: kind ?? t.kind,
          members: t.members,
          contact: {occurrence: t.contact.occurrence, connector: connector ?? t.contact.connector},
          channel: t.channel,
          sensor: clearSensor ? null : (sensor ?? t.sensor),
          torch: clearTorch ? null : (w ?? t.torch)
        };
    function withWelder(w:SceneArtifactTorch, ?wireSpeedChannel:String, ?voltageChannel:String,
        ?groundedWork:Array<String>, ?maxCurrentA:Float, ?efficiency:Float, ?wireDiameterMm:Float,
        ?stickoutMm:Float, ?maxWireSpeedMPerMin:Float, ?depositionEfficiency:Float):SceneArtifactTorch return {
          wireSpeedChannel: wireSpeedChannel ?? w.wireSpeedChannel,
          voltageChannel: voltageChannel ?? w.voltageChannel,
          groundedWork: groundedWork ?? w.groundedWork,
          maxCurrentA: maxCurrentA ?? w.maxCurrentA,
          efficiency: efficiency ?? w.efficiency,
          wireDiameterMm: wireDiameterMm ?? w.wireDiameterMm,
          stickoutMm: stickoutMm ?? w.stickoutMm,
          maxWireSpeedMPerMin: maxWireSpeedMPerMin ?? w.maxWireSpeedMPerMin,
          depositionEfficiency: depositionEfficiency ?? w.depositionEfficiency
        };
    function bad(tool:SceneArtifactRobotTool, message:String):Void
      rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
        null, false, [tool])), message);
    final bt = torch();
    final bw = welder();
    bad(withTorchTool(bt, null, null, false, null, null, true), "torch without its welder");
    bad(withTorchTool(bt, null, null, true), "torch without its weld sensor");
    bad(withTorchTool(bt, null, null, false, "nowhere"), "torch whose wire tip is no connector");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, [])), "torch with no grounded work");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, ["plate", "ghost"])),
      "torch grounded on an occurrence the assembly lacks");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, ["plate", "plate"])),
      "torch grounded on one occurrence twice");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, "tool/torch.arc")),
      "torch whose voltage shares the arc channel");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, "")), "torch with an unnamed wire speed channel");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, 0)),
      "torch with no supply rating");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, 1.2)),
      "torch with a supply that gives more than it takes");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, Math.NaN)),
      "torch with a wire that is not a number");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, null, 0)),
      "torch with no stickout");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, null, null, null, 1.5)),
      "torch whose wire deposits more than it melts");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, null, null, 0)),
      "torch whose feeder cannot feed");
    bad(withTorchTool(bt, "plasma"), "tool of an unknown kind");
    final secondTorch:SceneArtifactRobotTool = {
      kind: bt.kind,
      members: bt.members,
      contact: bt.contact,
      channel: "tool/other.arc",
      sensor: bt.sensor,
      torch: {
        wireSpeedChannel: "w2",
        voltageChannel: "v2",
        groundedWork: ["plate"],
        maxCurrentA: 350.0,
        efficiency: 0.88,
        wireDiameterMm: 1.2,
        stickoutMm: 15.0,
        maxWireSpeedMPerMin: 20.0,
        depositionEfficiency: 0.95
      }
    };
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, [torch(), secondTorch])), "a second torch");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, [{
        kind: "suction",
        members: ["plate"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "plate", connector: "tcp"},
        suctionContacts: [{occurrence: "plate", connector: "tcp"}],
        channel: "cup.enable",
        torch: welder()
      }])), "a suction tool with a welder");
    ContactWorkTests.run(data, torch());
    weldMission(data, torch);
  }

  /**
   * A `weld` step is a path of line segments, each naming the seam of two occurrences it lies along, relative to the
   * workpiece's reference member; it carries its process, and needs the robot's torch.
   */
  static function weldMission(data:materia.project.SceneArtifact.SceneArtifactData,
      torch:() -> materia.project.SceneArtifact.SceneArtifactRobotTool):Void {
    // Wires pointing down into the corner from the open side: 30 degrees off the plate's normal toward the upright (or the
    // second upright, whose face looks along -X).
    final intoY = [0.96593, 0.0, 0.0, -0.25882];
    final intoX = [0.0, 0.96593, 0.0, 0.25882];
    function segment(seam:String,
        faces:Array<materia.project.SceneArtifact.SceneArtifactWeldFace>,
        from:Array<Float>,
        to:Array<Float>,
        normals:Array<Array<Float>>,
        rotation:Array<Float>):materia.project.SceneArtifact.SceneArtifactWeldSegment return {
          kind: "line",
          seam: seam,
          faces: faces,
          joint: "fillet",
          start: {position: from, rotation: rotation},
          stop: {position: to, rotation: rotation},
          normals: normals
        };
    function line():materia.project.SceneArtifact.SceneArtifactWeldSegment return segment("plate:f3|upright:f7",
      [{member: "plate", face: "f3"}, {member: "upright", face: "f7"}],
      [0.0, 0.0, 0.01],
      [0.18, 0.0, 0.01],
      [[0.0, 0.0, 1.0], [0.0, -1.0, 0.0]],
      intoY);
    function second():materia.project.SceneArtifact.SceneArtifactWeldSegment return segment("plate:f3|plate:f9",
      [{member: "plate", face: "f3"}, {member: "plate", face: "f9"}],
      [0.18, 0.0, 0.01],
      [0.18, 0.06, 0.01],
      [[0.0, 0.0, 1.0], [-1.0, 0.0, 0.0]],
      intoX);
    function seam():materia.project.SceneArtifact.SceneArtifactWeld return {
      frame: "plate",
      metal: "plate",
      path: [line()],
      legSize: 0.005,
      passes: [{
        name: "single",
        offset: [0.0, 0.0],
        interpassDwell: 0.0,
        process: {
          wireSpeed: 8.0,
          voltage: 24.0,
          travelSpeed: 0.01,
          approach: 0.05,
          startDwell: 0.2,
          craterDwell: 0.3,
          burnback: 0.1
        }
      }]
    };
    function mission(weld:materia.project.SceneArtifact.SceneArtifactWeld):materia.project.SceneArtifact.SceneArtifactMission return {steps: [{
      kind: "weld",
      weld: weld
    }]};
    final baseData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false,
      [torch()]);
    final backMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [mission(seam())]))).missions;
    final back = backMissions == null ? null : backMissions[0];
    if (back == null
      || back.steps.length != 1 || back.steps[0].weld == null) {
      throw "weld mission round trip lost the weld";
    }
    final weld:materia.project.SceneArtifact.SceneArtifactWeld = back.steps[0].weld
      ?? throw Exception("Missing weld");
    check(weld.frame == "plate" && weld.path.length == 1 && weld.path[0].seam == "plate:f3|upright:f7"
      && weld.path[0].joint == "fillet" && weld.path[0].faces[0].member == "plate" && weld.path[0].faces[1].face == "f7"
      && weld.path[0].kind == "line" && weld.metal == "plate" && weld.path[0].stop.position[0] == 0.18
      && weld.path[0].normals[1][1] == -1.0 && weld.legSize == 0.005 && weld.passes[0].process.wireSpeed == 8.0
      && weld.passes[0].process.travelSpeed == 0.01 && weld.passes[0].process.startDwell == 0.2
      && weld.passes[0].process.craterDwell == 0.3 && weld.passes[0].process.burnback == 0.1,
      "weld mission round trip including both dwells");
    function withWeld(w:SceneArtifactWeld, ?frame:String, ?metal:String, ?path:Array<SceneArtifactWeldSegment>,
        ?legSize:Float, ?passes:Array<SceneArtifactWeldPass>, ?trackingSensor:String):SceneArtifactWeld return {
          frame: frame ?? w.frame,
          metal: metal ?? w.metal,
          path: path ?? w.path,
          legSize: legSize ?? w.legSize,
          passes: passes ?? w.passes,
          trackingSensor: trackingSensor ?? w.trackingSensor
        };
    function withSeg(g:SceneArtifactWeldSegment, ?kind:String, ?faces:Array<SceneArtifactWeldFace>, ?joint:String,
        ?start:SceneArtifactTorchPose, ?stop:SceneArtifactTorchPose,
        ?normals:Array<Array<Float>>):SceneArtifactWeldSegment return {
          kind: kind ?? g.kind,
          seam: g.seam,
          faces: faces ?? g.faces,
          joint: joint ?? g.joint,
          start: start ?? g.start,
          stop: stop ?? g.stop,
          normals: normals ?? g.normals
        };
    function withPass(p:SceneArtifactWeldPass, ?offset:Array<Float>, ?interpassDwell:Float,
        ?process:SceneArtifactWeldProcess, ?weave:SceneArtifactWeldWeave):SceneArtifactWeldPass return {
          name: p.name,
          offset: offset ?? p.offset,
          interpassDwell: interpassDwell ?? p.interpassDwell,
          process: process ?? p.process,
          weave: weave ?? p.weave
        };
    function withProc(p:SceneArtifactWeldProcess, ?wireSpeed:Float, ?travelSpeed:Float, ?approach:Float,
        ?craterDwell:Float, ?burnback:Float):SceneArtifactWeldProcess return {
          wireSpeed: wireSpeed ?? p.wireSpeed,
          voltage: p.voltage,
          travelSpeed: travelSpeed ?? p.travelSpeed,
          approach: approach ?? p.approach,
          startDwell: p.startDwell,
          craterDwell: craterDwell ?? p.craterDwell,
          burnback: burnback ?? p.burnback
        };
    final tracked = withWeld(seam(), null, null, null, null, null, "torch/profiler");
    rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
      false, [mission(tracked)])), "Tracked weld without its CAD laser sensor");
    final laserData = withData(baseData, null, null, null, false, null, null, null, false, null, false, null, false,
      null, false, [{
        kind: "laser",
        id: "torch/profiler",
        mount: {occurrence: "torch", connector: "tcp"},
        updateRate: 50.0,
        laser: {
          width: 256,
          height: 64,
          fovY: 0.4,
          nearMeters: 0.02,
          farMeters: 0.25,
          sheetNormal: [0.0, 0.0, 1.0],
          sheetOffsetMeters: 0.0,
          transverseAxis: [0.0, -1.0, 0.0],
          maxSurfaceStepMeters: 0.01,
          deliveryLatencySeconds: 0.02
        }
      }]);
    final trackedMissions = SceneArtifact.decode(SceneArtifact.encode(withData(laserData, null, null, null, false, null,
      null, null, false, null, false, [mission(tracked)]))).missions;
    final trackedBack = trackedMissions == null ? null : trackedMissions[0];
    if (trackedBack == null) throw "Tracked mission was lost";
    final restoredTracked:materia.project.SceneArtifact.SceneArtifactWeld = trackedBack.steps[0].weld
      ?? throw Exception("Missing tracked weld");
    check(restoredTracked.trackingSensor == "torch/profiler", "Tracked weld keeps its CAD sensor binding");
    rejects(() -> SceneArtifact.encode(withData(laserData, null, null, null, false, null, null, null, false, null,
      false, [mission(withWeld(tracked, null, null, null, null, null, "missing"))])),
      "Tracked weld bound to an unknown sensor");
    final stowMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [{steps: [{kind: "weld", weld: seam()}, {kind: "stow"}]}]))).missions;
    final stowBack = stowMissions == null ? null : stowMissions[0];
    check(stowBack != null && stowBack.steps.length == 2 && stowBack.steps[1].kind == "stow",
      "welding stow mission round trip");
    // A chained seam is one weld of several segments, each with its own faces.
    final chain = withWeld(seam(), null, null, [line(), second()]);
    final chainMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [mission(chain)]))).missions;
    final chainBack = chainMissions == null ? null : chainMissions[0];
    if (chainBack == null) throw "chained weld round trip lost the mission";
    final chained:materia.project.SceneArtifact.SceneArtifactWeld = chainBack.steps[0].weld
      ?? throw Exception("Missing chained weld");
    check(chained.path.length == 2 && chained.path[1].normals[1][0] == -1.0 && chained.path[1].stop.position[1] == 0.06,
      "a chained weld keeps its segments");
    // A weld without a path is rejected.
    final legacy =
      '{"seam":"plate:f3|upright:f7","joint":"fillet","metal":"plate","start":{"position":[0,0,0.01],"rotation":[0.96593,0,0,-0.25882]},'
      + '"stop":{"position":[0.18,0,0.01],"rotation":[0.96593,0,0,-0.25882]},"normals":[[0,0,1],[0,-1,0]],"legSize":0.005,'
      + '"process":{"wireSpeed":8,"voltage":24,"travelSpeed":0.01,"approach":0.05,"startDwell":0.2,"craterDwell":0.3,"burnback":0.1}}';
    rejects(() -> {
      JsonWire.decode<materia.project.SceneArtifact.SceneArtifactMission>('{"version":1,"value":[["1:steps",[{"version":1,"value":[["1:kind","weld"],["7:weld",'
        + legacy + ']]}]]]}')
        .unwrap();
    }, "a weld without a path");
    final bw = seam();
    final bg = bw.path[0];
    final bp = bw.passes[0];
    final bpr = bp.process;
    function bad(candidateWeld:SceneArtifactWeld, message:String):Void
      rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
        false, [mission(candidateWeld)])), message);
    bad(withWeld(bw, null, null, [withSeg(bg, null, [{member: "plate", face: "f3"}])]),
      "weld of a seam with one face");
    bad(withWeld(bw, null, null, [withSeg(bg, null, [{member: "ghost", face: bg.faces[0].face}, bg.faces[1]])]),
      "weld of a seam on an occurrence the assembly lacks");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, "butt")]), "weld of a joint that is not deposited");
    bad(withWeld(bw, null, null, [withSeg(bg, "arc")]), "weld of a segment that is not a line");
    bad(withWeld(bw, null, "ghost"), "weld metal on an occurrence the assembly lacks");
    bad(withWeld(bw, "ghost"), "weld placed by an occurrence the assembly lacks");
    bad(withWeld(bw, null, null, []), "weld of no path");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null,
      {position: [0.0, 0.0, 0.01], rotation: bg.stop.rotation})]), "weld of a seam with no length");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null,
      {position: bg.start.position, rotation: [0.0, 0.0, 0.0, 2.0]})]),
      "weld whose rotation is not a unit quaternion");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 1.0]])]),
      "weld with one face normal");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 2.0], bg.normals[1]])]),
      "weld with a face normal that is not a unit vector");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 1.0], [0.0, 0.0, -1.0]])]),
      "weld between parallel faces");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 1.0], [0.0, 0.0, 1.0]])]),
      "weld between the same face twice");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null,
      {position: bg.start.position, rotation: [0.0, 0.0, 0.0, 1.0]},
      {position: bg.stop.position, rotation: [0.0, 0.0, 0.0, 1.0]})]), "weld whose wire points out of the corner");
    bad(withWeld(bw, null, null, [
      line(),
      segment("plate:f3|plate:f9",
        [{member: "plate", face: "f3"}, {member: "plate", face: "f9"}],
        [0.5, 0.0, 0.01],
        [0.5, 0.06, 0.01],
        [[0.0, 0.0, 1.0], [-1.0, 0.0, 0.0]],
        intoX)
    ]), "a path whose segments do not join");
    bad(withWeld(bw, null, null, null, 0.0), "weld with no leg");
    bad(withWeld(bw, null, null, null, null, []), "weld with no passes");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, [0.0])]), "pass with one face offset");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, [-0.001, 0.0])]), "pass inside a face");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, Math.NaN)]), "nonfinite interpass dwell");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, null,
      {pattern: "unknown", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 0.05})]), "unknown weave pattern");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, null,
      {pattern: "sine", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 1.0})]),
      "edge dwells consume the weave period");
    final multipass = withWeld(bw, null, null, null, null, bw.passes.concat([{
      name: "cap",
      offset: [0.002, 0.003],
      interpassDwell: 0.5,
      process: bp.process,
      weave: {pattern: "triangle", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 0.05}
    }]));
    final passesMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [mission(multipass)]))).missions;
    final passesBack = passesMissions == null ? null : passesMissions[0];
    if (passesBack == null || passesBack.steps[0].weld == null) throw "multi-pass weld lost";
    final restored:materia.project.SceneArtifact.SceneArtifactWeld = passesBack.steps[0].weld
      ?? throw Exception("Missing restored weld");
    final cap = restored.passes[1];
    check(restored.passes.length == 2 && cap.name == "cap" && cap.offset[1] == 0.003 && cap.interpassDwell == 0.5
      && cap.weave != null && cap.weave.pattern == "triangle" && cap.weave.cyclesPerMetre == 100,
      "pass schedule round trip");

    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, 0.0))]),
      "weld with no wire speed");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, 25.0))]),
      "weld that asks the feeder for more wire than it can feed");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, Math.NaN))]),
      "weld that travels at no number");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, null, 0.0))]),
      "weld with no approach");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, null, null, -1.0))]),
      "weld with a negative crater dwell");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, null, null, null, 0.0))]),
      "weld with no burnback");
    // The robot's arm carries one tool: a mission cannot both pick and weld.
    rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [{kind: "weld", weld: seam()}, {kind: "pick", at: {occurrence: "plate", connector: "tcp"}}]}],
      false, [
        torch(),
        {
          kind: "suction",
          members: ["upright"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "upright", connector: "tcp"},
          suctionContacts: [{occurrence: "upright", connector: "tcp"}],
          channel: "cup.enable"
        }
      ])), "a mission that picks and welds");
    rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
      false, [mission(seam())], false, null, true)), "weld mission without a torch");
  }

  /** Force-search commissioning data is explicit, sensor-bound and stable before it reaches a mission. */
  public static function screwEntrySearchProfile():Void {
    final profile:materia.project.SceneArtifact.SceneArtifactScrewEntrySearch = {
      sensor: "tool/force-torque",
      maximumAgeSeconds: 0.02,
      contactForceN: 5,
      contactThresholdN: 2,
      confirmationSamples: 2,
      virtualMass: [80, 80, 80, 1, 1, 1],
      damping: [4000, 4000, 4000, 20, 20, 20],
      maximumLinearSpeed: 0.004,
      maximumAngularSpeed: 0.0008,
      maximumStepSeconds: 0.01,
      approachSpeed: 0.002,
      maximumForceN: 25,
      maximumTorqueNm: 2,
      maximumTravelMeters: 0.045,
      maximumTravelRadians: 0.06,
      maximumRunSeconds: 60,
      regionHalfUMeters: 0.0021,
      regionHalfVMeters: 0.0021,
      spiralRadiusMeters: 0.0016,
      spiralPitchMeters: 0.0004,
      spiralSpeed: 0.002,
      spiralTrackingGainPerSecond: 10,
      spiralTrackingToleranceMeters: 0.00015,
      entryAdvanceMeters: 0.0003,
      stallSeconds: 5
    };
    final sensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "force_torque",
      id: "tool/force-torque",
      mount: {occurrence: "tool", connector: "tcp"}
    };
    final tool:materia.project.SceneArtifact.SceneArtifactRobotTool = {
      kind: "screwdriver",
      members: ["tool"],
      contact: {occurrence: "tool", connector: "tcp"},
      channel: "tool/start",
      screwdriver: {
        bit: {kind: "hex", size: "5"},
        bitMember: "tool",
        directionChannel: "tool/direction",
        programChannel: "tool/program",
        vacuumChannel: "tool/vacuum",
        feedJoint: "tool/feed",
        spindleJoint: "tool/spindle",
        strokeEncoder: "tool/stroke",
        maxTorque: 20,
        maxSpeed: 1,
        strokeMm: 20,
        springRate: 10
      }
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      metresPerUnit: 0.001,
      lengthUnit: "mm",
      parts: [],
      robotTools: [tool],
      robotSensors: [sensor]
    };
    function withProfile(p:materia.project.SceneArtifact.SceneArtifactScrewEntrySearch,
        ?maximumAngularSpeed:Float, ?maximumStepSeconds:Float, ?approachSpeed:Float, ?maximumForceN:Float,
        ?contactThresholdN:Float, ?maximumRunSeconds:Float, ?spiralRadiusMeters:Float, ?spiralPitchMeters:Float,
        ?spiralSpeed:Float):materia.project.SceneArtifact.SceneArtifactScrewEntrySearch return {
          sensor: p.sensor,
          maximumAgeSeconds: p.maximumAgeSeconds,
          contactForceN: p.contactForceN,
          contactThresholdN: contactThresholdN ?? p.contactThresholdN,
          confirmationSamples: p.confirmationSamples,
          virtualMass: p.virtualMass,
          damping: p.damping,
          maximumLinearSpeed: p.maximumLinearSpeed,
          maximumAngularSpeed: maximumAngularSpeed ?? p.maximumAngularSpeed,
          maximumStepSeconds: maximumStepSeconds ?? p.maximumStepSeconds,
          approachSpeed: approachSpeed ?? p.approachSpeed,
          maximumForceN: maximumForceN ?? p.maximumForceN,
          maximumTorqueNm: p.maximumTorqueNm,
          maximumTravelMeters: p.maximumTravelMeters,
          maximumTravelRadians: p.maximumTravelRadians,
          maximumRunSeconds: maximumRunSeconds ?? p.maximumRunSeconds,
          regionHalfUMeters: p.regionHalfUMeters,
          regionHalfVMeters: p.regionHalfVMeters,
          spiralRadiusMeters: spiralRadiusMeters ?? p.spiralRadiusMeters,
          spiralPitchMeters: spiralPitchMeters ?? p.spiralPitchMeters,
          spiralSpeed: spiralSpeed ?? p.spiralSpeed,
          spiralTrackingGainPerSecond: p.spiralTrackingGainPerSecond,
          spiralTrackingToleranceMeters: p.spiralTrackingToleranceMeters,
          entryAdvanceMeters: p.entryAdvanceMeters,
          stallSeconds: p.stallSeconds
        };
    function accepted(hasScrews:Bool, approachMeters:Float = 0.04,
        ?p:materia.project.SceneArtifact.SceneArtifactScrewEntrySearch,
        ?d:materia.project.SceneArtifact.SceneArtifactData):Bool {
      try {
        @:privateAccess SceneArtifact.validateScrewEntrySearch(p ?? profile,
          hasScrews,
          approachMeters,
          d ?? data,
          function(detail:String):Void throw detail);
        return true;
      } catch (_:Exception) return false;
    }
    final spiral = ScrewEntrySearchBounds.spiralLengthMeters(0.0016, 0.0004);
    check(Math.abs(spiral - Math.PI * 0.0016 * 0.0016 / 0.0004) < 0.0004,
      "an Archimedean spiral's length is close to the area it covers over its pitch");
    check(Math.abs(ScrewEntrySearchBounds.minimumRunSeconds(0.04,
      0.0003, 0.002, 0.0016, 0.0004, 0.002) - (20.15 + spiral / 0.002)) < 1e-9,
      "the run bound covers the guarded descent and one full spiral");
    check(accepted(true), "a bounded force-search profile matches one mounted screwdriver sensor");
    check(!accepted(false), "force-search profile requires a screw step");
    check(!accepted(true, 0.045), "force-search travel covers the authored approach, entry advance and region");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, 30)),
      "force-search time covers the guarded descent and one full spiral");
    check(accepted(true, 0.04, withProfile(profile, null, null, null, null, null, 32)),
      "a run bound just above the descent and spiral is accepted");
    check(!accepted(true, 0.04, withProfile(profile, 0.002)),
      "angular speed over the run cannot exceed the commissioned angular travel bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, 0.005)),
      "the guarded descent cannot exceed the linear speed bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, null, null, 0.005)),
      "spiral speed must fit the linear speed bound");
    check(!accepted(true, 0.04, profile, withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, [{kind: sensor.kind, id: "other-sensor", mount: sensor.mount}])),
      "force-search profile rejects a missing named sensor");
    check(!accepted(true, 0.04, profile, withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, [{
        kind: sensor.kind,
        id: profile.sensor,
        mount: {occurrence: "other-tool", connector: sensor.mount.connector}
      }])),
      "force-search profile rejects a sensor mounted off the screwdriver");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, 4)),
      "the regulated contact force stays below the hard force bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, 5)),
      "contact is confirmed below the force the regulation holds");
    check(!accepted(true, 0.04, withProfile(profile, null, 0.1)),
      "force-search profile rejects an unstable admittance step");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, 0.002)),
      "the spiral and its tracking tolerance fit the registered region");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, null, 0.002)),
      "the spiral pitch is below its radius");
    check(accepted(true), "the restored profile is accepted again");
    final engagement:materia.project.SceneArtifact.SceneArtifactScrewEngagement = {
      mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread,
      maximumAxialForceN: 25,
      threadStiffnessNPerM: 1.0e7
    };
    final mission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "screw"}],
      screwEntrySearch: profile,
      screwEngagement: engagement
    };
    final serialized = @:privateAccess SceneArtifact.encodeMission(mission);
    final decoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess SceneArtifact.decodeMission(serialized);
    check(decoded.screwEntrySearch != null && decoded.screwEntrySearch.sensor == profile.sensor
      && decoded.screwEntrySearch.contactForceN == 5 && decoded.screwEntrySearch.spiralPitchMeters == 0.0004
      && decoded.screwEntrySearch.entryAdvanceMeters == profile.entryAdvanceMeters
      && decoded.screwEntrySearch.stallSeconds == profile.stallSeconds && decoded.screwEntrySearch.damping[2] == 4000
      && decoded.screwEntrySearch.confirmationSamples == 2 && decoded.screwEngagement != null
      && decoded.screwEngagement.mode == engagement.mode && decoded.screwEngagement.maximumAxialForceN
      == engagement.maximumAxialForceN && decoded.screwEngagement.threadStiffnessNPerM == 1.0e7,
      "mission force-search and physical-thread selections survive their independent JSON fields");
    final toolChanger:materia.project.SceneArtifact.SceneArtifactToolChanger = {
      master: {occurrence: "robot/master", connector: "tool"},
      lockOutput: "changer.lock",
      lockedInput: "changer.locked",
      identityInputs: ["changer.id0", "changer.id1"],
      initialToolId: "gripper",
      maximumObservationAgeSeconds: 0.1,
      tools: [
        {
          id: "gripper",
          channel: "grip.close",
          occurrence: "robot/gripper",
          connector: "mount",
          dock: {occurrence: "dock/gripper", connector: "seat"},
          identityCode: 1
        },
        {
          id: "screwdriver",
          channel: "driver.start",
          occurrence: "robot/driver",
          connector: "mount",
          dock: {occurrence: "dock/driver", connector: "seat"},
          identityCode: 2
        }
      ]
    };
    final changerMission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "changeTool", targetToolId: "screwdriver"}],
      toolChanger: toolChanger
    };
    final changerBytes = @:privateAccess SceneArtifact.encodeMission(changerMission);
    final changerDecoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess SceneArtifact.decodeMission(changerBytes);
    check(changerDecoded.toolChanger != null && changerDecoded.toolChanger.initialToolId == "gripper"
      && changerDecoded.toolChanger.identityInputs[1] == "changer.id1"
      && changerDecoded.toolChanger.tools[1].identityCode == 2 && changerDecoded.steps[0].targetToolId == "screwdriver",
      "tool changer CAD interfaces, measured identity and change step round trip independently");
    final changerJson = JsonWire.encode(changerMission);
    rejects(() -> JsonWire.decode<materia.project.SceneArtifact.SceneArtifactMission>(changerJson.replace('"6:identityCode",2',
      '"6:identityCode",2.5')).unwrap(),
      "tool changer decoder rejects fractional physical identity codes");
    final noThreadForce:materia.project.SceneArtifact.SceneArtifactScrewEngagement =
      {mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread};
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(noThreadForce,
      true,
      function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit force cap");
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement({
      mode: engagement.mode,
      maximumAxialForceN: 0,
      threadStiffnessNPerM: engagement.threadStiffnessNPerM
    }, true, function(detail:String):Void throw detail),
      "Physical thread mode rejects a non-positive force cap");
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement({
      mode: engagement.mode,
      maximumAxialForceN: 25,
      threadStiffnessNPerM: null
    }, true, function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit thread stiffness");
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(engagement,
      false,
      function(detail:String):Void throw detail),
      "Physical thread mode requires a screw mission");
    final processWithForce:materia.project.SceneArtifact.SceneArtifactScrewEngagement = {
      mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.ProcessModel,
      maximumAxialForceN: 25
    };
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(processWithForce,
      true,
      function(detail:String):Void throw detail),
      "Process-model mode cannot declare a physical thread force cap");
  }
}
