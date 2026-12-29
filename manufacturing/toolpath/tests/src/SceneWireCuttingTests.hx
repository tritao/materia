import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.toolpath.foam.SceneWireCutting;
import materia.toolpath.foam.SceneWireCutting.SceneCuttingWire;
import materia.toolpath.foam.SceneWireCutting.SceneWireCuttingCodec;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.toolpath.machining.SceneMachining.SceneArtifactController;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachining;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;
import std.bytes.Bytes;

class SceneWireCuttingTests {
  static var checks:Int = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function refuses(action:() -> Void, message:String, ?fragment:String):Void {
    var error = "";
    try action() catch (caught:Exception) error = '$caught';
    check(error != "" && (fragment == null || error.contains(fragment)), message + ": " + error);
  }

  static function fixture():SceneArtifactData {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    final frame = AssemblyFrames.identity();
    final axes = ["x", "y", "u", "v"];
    final bodies = ["base", "leftX", "leftZ", "rightX", "rightZ"];
    final definition:AssemblyDefinition = {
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
          axis: AssemblyVector(i % 2 == 0 ? 1.0 : 0.0, 0.0, i % 2 == 1 ? 1.0 : 0.0),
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
    final job:SceneWireCutting = {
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
        workOffsets: [for (i in 0...6) [i * 0.01, 0.0, 0.0, 0.0]],
        fullScaleS: 1000.0,
        fullScaleWatts: 100.0,
        powerScale: "voltage",
        dwellPSeconds: 1.0,
        cvTolerance: 0.00005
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
          comparisonTarget: id == "target",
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
      extensions: [WireCuttingArtifact.wireExtension(job)]
    };
  }

  static function wireJob(item:SceneArtifactData):Null<SceneWireCutting>
    return WireCuttingArtifact.wireCutting(item.extensions);

  static function withProcess(extensions:Null<Array<materia.project.SceneArtifactExtension>>,
      printing:Null<SceneArtifactPrinting>,
      machining:Null<SceneArtifactMachining>):Null<Array<materia.project.SceneArtifactExtension>> {
    var result = extensions;
    if (printing != null) result = SceneArtifactExtensions.put(result, PrintingArtifact.printingExtension(printing));
    if (machining != null)
      result = SceneArtifactExtensions.put(result, MachiningArtifact.machiningExtension(machining));
    return result;
  }

  public static function run():Int {
    checks = 0;
    final data = fixture();
    final bytes = SceneArtifact.encode(data);
    final restored = SceneArtifact.decode(bytes);
    SceneArtifactExtensions.validateWith(restored, ValidateExtensions([WireCuttingArtifact.validator()]));
    check([for (part in restored.parts) if (part.comparisonTarget == true) part.id].join(",") == "target",
      "comparison target flag round trip");
    final decoded = wireJob(restored);
    final original = wireJob(data);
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
    final old = bytes.sub(0, bytes.length);
    old.setInt32(4, SceneArtifact.VERSION - 1);
    refuses(() -> SceneArtifact.decode(old), "old wire artifacts must be regenerated",
      'expected v${SceneArtifact.VERSION}');
    final borrowed = wireJob(SceneArtifact.decodeView(bytes));
    check(borrowed != null && borrowed.maxKerf == 0.003 && borrowed.tolerance == 0.00005,
      "wire process preserved by borrowed scene decoding");

    final unmarked = fixture();
    unmarked.parts[1].comparisonTarget = false;
    refuses(() -> WireCuttingArtifact.validate(unmarked), "wire target must not be a physical body",
      "must be marked as a comparison target");

    function withData(item:SceneArtifactData, ?wireCutting:SceneWireCutting,
        ?printing:SceneArtifactPrinting,
        ?machining:SceneArtifactMachining,
        ?missions:Array<materia.project.SceneArtifact.SceneArtifactMission>,
        ?machineMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion,
        ?controllers:Array<materia.project.SceneArtifact.SceneArtifactCellController>,
        ?signals:Array<materia.project.SceneArtifact.SceneArtifactCellSignal>,
        ?assemblyDefinition:AssemblyDefinition):SceneArtifactData return {
          extensions: withProcess(wireCutting == null
            ? item.extensions : [WireCuttingArtifact.wireExtension(wireCutting)],
            printing, machining),
          lengthUnit: item.lengthUnit,
          metresPerUnit: item.metresPerUnit,
          parts: item.parts,
          assemblyDefinition: assemblyDefinition ?? item.assemblyDefinition,
          assemblyState: item.assemblyState,
          presentation: item.presentation,
          recipeDocument: item.recipeDocument,
          recipeDiagnostics: item.recipeDiagnostics,
          mobileBase: item.mobileBase,
          missions: missions ?? item.missions,
          robotTools: item.robotTools,
          robotSensors: item.robotSensors,
          machineMotion: machineMotion ?? item.machineMotion,
          controllers: controllers ?? item.controllers,
          signals: signals ?? item.signals,
          project: item.project
        };

    function withJob(j:SceneWireCutting, ?program:materia.toolpath.foam.SceneWireCutting.SceneWireProgram,
        ?axes:Array<String>, ?channelScope:String, ?wires:Array<SceneCuttingWire>,
        ?material:materia.toolpath.foam.SceneWireCutting.SceneWireMaterial,
        ?heatTransfer:materia.toolpath.foam.SceneWireCutting.SceneWireHeatTransfer,
        ?supply:materia.toolpath.foam.SceneWireCutting.SceneWireSupply,
        ?mach3:materia.toolpath.foam.SceneWireCutting.SceneWireMach3, ?maxKerf:Float,
        ?tolerance:Float):SceneWireCutting return {
          program: program ?? j.program,
          axes: axes ?? j.axes,
          channelScope: channelScope ?? j.channelScope,
          wires: wires ?? j.wires,
          material: material ?? j.material,
          heatTransfer: heatTransfer ?? j.heatTransfer,
          supply: supply ?? j.supply,
          mach3: mach3 ?? j.mach3,
          maxKerf: maxKerf ?? j.maxKerf,
          tolerance: tolerance ?? j.tolerance
        };

    function withProg(p:materia.toolpath.foam.SceneWireCutting.SceneWireProgram, ?source:String, ?stocks:Array<String>,
        ?target:String, ?controller:SceneArtifactController,
        clearController:Bool = false,
        ?controllerId:String):materia.toolpath.foam.SceneWireCutting.SceneWireProgram return {
          source: source ?? p.source,
          stocks: stocks ?? p.stocks,
          target: target ?? p.target,
          loop: p.loop,
          controller: clearController ? null : (controller ?? p.controller),
          controllerId: controllerId ?? p.controllerId
        };

    function withTower(t:materia.toolpath.foam.SceneWireCutting.SceneWireTower, ?plane:Float, ?x0:Float, ?z0:Float,
        ?mount:materia.project.SceneArtifact.SceneArtifactPlace):SceneWireCutting.SceneWireTower return {
          plane: plane ?? t.plane,
          x0: x0 ?? t.x0,
          z0: z0 ?? t.z0,
          mount: mount ?? t.mount
        };

    function withWire(w:SceneCuttingWire, ?id:String, ?spring:String,
        ?left:materia.toolpath.foam.SceneWireCutting.SceneWireTower,
        ?right:materia.toolpath.foam.SceneWireCutting.SceneWireTower, ?restLength:Float, ?springStroke:Float,
        ?diameter:Float, ?thermal:materia.toolpath.foam.SceneWireCutting.SceneWireThermal):SceneCuttingWire return {
          id: id ?? w.id,
          spring: spring ?? w.spring,
          left: left ?? w.left,
          right: right ?? w.right,
          restLength: restLength ?? w.restLength,
          springStroke: springStroke ?? w.springStroke,
          diameter: diameter ?? w.diameter,
          thermal: thermal ?? w.thermal
        };

    function withThermal(t:materia.toolpath.foam.SceneWireCutting.SceneWireThermal, ?resistance:Float,
        ?coefficient:Float,
        ?capacity:Float):materia.toolpath.foam.SceneWireCutting.SceneWireThermal return {
          assumed: t.assumed,
          resistance: resistance ?? t.resistance,
          coefficient: coefficient ?? t.coefficient,
          referenceCelsius: t.referenceCelsius,
          capacity: capacity ?? t.capacity,
          loss: t.loss
        };

    function withMat(m:materia.toolpath.foam.SceneWireCutting.SceneWireMaterial, ?k1:Float, ?minKerf:Float,
        ?maxKerf:Float):materia.toolpath.foam.SceneWireCutting.SceneWireMaterial return {
          name: m.name,
          k0: m.k0,
          k1: k1 ?? m.k1,
          minKerf: minKerf ?? m.minKerf,
          maxKerf: maxKerf ?? m.maxKerf,
          assumed: m.assumed
        };

    function withHeat(h:materia.toolpath.foam.SceneWireCutting.SceneWireHeatTransfer, ?conductancePerLength:Float,
        ?cuttingOnsetCelsius:Float):materia.toolpath.foam.SceneWireCutting.SceneWireHeatTransfer return {
          conductancePerLength: conductancePerLength ?? h.conductancePerLength,
          cuttingOnsetCelsius: cuttingOnsetCelsius ?? h.cuttingOnsetCelsius,
          assumed: h.assumed
        };

    function withSupply(s:materia.toolpath.foam.SceneWireCutting.SceneWireSupply, ?mount:String, ?slot:Int,
        ?ratedCurrent:Float, ?settlingSeconds:Float,
        ?cutoutCelsius:Float):materia.toolpath.foam.SceneWireCutting.SceneWireSupply return {
          mount: mount ?? s.mount,
          heater: s.heater,
          slot: slot ?? s.slot,
          maxVolts: s.maxVolts,
          ratedCurrent: ratedCurrent ?? s.ratedCurrent,
          nominalResistance: s.nominalResistance,
          nominalCelsius: s.nominalCelsius,
          settlingSeconds: settlingSeconds ?? s.settlingSeconds,
          ambient: s.ambient,
          thermalAssumed: s.thermalAssumed,
          transformerCapacity: s.transformerCapacity,
          transformerLoss: s.transformerLoss,
          ratedRise: s.ratedRise,
          cutoutCelsius: cutoutCelsius ?? s.cutoutCelsius
        };

    function withMach3(m:materia.toolpath.foam.SceneWireCutting.SceneWireMach3, ?axisLetters:Array<String>,
        ?workOffsets:Array<Array<Float>>, ?fullScaleWatts:Float, ?powerScale:String,
        ?dwellPSeconds:Float, ?cvTolerance:Float):materia.toolpath.foam.SceneWireCutting.SceneWireMach3 return {
          axisLetters: axisLetters ?? m.axisLetters,
          workOffsets: workOffsets ?? m.workOffsets,
          fullScaleS: m.fullScaleS,
          fullScaleWatts: fullScaleWatts ?? m.fullScaleWatts,
          powerScale: powerScale ?? m.powerScale,
          dwellPSeconds: dwellPSeconds ?? m.dwellPSeconds,
          cvTolerance: cvTolerance ?? m.cvTolerance
        };

    function invalid(change:(SceneWireCutting) -> SceneWireCutting, message:String):Void {
      final item = fixture();
      final job = wireJob(item);
      if (job == null) throw "wire fixture has no job";
      final nextJob = change(job);
      refuses(() -> WireCuttingArtifact.validate(withData(item, nextJob)), message);
    }

    invalid(job -> withJob(job, null, ["x", "y", "u", "u"]), "duplicate tower axis");
    invalid(job -> withJob(job, null, ["x", "y", "u", "absent"]), "unknown tower axis");
    invalid(job -> withJob(job, null, job.axes.slice(0, job.axes.length - 1)), "missing tower axis");
    invalid(job -> withJob(job, withProg(job.program, null, [])), "wire process needs stock");
    invalid(job -> withJob(job, withProg(job.program, null, ["missing"])), "unknown wire stock");
    invalid(job -> withJob(job, withProg(job.program, null, ["stock", "stock"])), "duplicate wire stock");
    invalid(job -> withJob(job, withProg(job.program, null, null, "missing")), "unknown wire target");
    invalid(job -> withJob(job, withProg(job.program, "")), "wire process needs source");
    invalid(job -> withJob(job, withProg(job.program, null, null, null, null, true)), "wire process needs step rate");
    invalid(job -> withJob(job, withProg(job.program, null, null, null, {stepTickHz: 0})),
      "wire process needs positive step rate");
    invalid(job -> withJob(job, withProg(job.program, null, null, null, null, false, "absent")),
      "unknown wire controller");
    invalid(job -> withJob(job, null, null, "../wire"), "invalid wire process namespace");
    invalid(job -> withJob(job, null, null, null, []), "wire set must be installed");
    invalid(job -> withJob(job, null, null, null, [job.wires[0], withWire(job.wires[1], "wire0")]),
      "duplicate wire identity");
    invalid(job -> withJob(job, null, null, null, [job.wires[0], withWire(job.wires[1], null, "spring0")]),
      "duplicate spring identity");
    invalid(job -> withJob(job, null, null, null, [withWire(job.wires[0], null, "missing"), job.wires[1]]),
      "missing spring occurrence");
    invalid(job -> withJob(job, null, null, null,
      [withWire(job.wires[0], null, null, withTower(job.wires[0].left, 0.5)), job.wires[1]]),
      "coincident guide planes");
    invalid(job -> withJob(job, null, null, null,
      [job.wires[0], withWire(job.wires[1], null, null, null, withTower(job.wires[1].right, 0.6))]),
      "wire tower planes disagree");
    invalid(job -> withJob(job, null, null, null,
      [job.wires[0], withWire(job.wires[1], null, null, withTower(job.wires[1].left, null, 0.01))]),
      "installed wire offsets disagree at guides");
    invalid(job -> withJob(job, null, null, null,
      [withWire(job.wires[0], null, null, null, withTower(job.wires[0].right, null, null, Math.NaN)), job.wires[1]]),
      "nonfinite wire guide");
    invalid(job -> withJob(job, null, null, null,
      [
        withWire(job.wires[0], null, null, withTower(job.wires[0].left, null, null, null,
          {occurrence: "missing", connector: job.wires[0].left.mount.connector})),
        job.wires[1]
      ]),
      "missing physical guide occurrence");
    invalid(job -> withJob(job, null, null, null,
      [
        withWire(job.wires[0], null, null, null, withTower(job.wires[0].right, null, null, null,
          {occurrence: job.wires[0].right.mount.occurrence, connector: "missing"})),
        job.wires[1]
      ]),
      "missing physical guide connector");
    invalid(job -> withJob(job, null, null, null,
      [withWire(job.wires[0], null, null, null, null, 0.0), job.wires[1]]), "zero wire length");
    invalid(job -> withJob(job, null, null, null,
      [withWire(job.wires[0], null, null, null, null, null, 0.0), job.wires[1]]), "zero spring stroke");
    invalid(job -> withJob(job, null, null, null,
      [withWire(job.wires[0], null, null, null, null, null, null, 0.004), job.wires[1]]),
      "wire exceeds process kerf bound");
    invalid(job -> withJob(job, null, null, null,
      [withWire(job.wires[0], null, null, null, null, null, null, job.material.maxKerf + 0.0001), job.wires[1]],
      null, null, null, null, 0.005), "wire exceeds material kerf bound");
    invalid(job -> withJob(job, null, null, null,
      [
        withWire(job.wires[0], null, null, null, null, null, null, null, withThermal(job.wires[0].thermal, null, null,
          0.0)),
        job.wires[1]
      ]), "zero wire thermal capacity");
    invalid(job -> withJob(job, null, null, null,
      [
        withWire(job.wires[0], null, null, null, null, null, null, null, withThermal(job.wires[0].thermal, null,
          -0.001)),
        job.wires[1]
      ]), "negative resistance coefficient");
    invalid(job -> withJob(job, null, null, null,
      [
        job.wires[0],
        withWire(job.wires[1], null, null, null, null, null, null, null,
          withThermal(job.wires[1].thermal, 11.0))
      ]), "R(T) differs from power binding");
    invalid(job -> withJob(job, null, null, null, null, withMat(job.material, 0.0)), "zero calibrated kerf slope");
    invalid(job -> withJob(job, null, null, null, null, null, withHeat(job.heatTransfer, 0)),
      "zero foam heat transfer");
    invalid(job -> withJob(job, null, null, null, null, null, withHeat(job.heatTransfer, null, job.supply.ambient)),
      "cutting onset must exceed ambient");
    invalid(job -> withJob(job, null, null, null, null, null, withHeat(job.heatTransfer, null, Math.NaN)),
      "nonfinite cutting onset");
    invalid(job -> withJob(job, null, null, null, null, withMat(job.material, null, null, 0.004)),
      "material exceeds process kerf bound");
    invalid(job -> withJob(job, null, null, null, null, withMat(job.material, null, 0.003)),
      "material bounds must increase");
    invalid(job -> withJob(job, null, null, null, null, null, null, withSupply(job.supply, "missing")),
      "supply must be installed");
    invalid(job -> withJob(job, null, null, null, null, null, null, withSupply(job.supply, null, 8)),
      "invalid virtual heater slot");
    invalid(job -> withJob(job, null, null, null, null, null, null, withSupply(job.supply, null, null, 0.0)),
      "zero supply current rating");
    invalid(job -> withJob(job, null, null, null, null, null, null, withSupply(job.supply, null, null, null, null,
      20.0)), "cutout must exceed ambient");
    invalid(job -> withJob(job, null, null, null, null, null, null, withSupply(job.supply, null, null, null, -1.0)),
      "negative settling interval");
    invalid(job -> withJob(job, null, null, null, null, null, null, null, null, null, 0.0), "zero process tolerance");
    invalid(job -> withJob(job, null, null, null, null, null, null, null, withMach3(job.mach3,
      ["X", "Y", "A", "U"])), "Mach3 canonical axis alias");
    invalid(job -> withJob(job, null, null, null, null, null, null, null, withMach3(job.mach3, null, [])),
      "work offsets must cover G54 through G59");
    invalid(job -> {
      final offsets = job.mach3.workOffsets.copy();
      offsets[0] = [0.0, 0.0, 0.0];
      return withJob(job, null, null, null, null, null, null, null, withMach3(job.mach3, null, offsets));
    }, "work offsets need four axes");
    invalid(job -> {
      final offsets = [for (o in job.mach3.workOffsets) o.copy()];
      offsets[2][1] = Math.NaN;
      return withJob(job, null, null, null, null, null, null, null, withMach3(job.mach3, null, offsets));
    }, "work offsets must be finite");
    invalid(job -> withJob(job, null, null, null, null, null, null, null, withMach3(job.mach3, null, null, null,
      "guess")), "power mapping must be explicit");
    invalid(job -> withJob(job, null, null, null, null, null, null, null, withMach3(job.mach3, null, null, null, null,
      0.01)), "Mach3 dwell units must be configured");
    invalid(job -> withJob(job, null, null, null, null, null, null, null, withMach3(job.mach3, null, null, 1000.0)),
      "S range cannot exceed supply volts");

    final competing:Array<(SceneArtifactData) -> SceneArtifactData> = [
      (item:SceneArtifactData) -> withData(item, null, {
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
      }),
      (item:SceneArtifactData) -> withData(item, null, null, {
        program: "M2",
        axes: ["x", "y", "u"],
        spindle: "base",
        channelScope: "",
        workOffset: [0.0, 0.0, 0.0],
        tools: [],
        stocks: []
      }),
      (item:SceneArtifactData) -> withData(item, null, null, null, [])
    ];
    for (change in competing) {
      final item = fixture();
      refuses(() -> WireCuttingArtifact.validate(change(item)), "wire cutting owns execution exclusively",
        "wire cutting needs exclusive execution ownership");
    }
    for (digital in [false, true]) {
      final item = fixture();
      final motion:materia.project.SceneArtifact.SceneArtifactMachineMotion = digital
        ? {belts: [], digitalProgram: {durationSec: 1.0, events: [], loop: false}}
        : {
          belts: [], program: {
            axes: ["x"],
            waypoints: [[0.0], [0.1]],
            loop: false,
            positionTolerance: 0.001
          }
        };
      refuses(() -> WireCuttingArtifact.validate(withData(item, null, null, null, null, motion)),
        "wire cutting excludes competing motion programs",
        "wire cutting needs exclusive execution ownership");
    }

    final cellBase = fixture();
    final cellBaseJob = wireJob(cellBase);
    if (cellBaseJob == null) throw "wire fixture has no job";
    final cellJob = withJob(cellBaseJob, withProg(cellBaseJob.program, null, null, null, null, false, "cnc"));
    final cellController:materia.project.SceneArtifact.SceneArtifactCellController = {
      id: "cnc",
      kind: CabinetKind.Cnc,
      joints: ["x", "y", "u", "v"],
      sensors: [],
      channels: [],
      analogChannels: []
    };
    final cell = withData(cellBase, cellJob, null, null, null, null, [cellController], []);
    final cellRestored = wireJob(SceneArtifact.decode(SceneArtifact.encode(cell)));
    check(cellRestored != null && cellRestored.program.controllerId == "cnc",
      "wire job retains named controller ownership");
    final badCell = withData(cell, null, null, null, null, null, [{
      id: cellController.id,
      kind: cellController.kind,
      joints: ["x", "y", "u"],
      sensors: cellController.sensors,
      channels: cellController.channels,
      analogChannels: cellController.analogChannels
    }]);
    refuses(() -> WireCuttingArtifact.validate(badCell), "wire controller must own every tower axis",
      "uses a tower axis owned by another controller");

    // Strict typed @:wire decoding rejects malformed or incomplete wire payloads.
    final wireEncoded = SceneWireCuttingCodec.encode(original);
    final wireDecoded = SceneWireCuttingCodec.decode(wireEncoded);
    check(wireDecoded.axes.join(",") == "x,y,u,v" && wireDecoded.heatTransfer.conductancePerLength == 0.2,
      "direct typed wire codec round trip");
    final badSlotString = wireEncoded.replace('["3:slot",0]', '["3:slot","0"]');
    final badSlotFloat = wireEncoded.replace('["3:slot",0]', '["3:slot",0.5]');
    final badAssumed = wireEncoded.replace('["6:assumed",true]', '["6:assumed","false"]');
    final missingHeatTransfer = wireEncoded.replace('"6:heatTransfer"', '"99:removed"');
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
    ]) {
      refuses(() -> SceneWireCuttingCodec.decode(bad), "malformed or incomplete wire payload rejected");
    }

    final coupledBase = fixture();
    final coupledDefinition = coupledBase.assemblyDefinition;
    if (coupledDefinition == null) throw "wire fixture has no assembly";
    final coupled = withData(coupledBase, null, null, null, null, null, null, null, {
      schemaVersion: coupledDefinition.schemaVersion,
      id: coupledDefinition.id,
      lengthUnit: coupledDefinition.lengthUnit,
      definitions: coupledDefinition.definitions,
      occurrences: coupledDefinition.occurrences,
      joints: coupledDefinition.joints,
      couplings: [{id: "coupled-towers", source: "x", target: "u", ratio: 1.0, offset: 0.0}],
      assemblies: coupledDefinition.assemblies,
      exposedConnectors: coupledDefinition.exposedConnectors,
      mates: coupledDefinition.mates,
      actuators: coupledDefinition.actuators,
      encoders: coupledDefinition.encoders,
      elasticNetworks: coupledDefinition.elasticNetworks,
      sensors: coupledDefinition.sensors,
      switches: coupledDefinition.switches
    });
    refuses(() -> WireCuttingArtifact.validate(coupled), "wire tower axes cannot be coupled followers");

    final truncated = bytes.sub(0, bytes.length - 1);
    refuses(() -> SceneArtifact.decode(truncated), "truncated wire payload");
    println('Wire-cutting scene: $checks assertions passed');
    return checks;
  }
}
