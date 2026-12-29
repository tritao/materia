import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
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
import std.bytes.Bytes;
import std.wire.JsonWire;

/** Process tools in a scene artifact: the welding torch and the tool changer. */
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
    final bothData = withData(data, {robotTools: [
      torch(),
      {
        kind: "suction",
        members: ["plate"],
        contact: {occurrence: "plate", connector: "tcp"},
        channel: "cup.enable"
      }
    ]});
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
      rejects(() -> SceneArtifact.encode(withData(data, {robotTools: [tool]})), message);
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
    rejects(() -> SceneArtifact.encode(withData(data, {robotTools: [torch(), secondTorch]})), "a second torch");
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
    final baseData = withData(data, {robotTools: [torch()]});
    final backMissions =
      SceneArtifact.decode(SceneArtifact.encode(withData(baseData, {missions: [mission(seam())]}))).missions;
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
    rejects(() -> SceneArtifact.encode(withData(baseData, {missions: [mission(tracked)]})),
      "Tracked weld without its CAD laser sensor");
    final laserData = withData(baseData, {robotSensors: [{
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
    }]});
    final trackedMissions =
      SceneArtifact.decode(SceneArtifact.encode(withData(laserData, {missions: [mission(tracked)]}))).missions;
    final trackedBack = trackedMissions == null ? null : trackedMissions[0];
    if (trackedBack == null) throw "Tracked mission was lost";
    final restoredTracked:materia.project.SceneArtifact.SceneArtifactWeld = trackedBack.steps[0].weld
      ?? throw Exception("Missing tracked weld");
    check(restoredTracked.trackingSensor == "torch/profiler", "Tracked weld keeps its CAD sensor binding");
    rejects(() -> SceneArtifact.encode(withData(laserData,
      {missions: [mission(withWeld(tracked, null, null, null, null, null, "missing"))]})),
      "Tracked weld bound to an unknown sensor");
    final stowMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, {missions: [{steps: [
      {kind: "weld", weld: seam()},
      {kind: "stow"}
    ]}]}))).missions;
    final stowBack = stowMissions == null ? null : stowMissions[0];
    check(stowBack != null && stowBack.steps.length == 2 && stowBack.steps[1].kind == "stow",
      "welding stow mission round trip");
    // A chained seam is one weld of several segments, each with its own faces.
    final chain = withWeld(seam(), null, null, [line(), second()]);
    final chainMissions =
      SceneArtifact.decode(SceneArtifact.encode(withData(baseData, {missions: [mission(chain)]}))).missions;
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
    final pathless =
      JsonWire.decode<materia.project.SceneArtifact.SceneArtifactMission>('{"version":1,"value":[["6:steps",[{"version":1,"value":[["1:kind","weld"],["8:weld",'
      + legacy + ']]}]]]}')
      .unwrap();
    rejects(() -> SceneArtifact.encode(withData(baseData, {missions: [pathless], robotTools: [torch()]})),
      "a weld without a path");
    final bw = seam();
    final bg = bw.path[0];
    final bp = bw.passes[0];
    final bpr = bp.process;
    function bad(candidateWeld:SceneArtifactWeld, message:String):Void
      rejects(() -> SceneArtifact.encode(withData(baseData, {missions: [mission(candidateWeld)]})), message);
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
    final passesMissions =
      SceneArtifact.decode(SceneArtifact.encode(withData(baseData, {missions: [mission(multipass)]}))).missions;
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
    rejects(() -> SceneArtifact.encode(withData(baseData, {
      missions: [{steps: [{kind: "weld", weld: seam()}, {kind: "pick", at: {occurrence: "plate", connector: "tcp"}}]}],
      robotTools: [
        torch(),
        {
          kind: "suction",
          members: ["upright"],
          contact: {occurrence: "upright", connector: "tcp"},
          channel: "cup.enable"
        }
      ]
    })), "a mission that picks and welds");
    rejects(() -> SceneArtifact.encode(withData(baseData, {missions: [mission(seam())], clearTools: true})),
      "weld mission without a torch");
  }

  /** A tool changer's CAD interfaces and measured identities are plain mission data. */
  public static function toolChangerWire():Void {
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
  }
}
