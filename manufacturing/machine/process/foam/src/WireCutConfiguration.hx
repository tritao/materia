package materia.machine.process.foam;

import materia.cnc.CncController;
import materia.cnc.hotwire.HotWireSettings;
import materia.motion.kinematics.WireKinematics;
import materia.motion.kinematics.WireSetKinematics;
import materia.process.foam.WireFoamThermalModel;
import materia.process.foam.WireSupplyPlant;
import materia.process.foam.WireThermalSpec;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.robot.simulation.VirtualHeaters.HeaterTuning;
import materia.robot.tool.HeaterChannels;
import materia.spatial.Vec3;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.foam.SceneWireCutting;
import materia.toolpath.motion.HeaterBinding;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.WireBinding;
import materia.toolpath.motion.WireProcessSettings;
import materia.toolpath.setup.WireFrame;

/**
 * Snapshot a validated portable job into the domain's existing physics and controller models.
 * Each execution gets its own mutable controller, travel binding and cold thermal plant.
 * Output readiness is sensorless; this adapter creates no wire-temperature feedback.
 */
class WireCutConfiguration {
  public final geometry:WireSetKinematics;
  public final material:HotWireMaterial;
  public final heatTransfer:WireFoamThermalModel;
  public final channels:ToolpathChannels;
  public final heater:HeaterBinding;
  public final heaterChannels:HeaterChannels;
  public final frame:WireFrame;
  public final heaterName:String;
  final axes:Array<String>;
  final post:HotWireSettings;
  final plantTemplate:WireSupplyPlant;
  final wireLengths:Array<Float>;
  final slot:Int;
  final reportId:String;
  final diameter:Float;
  final maxKerf:Float;
  final settlingSeconds:Float;
  final tolerance:Float;

  public function new(job:SceneWireCutting) {
    axes = job.axes.copy();
    wireLengths = [for (wire in job.wires) wire.restLength];
    heatTransfer = WireFoamThermalModel(job.heatTransfer.conductancePerLength,
      job.heatTransfer.cuttingOnsetCelsius, job.heatTransfer.assumed);
    channels = ToolpathChannels(job.channelScope);
    maxKerf = job.maxKerf;
    tolerance = job.tolerance;
    final supply = job.supply;
    heaterName = supply.heater;
    slot = supply.slot;
    reportId = supply.mount + "/wire-output";
    settlingSeconds = supply.settlingSeconds;
    final installed:Array<WireKinematics> = [];
    final thermal:Array<WireThermalSpec> = [];
    var largest = 0.0;
    for (wire in job.wires) {
      installed.push(WireKinematics({plane: wire.left.plane, x0: wire.left.x0, z0: wire.left.z0},
        {plane: wire.right.plane, x0: wire.right.x0, z0: wire.right.z0}, wire.left.plane, wire.right.plane,
        wire.restLength, wire.springStroke, wire.spring));
      final spec = wire.thermal;
      thermal.push(WireThermalSpec(wire.id, spec.resistance, spec.coefficient, spec.capacity, spec.loss,
        spec.referenceCelsius));
      largest = Math.max(largest, wire.diameter);
    }
    diameter = largest;
    geometry = WireSetKinematics(installed);
    final law = job.material;
    material = HotWireMaterial(law.name, law.k0, law.k1, law.minKerf, law.maxKerf, law.assumed);
    heater = HeaterBinding(supply.nominalResistance, supply.maxVolts, supply.ratedCurrent, installed.length);
    heaterChannels = HeaterChannels(channels.heaterTarget(heaterName), null, supply.maxVolts);
    plantTemplate = WireSupplyPlant(thermal, supply.maxVolts, supply.ratedCurrent, {
      ambient: supply.ambient,
      transformerCapacity: supply.transformerCapacity,
      transformerLoss: supply.transformerLoss,
      ratedRise: supply.ratedRise,
      cutoutCelsius: supply.cutoutCelsius
    });
    final base = installed[0];
    final settings = job.mach3;
    final left = Vec3(base.left.x0, base.left.plane, base.left.z0);
    final right = Vec3(base.right.x0, base.right.plane, base.right.z0);
    frame = WireFrame(Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 0, -1), left.y, right.y);
    final set = WireBinding(geometry, axes).installedSet(frame);
    post = HotWireSettings(Mach3, left, right, settings.fullScaleS, settings.fullScaleWatts,
      settings.dwellPSeconds, {
        letters: settings.axisLetters,
        wires: set,
        powerScale: settings.powerScale == "voltage" ? Voltage : Power,
        cvTolerance: settings.cvTolerance > 0 ? settings.cvTolerance : null
      });
    for (i in 0...6) post.setWorkOffset(54 + i, settings.workOffsets[i]);
  }

  public function newWireBinding():WireBinding {
    final binding = WireBinding(geometry, axes);
    binding.setProcess(WireProcessSettings(diameter, maxKerf, settlingSeconds));
    return binding;
  }

  public function newMachine(rapidSpeed:Float):MachineBinding {
    final machine = MachineBinding.forWire("machine", newWireBinding(), rapidSpeed, channels, tolerance);
    machine.heaters.set(heaterName, heater);
    return machine;
  }

  public function newController():CncController {
    final settings = HotWireSettings(Mach3, post.left, post.right, post.fullScaleS, post.fullScaleWatts,
      post.dwellPSeconds, {
        letters: post.axisLetters().copy(),
        wires: post.wires,
        powerScale: post.powerScale,
        cvTolerance: post.cvTolerance
      });
    for (i in 0...6) settings.setWorkOffset(54 + i, post.workOffset(54 + i).copy());
    return CncController(HotWire, null, null, settings);
  }

  public function newPlant():WireSupplyPlant {
    final value = plantTemplate;
    final plant = WireSupplyPlant(value.wires, value.maxVolts, value.ratedCurrent, {
      ambient: value.ambient,
      transformerCapacity: value.transformerCapacity,
      transformerLoss: value.transformerLoss,
      ratedRise: value.ratedRise,
      cutoutCelsius: value.cutoutCelsius
    });
    for (i in 0...wireLengths.length) plant.setFoamContact(i, heatTransfer, wireLengths[i], 0);
    return plant;
  }

  public function newHeaterSetup():HeaterSetup {
    final tuning:HeaterTuning = {
      r0Ohm: 100000.0,
      t0Celsius: 25.0,
      beta: 3950.0,
      pullupOhm: 4700.0,
      vRef: 3.3,
      kp: 0.08,
      ki: 0.004,
      kd: 0.5,
      maxDuty: 1.0,
      maxTemperature: plantTemplate.cutoutCelsius,
      bandCelsius: 3.0,
      pidRangeCelsius: 10.0,
      gainWindowSeconds: 20.0,
      gainMinCelsius: 2.0,
      hysteresisCelsius: 15.0,
      hysteresisWindowSeconds: 10.0,
      heatCapacity: plantTemplate.transformerCapacity,
      power: plantTemplate.maxVolts * plantTemplate.ratedCurrent,
      loss: plantTemplate.transformerLoss,
      fanLoss: 0.0,
      ambient: plantTemplate.ambient
    };
    final setup = HeaterSetup(heaterName, reportId, slot, channels.heaterTarget(heaterName), tuning);
    setup.openLoopFullScale = plantTemplate.maxVolts;
    return setup;
  }
}
