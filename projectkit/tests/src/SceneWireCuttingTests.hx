import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneWireCutting;
import materia.project.SceneWireCutting.SceneCuttingWire;
import materia.project.SceneWireCutting.SceneWireCuttingCodec;
import std.bytes.Bytes;

class SceneWireCuttingTests {
  static var checks:Int = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function refuses(action:Void->Void, message:String, ?fragment:String):Void {
    var error = "";
    try action() catch (caught:Exception) error = '$caught';
    check(error.length > 0 && (fragment == null || error.indexOf(fragment) >= 0), message + ": " + error);
  }

  static function fixture():SceneArtifactData {
    var vertices = Bytes.alloc(96);
    var normals = Bytes.alloc(96);
    var indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var frame = AssemblyFrames.identity();
    var axes = ["x", "y", "u", "v"];
    var bodies = ["base", "leftX", "leftZ", "rightX", "rightZ"];
    var definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cutter",
      lengthUnit: "m",
      definitions: [{
        id: "body",
        connectors: [
          {name: "seat", frame: frame},
          {name: "wire0", frame: frame},
          {name: "wire1", frame: frame}
        ]
      }],
      occurrences: [
        for (id in bodies.concat(["stock", "spring0", "spring1", "supply"])) {
          id: id, definition: "body", initialPose: frame
        }
      ],
      joints: [
        for (i in 0...4) {
          id: axes[i],
          type: Prismatic,
          role: Tree,
          parent: bodies[i],
          child: bodies[i + 1],
          parentConnector: "seat",
          childConnector: "seat",
          axis: {x: i % 2 == 0 ? 1.0 : 0.0, y: 0.0, z: i % 2 == 1 ? 1.0 : 0.0},
          limits: {lower: 0.0, upper: 2.0, velocity: null, effort: null},
          defaultValue: 0.0
        }
      ]
    };
    function wire(i:Int):SceneCuttingWire return {
      id: 'wire$i',
      spring: 'spring$i',
      left: {plane: -0.5, x0: 0.0, z0: i * 0.02, mount: {occurrence: "leftZ", connector: 'wire$i'}},
      right: {plane: 0.5, x0: 0.0, z0: i * 0.02, mount: {occurrence: "rightZ", connector: 'wire$i'}},
      restLength: 1.0,
      springStroke: 0.05,
      diameter: 0.0004,
      thermal: {assumed: true, resistance: 10.0, coefficient: 0.0004, referenceCelsius: 20.0, capacity: 1.0, loss: 0.06}
    };
    var job:SceneWireCutting = {
      program: {
        source: "G21\nG90\nM3 S100\nG4 P10\nG1 X100 Y100 Z100 A100 F200\nM5\nM2\n",
        stocks: ["stock"],
        target: "target",
        loop: false,
        controller: {stepTickHz: 100000}
      },
      axes: axes,
      channelScope: "cabinet/wire",
      wires: [wire(0), wire(1)],
      material: {name: "EPS", k0: 0.00015, k1: 5e-8, minKerf: 0.0001, maxKerf: 0.003, assumed: true},
      heatTransfer: {conductancePerLength: 0.2, cuttingOnsetCelsius: 160.0, assumed: true},
      supply: {
        mount: "supply",
        heater: "wire",
        slot: 0,
        maxVolts: 70.0,
        ratedCurrent: 15.0,
        nominalResistance: 10.8,
        nominalCelsius: 220.0,
        settlingSeconds: 10.0,
        ambient: 20.0,
        thermalAssumed: true,
        transformerCapacity: 500.0,
        transformerLoss: 2.0,
        ratedRise: 40.0,
        cutoutCelsius: 100.0
      },
      mach3: {
        axisLetters: ["X", "Y", "Z", "A"],
        workOffsets: [for (i in 0...6)[i * 0.01, 0.0, 0.0, 0.0]],
        fullScaleS: 1000.0,
        fullScaleWatts: 100.0,
        powerScale: "voltage",
        dwellPSeconds: 1.0
      },
      maxKerf: 0.003,
      tolerance: 0.00005
    };
    return {
      metresPerUnit: 1.0,
      lengthUnit: "m",
      parts: [
        for (id in ["body", "target"]) {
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
        }
      ],
      assemblyDefinition: definition,
      wireCutting: job
    };
  }

  public static function run():Int {
    checks = 0;
    var data = fixture();
    var bytes = SceneArtifact.encode(data);
    var decoded = SceneArtifact.decode(bytes).wireCutting;
    var original = data.wireCutting;
    if (original == null) throw "wire fixture has no job";
    if (decoded == null) throw "wire scene lost its job";
    check(decoded.program.source == original.program.source && decoded.program.target == "target"
      && decoded.program.loop == false && decoded.program.stocks.join(",") == "stock",
      "wire program envelope round trip");
    check(decoded.axes.join(",") == "x,y,u,v" && decoded.channelScope == "cabinet/wire" && decoded.wires.length == 2
      && decoded.wires[1].spring == "spring1" && decoded.wires[1].right.z0 == 0.02,
      "installed wires retain order and spring identity");
    check(decoded.material.assumed && decoded.material.k1 == 5e-8 && decoded.supply.nominalResistance == 10.8
      && decoded.wires[0].thermal.assumed && decoded.supply.thermalAssumed
      && decoded.wires[0].thermal.coefficient == 0.0004
      && decoded.supply.cutoutCelsius == 100.0,
      "wire thermal/calibration assumptions survive decoding");
    check(decoded.mach3.axisLetters.join(",") == "X,Y,Z,A" && decoded.mach3.powerScale == "voltage"
      && decoded.mach3.dwellPSeconds == 1 && decoded.mach3.workOffsets[5][0] == 0.05,
      "Mach3 conventions round trip");
    check(decoded.heatTransfer.assumed && decoded.heatTransfer.conductancePerLength == 0.2
      && decoded.heatTransfer.cuttingOnsetCelsius == 160,
      "independent heat-transfer coefficients survive decoding");
    check(decoded.wires[1].left.mount.occurrence == "leftZ" && decoded.wires[1].right.mount.connector == "wire1",
      "physical guide CAD seats survive decoding");
    var old = bytes.sub(0, bytes.length);
    old.setInt32(4, SceneArtifact.VERSION - 1);
    refuses(() -> SceneArtifact.decode(old), "old wire artifacts must be regenerated",
      'expected v${SceneArtifact.VERSION}');
    var borrowed = SceneArtifact.decodeView(bytes).wireCutting;
    check(borrowed != null && borrowed.maxKerf == 0.003 && borrowed.tolerance == 0.00005,
      "wire process preserved by borrowed scene decoding");

    function invalid(change:SceneWireCutting->Void, message:String):Void {
      var item = fixture();
      var job = item.wireCutting;
      if (job == null) throw "wire fixture has no job";
      change(job);
      refuses(() -> SceneArtifact.encode(item), message);
    }

    invalid(job -> {
      job.axes = ["x", "y", "u", "u"];
    }, "duplicate tower axis");
    invalid(job -> {
      job.axes = ["x", "y", "u", "absent"];
    }, "unknown tower axis");
    invalid(job -> {
      job.axes.pop();
    }, "missing tower axis");
    invalid(job -> {
      job.program.stocks = [];
    }, "wire process needs stock");
    invalid(job -> {
      job.program.stocks = ["missing"];
    }, "unknown wire stock");
    invalid(job -> {
      job.program.stocks = ["stock", "stock"];
    }, "duplicate wire stock");
    invalid(job -> {
      job.program.target = "missing";
    }, "unknown wire target");
    invalid(job -> {
      job.program.source = "";
    }, "wire process needs source");
    invalid(job -> {
      job.program.controller = null;
    }, "wire process needs step rate");
    invalid(job -> {
      job.program.controller = {stepTickHz: 0};
    }, "wire process needs positive step rate");
    invalid(job -> {
      job.program.controllerId = "absent";
    }, "unknown wire controller");
    invalid(job -> {
      job.channelScope = "../wire";
    }, "invalid wire process namespace");
    invalid(job -> {
      job.wires = [];
    }, "wire set must be installed");
    invalid(job -> {
      job.wires[1].id = "wire0";
    }, "duplicate wire identity");
    invalid(job -> {
      job.wires[1].spring = "spring0";
    }, "duplicate spring identity");
    invalid(job -> {
      job.wires[0].spring = "missing";
    }, "missing spring occurrence");
    invalid(job -> {
      job.wires[0].left.plane = 0.5;
    }, "coincident guide planes");
    invalid(job -> {
      job.wires[1].right.plane = 0.6;
    }, "wire tower planes disagree");
    invalid(job -> {
      job.wires[1].left.x0 = 0.01;
    }, "installed wire offsets disagree at guides");
    invalid(job -> {
      job.wires[0].right.z0 = Math.NaN;
    }, "nonfinite wire guide");
    invalid(job -> {
      job.wires[0].left.mount.occurrence = "missing";
    }, "missing physical guide occurrence");
    invalid(job -> {
      job.wires[0].right.mount.connector = "missing";
    }, "missing physical guide connector");
    invalid(job -> {
      job.wires[0].restLength = 0.0;
    }, "zero wire length");
    invalid(job -> {
      job.wires[0].springStroke = 0.0;
    }, "zero spring stroke");
    invalid(job -> {
      job.wires[0].diameter = 0.004;
    }, "wire exceeds process kerf bound");
    invalid(job -> {
      job.maxKerf = 0.005;
      job.wires[0].diameter = job.material.maxKerf + 0.0001;
    }, "wire exceeds material kerf bound");
    invalid(job -> {
      job.wires[0].thermal.capacity = 0.0;
    }, "zero wire thermal capacity");
    invalid(job -> {
      job.wires[0].thermal.coefficient = -0.001;
    }, "negative resistance coefficient");
    invalid(job -> {
      job.wires[1].thermal.resistance = 11.0;
    }, "R(T) differs from power binding");
    invalid(job -> {
      job.material.k1 = 0.0;
    }, "zero calibrated kerf slope");
    invalid(job -> {
      job.heatTransfer.conductancePerLength = 0;
    }, "zero foam heat transfer");
    invalid(job -> {
      job.heatTransfer.cuttingOnsetCelsius = job.supply.ambient;
    }, "cutting onset must exceed ambient");
    invalid(job -> {
      job.heatTransfer.cuttingOnsetCelsius = Math.NaN;
    }, "nonfinite cutting onset");
    invalid(job -> {
      job.material.maxKerf = 0.004;
    }, "material exceeds process kerf bound");
    invalid(job -> {
      job.material.minKerf = 0.003;
    }, "material bounds must increase");
    invalid(job -> {
      job.supply.mount = "missing";
    }, "supply must be installed");
    invalid(job -> {
      job.supply.slot = 8;
    }, "invalid virtual heater slot");
    invalid(job -> {
      job.supply.ratedCurrent = 0.0;
    }, "zero supply current rating");
    invalid(job -> {
      job.supply.cutoutCelsius = 20.0;
    }, "cutout must exceed ambient");
    invalid(job -> {
      job.supply.settlingSeconds = -1.0;
    }, "negative settling interval");
    invalid(job -> {
      job.tolerance = 0.0;
    }, "zero process tolerance");
    invalid(job -> {
      job.mach3.axisLetters = ["X", "Y", "A", "U"];
    }, "Mach3 canonical axis alias");
    invalid(job -> {
      job.mach3.workOffsets = [];
    }, "work offsets must cover G54 through G59");
    invalid(job -> {
      job.mach3.workOffsets[0] = [0.0, 0.0, 0.0];
    }, "work offsets need four axes");
    invalid(job -> {
      job.mach3.workOffsets[2][1] = Math.NaN;
    }, "work offsets must be finite");
    invalid(job -> {
      job.mach3.powerScale = "guess";
    }, "power mapping must be explicit");
    invalid(job -> {
      job.mach3.dwellPSeconds = 0.01;
    }, "Mach3 dwell units must be configured");
    invalid(job -> {
      job.mach3.fullScaleWatts = 1000.0;
    }, "S range cannot exceed supply volts");

    var competing:Array<SceneArtifactData->Void> = [(item:SceneArtifactData) -> {
      item.printing = {
        source: "M2",
        axes: ["x", "y", "u"],
        extruder: "v",
        filamentDiameter: 0.00175,
        gearRadius: 0.003,
        maxFlow: 1e-8,
        pressureAdvance: 0.0,
        pressureAdvanceWindow: 0.04,
        meltLag: 0.0,
        rampLength: 0.001,
        heaters: [],
        controller: {stepTickHz: 40000},
        minExtrusionTemperature: 170.0
      };
    },
      (item:SceneArtifactData) -> {
      item.machining = {
        program: "M2",
        axes: ["x", "y", "u"],
        spindle: "base",
        channelScope: "",
        workOffset: [0.0, 0.0, 0.0],
        tools: [],
        stocks: []
      };
    },
      (item:SceneArtifactData) -> {
      item.missions = [];
    }];
    for (change in competing) {
      var item = fixture();
      change(item);
      refuses(() -> SceneArtifact.encode(item), "wire cutting owns execution exclusively",
        "wire cutting needs exclusive execution ownership");
    }
    for (digital in [false, true]) {
      var item = fixture();
      item.machineMotion = digital ? {belts: [], digitalProgram: {durationSec: 1.0, events: [], loop: false}} : {
        belts: [], program: {
          axes: ["x"],
          waypoints: [[0.0], [0.1]],
          loop: false,
          positionTolerance: 0.001
        }
      };
      refuses(() -> SceneArtifact.encode(item), "wire cutting excludes competing motion programs",
        "wire cutting needs exclusive execution ownership");
    }

    var cell = fixture();
    var cellJob = cell.wireCutting;
    if (cellJob == null) throw "wire fixture has no job";
    cellJob.program.controllerId = "cnc";
    var cellControllers = [{
      id: "cnc",
      kind: CabinetKind.Cnc,
      joints: ["x", "y", "u", "v"],
      sensors: [],
      channels: [],
      analogChannels: []
    }];
    cell.controllers = cellControllers;
    cell.signals = [];
    var cellRestored = SceneArtifact.decode(SceneArtifact.encode(cell)).wireCutting;
    check(cellRestored != null && cellRestored.program.controllerId == "cnc",
      "wire job retains named controller ownership");
    cellControllers[0].joints = ["x", "y", "u"];
    refuses(() -> SceneArtifact.encode(cell), "wire controller must own every tower axis",
      "uses a tower axis owned by another controller");

    // Strict typed @:wire decoding rejects malformed or incomplete wire payloads.
    var wireEncoded = SceneWireCuttingCodec.encode(original);
    var wireDecoded = SceneWireCuttingCodec.decode(wireEncoded);
    check(wireDecoded.axes.join(",") == "x,y,u,v" && wireDecoded.heatTransfer.conductancePerLength == 0.2,
      "direct typed wire codec round trip");
    var badSlotString = wireEncoded.replace('["3:slot",0]', '["3:slot","0"]');
    var badSlotFloat = wireEncoded.replace('["3:slot",0]', '["3:slot",0.5]');
    var badAssumed = wireEncoded.replace('["6:assumed",true]', '["6:assumed","false"]');
    var missingHeatTransfer = wireEncoded.replace('"6:heatTransfer"', '"99:removed"');
    check(badSlotString != wireEncoded && badSlotFloat != wireEncoded && badAssumed != wireEncoded
      && missingHeatTransfer != wireEncoded, "wire corruption fixtures modify encoded payload");
    for (bad in [
      "{}",
      "[]",
      '[["1:program",[["1:source","M2"],["2:stocks",[]]]]]',
      badSlotString,
      badSlotFloat,
      badAssumed,
      missingHeatTransfer
    ]) refuses(() -> SceneWireCuttingCodec.decode(bad), "malformed or incomplete wire payload rejected");

    var coupled = fixture();
    var coupledDefinition = coupled.assemblyDefinition;
    if (coupledDefinition == null) throw "wire fixture has no assembly";
    coupledDefinition.couplings = [{id: "coupled-towers", source: "x", target: "u", ratio: 1.0, offset: 0.0}];
    refuses(() -> SceneArtifact.encode(coupled), "wire tower axes cannot be coupled followers");

    var truncated = bytes.sub(0, bytes.length - 1);
    refuses(() -> SceneArtifact.decode(truncated), "truncated wire payload");
    println('Wire-cutting scene: $checks assertions passed');
    return checks;
  }
}
