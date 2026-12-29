import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachining;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactHeater;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;
import materia.toolpath.printing.ScenePrinting.SceneArtifactShaper;
import std.bytes.Bytes;
import std.text.StringBuilder;

/** Print jobs on scene artifacts, checked by their owner. */
class PrintingArtifactTests {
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

  /** A print job travels with its printer: its axes, extruder and heaters name only what the assembly has. */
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
    function joint(id:String,
        type:AssemblyJointType, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: AssemblyJointRole.Tree,
          parent: parent,
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: AssemblyVector(0.0, 0.0, 1.0),
          limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
          defaultValue: 0.0
        };
    final printer:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "printer",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "bed",
        "gantry",
        "carriage",
        "block",
        "gear",
        "sensor",
        "bedSensor"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        joint("y", AssemblyJointType.Prismatic, "bed", "gantry"),
        joint("x", AssemblyJointType.Prismatic, "gantry", "carriage"),
        joint("z", AssemblyJointType.Prismatic, "carriage", "block"),
        joint("e", AssemblyJointType.Continuous, "block", "gear")
      ]
    };
    function heater(name:String,
        slot:Int, mount:String, ?fan:String):SceneArtifactHeater {
      final made:SceneArtifactHeater = {
        name: name,
        sensor: name,
        slot: slot,
        mount: mount,
        target: 'heater.$name.target',
        feedsExtruder: name == "hotend",
        r0Ohm: 100000.0,
        t0Celsius: 25.0,
        beta: 3950.0,
        pullupOhm: 4700.0,
        vRef: 3.3,
        kp: 0.06,
        ki: 0.004,
        kd: 0.0,
        maxDuty: 1.0,
        maxTemperature: 275.0,
        bandCelsius: 3.0,
        pidRangeCelsius: 10.0,
        gainWindowSeconds: 28.0,
        gainMinCelsius: 2.0,
        hysteresisCelsius: 15.0,
        hysteresisWindowSeconds: 10.0,
        heatCapacity: 13.5,
        power: 40.0,
        loss: 0.12,
        fanLoss: 0.05,
        ambient: 22.0,
        fan: fan
      };
      return made;
    }
    final job:SceneArtifactPrinting = {
      source: "G21\nG90\nM83\nG1 X10 Y10 E0.5 F1200\n",
      axes: ["x", "y", "z"],
      extruder: "e",
      filamentDiameter: 1.75e-3,
      gearRadius: 3.65e-3,
      maxFlow: 15e-9,
      pressureAdvance: 0.04,
      pressureAdvanceWindow: 0.04,
      meltLag: 0.04,
      rampLength: 0.0005,
      minExtrusionTemperature: 170.0,
      heaters: [heater("hotend", 0, "sensor", "fan.part"), heater("bed", 1, "bedSensor")],
      controller: {stepTickHz: 40000}
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [part("body")],
      assemblyDefinition: printer
    };
    PrintingArtifact.attach(data, job);
    function withPrint(j:SceneArtifactPrinting, ?axes:Array<String>, ?extruder:String, ?gearRadius:Float,
        ?pressureAdvance:Float, ?heaters:Array<SceneArtifactHeater>,
        ?shaping:Array<SceneArtifactShaper>):SceneArtifactPrinting return {
          source: j.source,
          axes: axes ?? j.axes,
          extruder: extruder ?? j.extruder,
          filamentDiameter: j.filamentDiameter,
          gearRadius: gearRadius ?? j.gearRadius,
          maxFlow: j.maxFlow,
          pressureAdvance: pressureAdvance ?? j.pressureAdvance,
          pressureAdvanceWindow: j.pressureAdvanceWindow,
          meltLag: j.meltLag,
          rampLength: j.rampLength,
          minExtrusionTemperature: j.minExtrusionTemperature,
          heaters: heaters ?? j.heaters,
          controller: j.controller,
          shaping: shaping ?? j.shaping
        };
    function printScene(j:SceneArtifactPrinting, ?m:SceneArtifactMachining,
        clearDef:Bool = false):SceneArtifactData {
      final scene = PrintingArtifact.attach({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: [part("body")],
        assemblyDefinition: clearDef ? null : printer
      }, j);
      return m == null ? scene : MachiningArtifact.attach(scene, m);
    }
    final hotend = heater("hotend", 0, "sensor", "fan.part");
    final restored = PrintingArtifact.printing(load(data).extensions);
    if (restored == null) throw "print job round trip lost the job";
    check(restored.source == job.source && restored.axes.join(",") == "x,y,z"
      && restored.extruder == "e" && restored.filamentDiameter == 1.75e-3 && restored.gearRadius == 3.65e-3
      && restored.maxFlow == 15e-9 && restored.pressureAdvance == 0.04 && restored.meltLag == 0.04
      && restored.minExtrusionTemperature == 170.0 && restored.controller.stepTickHz == 40000,
      "print job round trip");
    check(restored.heaters.length == 2 && restored.heaters[0].fan == "fan.part" && restored.heaters[1].fan == null
      && restored.heaters[0].feedsExtruder && !restored.heaters[1].feedsExtruder && restored.heaters[1].slot == 1
      && restored.heaters[0].heatCapacity == 13.5 && restored.heaters[0].mount == "sensor",
      "print job heaters round trip");
    check(restored.shaping == null, "a job without shapers has none");
    final shaped = PrintingArtifact.printing(load(printScene(withPrint(job, null, null, null, null, null, [
      {axis: "x", kind: "mzv", frequency: 52.5, damping: 0.1},
      {axis: "y", kind: "ei", frequency: 40.0, damping: 0.05}
    ]))).extensions);
    check(shaped != null && shaped.shaping != null && shaped.shaping.length == 2 && shaped.shaping[0].axis == "x"
      && shaped.shaping[0].kind == "mzv" && shaped.shaping[0].frequency == 52.5 && shaped.shaping[1].damping == 0.05,
      "input shapers round trip");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "e", kind: "mzv", frequency: 50.0, damping: 0.1}]))), "a shaper on a joint that is no print axis");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, null, [
      {axis: "x", kind: "zv", frequency: 50.0, damping: 0.1},
      {axis: "x", kind: "zv", frequency: 50.0, damping: 0.1}
    ]))), "an axis shaped twice");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "x", kind: "wiggle", frequency: 50.0, damping: 0.1}]))), "a shaper of unknown kind");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "x", kind: "zv", frequency: 0.0, damping: 0.1}]))), "a shaper with no frequency");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "x", kind: "zv", frequency: 50.0, damping: 1.0}]))), "a shaper with a damping ratio of one");
    // The job's own rules.
    rejects(() -> load(printScene(withPrint(job, ["x", "y", "e"]))),
      "a print axis that does not slide");
    rejects(() -> load(printScene(withPrint(job, ["x", "x", "z"]))), "a repeated print axis");
    rejects(() -> load(printScene(withPrint(job, null, "x"))), "an extruder that is an axis");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null,
      [hotend, heater("bed", 0, "bedSensor")]))), "two heaters on one sensor slot");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null,
      [hotend, heater("bed", 1, "nowhere")]))), "a heater mounted on no occurrence");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null,
      [hotend, heater("bed", 1, "bedSensor", "fan.part")]))), "two heaters sharing a channel");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, [
      {
        name: hotend.name,
        sensor: hotend.sensor,
        slot: hotend.slot,
        mount: hotend.mount,
        target: hotend.target,
        feedsExtruder: hotend.feedsExtruder,
        r0Ohm: hotend.r0Ohm,
        t0Celsius: hotend.t0Celsius,
        beta: hotend.beta,
        pullupOhm: hotend.pullupOhm,
        vRef: hotend.vRef,
        kp: Math.NaN,
        ki: hotend.ki,
        kd: hotend.kd,
        maxDuty: hotend.maxDuty,
        maxTemperature: hotend.maxTemperature,
        bandCelsius: hotend.bandCelsius,
        pidRangeCelsius: hotend.pidRangeCelsius,
        gainWindowSeconds: hotend.gainWindowSeconds,
        gainMinCelsius: hotend.gainMinCelsius,
        hysteresisCelsius: hotend.hysteresisCelsius,
        hysteresisWindowSeconds: hotend.hysteresisWindowSeconds,
        heatCapacity: hotend.heatCapacity,
        power: hotend.power,
        loss: hotend.loss,
        fanLoss: hotend.fanLoss,
        ambient: hotend.ambient,
        fan: hotend.fan
      },
      heater("bed", 1, "bedSensor")
    ]))), "a heater with a tuning that is not a number");
    rejects(() -> load(printScene(withPrint(job, null, null, 0.0))),
      "an extruder gear with no radius");
    rejects(() -> load(printScene(withPrint(job, null, null, null, 2.0))),
      "a pressure advance of seconds");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, []))),
      "a print job with no heaters");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, [hotend]), {
      program: "M2\n",
      axes: ["x", "y", "z"],
      spindle: "gear",
      channelScope: "",
      workOffset: [0.0, 0.0, 0.0],
      tools: [],
      stocks: [],
      controller: {stepTickHz: 40000}
    })), "machining and printing together");
    rejects(() -> load(printScene(withPrint(job, null, null, null, null, [hotend]), null, true)),
      "a print job without its printer");
    // A program far past MessagePack's writer limit survives the extension framing.
    final lines = new StringBuilder();
    for (_ in 0...1000000) lines.append("G1 X10 Y10 E0.5\n");
    final long:SceneArtifactPrinting = {
      source: lines.toString(),
      axes: job.axes,
      extruder: job.extruder,
      filamentDiameter: job.filamentDiameter,
      gearRadius: job.gearRadius,
      maxFlow: job.maxFlow,
      pressureAdvance: job.pressureAdvance,
      pressureAdvanceWindow: job.pressureAdvanceWindow,
      meltLag: job.meltLag,
      rampLength: job.rampLength,
      minExtrusionTemperature: job.minExtrusionTemperature,
      heaters: job.heaters,
      controller: job.controller
    };
    final kept = PrintingArtifact.printing(load(printScene(long)).extensions);
    check(kept != null && kept.source == long.source, "a 16 MB print program round trips");
  }
}
