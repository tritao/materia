package materia.machine.testing;

import materia.cam.additive.Slicer;
import materia.cam.additive.SlicerSettings;
import materia.cam.additive.TestParts;
import materia.cnc.CncController;
import materia.cnc.printer.PrinterFlavour;
import materia.cnc.printer.PrinterWriter;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.motion.NemaStepper;
import materia.machine.printing.Thermistor.ThermistorSpec;
import materia.project.SceneArtifact;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactHeater;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;
import materia.toolpath.printing.ScenePrinting.SceneArtifactShaper;
import std.bytes.Bytes;

/** Materia project entrypoint for the CoreXY printer. */
class CoreXyPrinterPreviewFixture {
  public static inline final ASSEMBLY_ID:String = "corexy-printer";

  /** The printer printing the slicer's calibration cube (20 mm with a 6 mm hole through it) at its default infill: the slow dimensional check. */
  public static function cube():Bytes {
    final printer = CoreXyPrinterFixture();
    final scene = AssemblyPreview.scene(printer, ASSEMBLY_ID);
    return withPrinting(scene, CoreXyPrinterJobFixture.calibrationCube(printer, 20.0, 0.15), printer);
  }

  /** The same block 4 mm tall and solid (20 layers): the regular dimensional check, a few minutes of printing. */
  public static function cubeShort():Bytes {
    final printer = CoreXyPrinterFixture();
    final scene = AssemblyPreview.scene(printer, ASSEMBLY_ID);
    return withPrinting(scene, CoreXyPrinterJobFixture.calibrationCube(printer, 4.0, 1.0), printer);
  }

  /**
   * Geometry, joints and initial pose of the printer (parts with equal designations share geometry), and the job it
   * prints: the slicer's small tab.
   */
  public static function printer():Bytes {
    final printer = CoreXyPrinterFixture();
    final scene = AssemblyPreview.scene(printer, ASSEMBLY_ID);
    return withPrinting(scene, CoreXyPrinterJobFixture.smallTab(printer), printer);
  }
  /** Tune once from the complete physical travel range, then keep the kernel fixed through queued motion. */
  static function withPrinting(scene:materia.project.SceneArtifact.SceneArtifactData,
      job:SceneArtifactPrinting,
      printer:CoreXyPrinterFixture):Bytes {
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "CoreXY printer preview has no assembly definition";
    final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition,
      physical, scene.assemblyState).model;
    final motors = Map<String, NemaStepper>();
    for (row in printer.components()) {
      if ((row.component is NemaStepper)) {
        motors.set(row.id,
          row.component);
      }
    }
    materia.cadbridge.StepperJerkAssumptions.apply(definition,
      model,
      motors, {
        axes: ["x", "y", "z", "e"],
        volts: CoreXyPrinterFixture.SUPPLY_VOLTS,
        voltageFraction: 0.1,
        metresPerUnit: physical.metresPerUnit,
        provenance: "printer commissioning; configuration-invariant Cartesian/extruder inertia"
      });
    final soft = materia.robot.model.DriveLoads.of(model, null, ["x", "y"]);
    final hard = materia.robot.model.DriveLoads.stiffest(model, null, ["x", "y"]);
    var damping = 1.0;
    for (coupling in model.couplings) {
      if (coupling.stiffness > 0.0) damping = Math.min(damping, coupling.dampingRatio);
    }
    final shaping:Array<SceneArtifactShaper> = [for (load in soft) {
      final upper = [for (candidate in hard) if (candidate.axis == load.axis) candidate][0];
      final lowerHz = Math.sqrt(load.stiffness / load.mass) / (2 * Math.PI);
      final upperHz = Math.sqrt(upper.stiffness / upper.mass) / (2 * Math.PI);
      final shaper =
        materia.motion.trajectory.InputShaper.forFrequencyBand(materia.motion.trajectory.InputShaper.InputShaperKind.EI,
        lowerHz,
        upperHz,
        damping);
      {
        axis: '${load.axis}', kind: "ei", frequency: shaper.frequency, damping: damping
      };
    }];
    return SceneArtifact.encode(PrintingArtifact.attach(scene, withShaping(job, shaping)));
  }

  static function withShaping(job:SceneArtifactPrinting,
      shaping:Array<SceneArtifactShaper>):SceneArtifactPrinting return {
        source: job.source,
        axes: job.axes,
        extruder: job.extruder,
        filamentDiameter: job.filamentDiameter,
        gearRadius: job.gearRadius,
        maxFlow: job.maxFlow,
        pressureAdvance: job.pressureAdvance,
        pressureAdvanceWindow: job.pressureAdvanceWindow,
        meltLag: job.meltLag,
        rampLength: job.rampLength,
        heaters: job.heaters,
        controller: job.controller,
        minExtrusionTemperature: job.minExtrusionTemperature,
        deposit: job.deposit,
        shaping: shaping
      };

}

private typedef HeaterBuildSpec = {
  name:String,
  mount:String,
  slot:Int,
  fan:Null<String>,
  feedsExtruder:Bool,
  sensor:ThermistorSpec,
  capacity:Float,
  power:Float,
  loss:Float,
  fanLoss:Float,
  maxTemperature:Float
}

/**
 * The print job of the printer example (see SceneArtifactPrinting): the slicer's program as Klipper G-code, and the
 * printer's own hardware parameters and the selected material's process parameters.
 */
class CoreXyPrinterJobFixture {
  /** The step rate of the controller the steppers are wired to, as the router's. */
  public static inline final STEP_TICK_HZ:Int = 40000;
  /** The room, degrees Celsius. */
  public static inline final AMBIENT:Float = 22.0;
  /** Assumed first-order blocks: settle within 3 C, PI within 10 C of target;
   * demand 2 C gain over max(20 s, tau/4); once at target, fault after 10 s more than 15 C low.
   * Response and integral times are tau/20 and tau/8. Both heaters use this authored policy.
   */
  public static final HEATER_POLICY = materia.machine.printing.HeaterControlPolicy({
    responseTimeFraction: 1.0 / 20,
    integralTimeFraction: 1.0 / 8,
    maxDuty: 1.0,
    bandCelsius: 3.0,
    pidRangeCelsius: 10.0,
    gainWindowFraction: 0.25,
    gainWindowMinSeconds: 20.0,
    gainMinCelsius: 2.0,
    hysteresisCelsius: 15.0,
    hysteresisWindowSeconds: 10.0
  });

  /** G-code E distances are lengths of the selected feedstock. */
  static function gcodeController(printer:CoreXyPrinterFixture):CncController return CncController(Printer,
    null,
    materia.cnc.PrinterSettings(printer.printMaterial.filamentDiameter));

  /** The slicer's `SmallTab` (10 x 10 x 1.2 mm, six layers) with its default settings. */
  public static function smallTab(printer:CoreXyPrinterFixture):SceneArtifactPrinting {
    final sliced = Slicer.slice(TestParts.smallTab(), SlicerSettings());
    return job(printer, PrinterWriter.write(sliced.program, gcodeController(printer), Klipper));
  }

  /** The slicer's calibration block (20 mm square, `height` millimetres tall, with a 6 mm hole through it) at infill `density`. */
  public static function calibrationCube(printer:CoreXyPrinterFixture, height:Float,
      density:Float):SceneArtifactPrinting {
    final settings = SlicerSettings();
    settings.infillDensity = density;
    final sliced = Slicer.slice(TestParts.calibrationCube(height), settings);
    return job(printer, PrinterWriter.write(sliced.program, gcodeController(printer), Klipper));
  }

  /** `source` (printer G-code in machine coordinates) as a job on this printer. */
  public static function job(printer:CoreXyPrinterFixture, source:String):SceneArtifactPrinting {
    // The heaters are the printer's own parts, not new ones: a part changed in the printer changes the job.
    final hotend = printer.hotend.spec;
    final cartridge = printer.cartridge;
    final thermistor = printer.hotendThermistor;
    final material = printer.printMaterial;
    final hotendHeater = heater(printer.thermistorInput, {
      name: "hotend",
      mount: "thermistor",
      slot: CoreXyPrinterFixture.HOTEND_THERMISTOR_CHANNEL,
      fan: "fan.part",
      feedsExtruder: true,
      sensor: thermistor.spec,
      capacity: hotend.heatCapacity,
      power: cartridge.power(cartridge.spec.volts),
      loss: hotend.lossCoefficient,
      fanLoss: hotend.fanLossCoefficient,
      maxTemperature: Math.min(hotend.maxTemperature,
        Math.min(cartridge.spec.maxTemperature, thermistor.spec.maxTemperature)) - 10.0
    });
    final bed = printer.bed.spec;
    final bedHeater = heater(printer.thermistorInput, {
      name: "bed",
      mount: "bedThermistor",
      slot: CoreXyPrinterFixture.BED_THERMISTOR_CHANNEL,
      fan: null,
      feedsExtruder: false,
      sensor: printer.bedThermistor.spec,
      capacity: bed.heatCapacity,
      power: bed.watts,
      loss: bed.lossCoefficient,
      fanLoss: 0.0,
      maxTemperature: bed.maxTemperature
    });
    return {
      source: source,
      axes: ["x", "y", "z"],
      extruder: "e",
      filamentDiameter: material.filamentDiameter,
      gearRadius: printer.extruder.spec.hobDiameter * 0.5e-3,
      maxFlow: hotend.maxVolumetricFlow * 1e-9,
      pressureAdvance: material.meltLag,
      pressureAdvanceWindow: 0.04,
      meltLag: material.meltLag,
      rampLength: 0.0005,
      minExtrusionTemperature: material.minExtrusionTemperature,
      heaters: [hotendHeater, bedHeater],
      controller: {stepTickHz: STEP_TICK_HZ},
      deposit: "printed"
    };
  }

  /** Build a heater from its sensor and thermal plant using the shared HEATER_POLICY.
   * Capacity is J/K, power is W at full duty, loss and fanLoss are W/K to the room.
   */
  static function heater(frontEnd:materia.machine.control.ThermistorInput, spec:HeaterBuildSpec):SceneArtifactHeater {
    frontEnd.inputName(spec.slot); // Validate the job slot against the actual wired front end.
    final control = HEATER_POLICY.settings(spec.capacity, spec.power, spec.loss);
    return {
      name: spec.name,
      sensor: spec.name,
      slot: spec.slot,
      mount: spec.mount,
      target: 'heater.${spec.name}.target',
      fan: spec.fan,
      feedsExtruder: spec.feedsExtruder,
      r0Ohm: spec.sensor.ohmsAt25,
      t0Celsius: 25.0,
      beta: spec.sensor.beta,
      pullupOhm: frontEnd.pullupOhm,
      vRef: frontEnd.reference.volts(),
      kp: control.kp,
      ki: control.ki,
      kd: control.kd,
      maxDuty: control.maxDuty,
      maxTemperature: spec.maxTemperature,
      bandCelsius: control.bandCelsius,
      pidRangeCelsius: control.pidRangeCelsius,
      gainWindowSeconds: control.gainWindowSeconds,
      gainMinCelsius: control.gainMinCelsius,
      hysteresisCelsius: control.hysteresisCelsius,
      hysteresisWindowSeconds: control.hysteresisWindowSeconds,
      heatCapacity: spec.capacity,
      power: spec.power,
      loss: spec.loss,
      fanLoss: spec.fanLoss,
      ambient: AMBIENT
    };
  }
}
