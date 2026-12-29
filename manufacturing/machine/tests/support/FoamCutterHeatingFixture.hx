package materia.machine.testing;

import materia.process.foam.WireFoamThermalModel;
import materia.process.foam.WireSupplyPlant;
import materia.process.foam.WireThermalSpec;
import materia.robot.simulation.VirtualHeaters.HeaterSetup;
import materia.robot.simulation.VirtualHeaters.HeaterTuning;
import materia.robot.tool.HeaterChannels;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.motion.HeaterBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.path.HeatSetpoint;

/** Optional target, foam material and path tolerance overrides for `FoamCutterHeatingFixture.sceneJob`. */
typedef WireSceneJobOptions = {
  ?target:String,
  ?material:HotWireMaterial,
  ?tolerance:Float
}

/** Heat configuration derived from the cutter's actual wires and transformer.
    Air loss and transformer thermal values are assumptions until calibrated. */
class FoamCutterHeatingFixture {
  /** Assumed free-air loss per metre, W/(m K); replaced by calibration when measured. */
  public static inline final LOSS_PER_METRE:Float = 0.06;

  /** How far a tower may leave a corner to keep the wire moving, metres; also the CV distance set in Mach3. */
  public static inline final CORNER_TOLERANCE:Float = 0.00005;

  public static function plant(cutter:FoamCutterFixture):WireSupplyPlant {
    final specs = [for (i in 0...cutter.wires.length) {
      final wire = cutter.wires[i];
      WireThermalSpec('wire-slot-${cutter.wireSlots[i]}', wire.resistance(20),
        wire.spec.resistanceCoefficient, wire.mass() * wire.spec.specificHeat, LOSS_PER_METRE * wire.length / 1000);
    }];
    final supplySpec = cutter.wireSupply().spec;
    return WireSupplyPlant(specs, supplySpec.maxVolts, supplySpec.ratedCurrent);
  }

  public static function binding(cutter:FoamCutterFixture):HeaterBinding {
    final supplySpec = cutter.wireSupply().spec;
    return HeaterBinding(cutter.wires[0].resistance(FoamCutterFixture.WORKING_CELSIUS),
      supplySpec.maxVolts, supplySpec.ratedCurrent, cutter.wires.length);
  }

  /** Feed-forward preheat for an intact cold wire outside stock. The air
      loss is assumed, so this is a model forecast, not measured readiness. */
  public static function preheatSeconds(cutter:FoamCutterFixture,
      watts:Float,
      targetCelsius:Float = FoamCutterFixture.WORKING_CELSIUS):Float {
    final wirePlant = plant(cutter);
    final volts = binding(cutter).command(HeatSetpoint.Power(watts));
    return wirePlant.coldPreheatSeconds(volts / wirePlant.maxVolts, targetCelsius);
  }

  /** Portable job configuration comes from the same installed geometry and
      electrical/thermal models as native preflight, never a second machine preset. */
  public static function sceneJob(cutter:FoamCutterFixture,
      source:String,
      stocks:Array<String>,
      settlingSeconds:Float,
      heatTransfer:WireFoamThermalModel,
      ?options:WireSceneJobOptions):materia.toolpath.foam.SceneWireCutting {
    if (heatTransfer == null) throw "A wire scene needs explicit foam heat-transfer coefficients";
    final target = options?.target;
    final material = options?.material ?? HotWireMaterial.eps();
    final tolerance = options?.tolerance ?? 0.00005;
    final thermal = plant(cutter);
    final electrical = binding(cutter);
    final resistance = electrical.resistance;
    if (resistance == null) throw "A foam cutter needs its wire resistance";
    final left = cutter.notchAt(-1, 0, 0, 0);
    final right = cutter.notchAt(1, 0, 0, 0);
    final installed = cutter.wireSetKinematics(FoamCutterFixture.WORKING_CELSIUS, left.y, right.y);
    var bound = material.maxKerf;
    for (wire in cutter.wires) bound = Math.max(bound, wire.spec.diameter / 1000);
    return {program: {
      source: source,
      stocks: stocks.copy(),
      target: target,
      loop: false,
      controllerId: "controller",
      controller: {stepTickHz: FoamCutterFixture.STEP_TICK_HZ}
    },
      axes: ["x", "y", "u", "v"],
      channelScope: "",
      tolerance: tolerance,
      maxKerf: bound,
      wires: [for (i in 0...installed.wires.length) {
        final geometry = installed.wires[i];
        final spec = thermal.wires[i];
        {
          id: spec.name,
          spring: geometry.springId,
          left: {
            plane: geometry.left.plane,
            x0: geometry.left.x0,
            z0: geometry.left.z0,
            mount: {occurrence: "combLeft", connector: "slot" + cutter.wireSlots[i]}
          },
          right: {
            plane: geometry.right.plane,
            x0: geometry.right.x0,
            z0: geometry.right.z0,
            mount: {occurrence: "combRight", connector: "slot" + cutter.wireSlots[i]}
          },
          restLength: geometry.wireLength,
          springStroke: geometry.springStroke,
          diameter: cutter.wires[i].spec.diameter / 1000,
          thermal: {
            assumed: true,
            resistance: spec.resistance,
            coefficient: spec.coefficient,
            capacity: spec.capacity,
            loss: spec.loss,
            referenceCelsius: spec.referenceCelsius
          }
        };
      }],
        material: {
          name: material.name,
          k0: material.k0,
          k1: material.k1,
          minKerf: material.minKerf,
          maxKerf: material.maxKerf,
          assumed: material.assumed
        },
        heatTransfer: {
          conductancePerLength: heatTransfer.conductancePerLength,
          cuttingOnsetCelsius: heatTransfer.cuttingOnsetCelsius,
          assumed: heatTransfer.assumed
        },
        supply: {
          mount: "wireSupply",
          heater: "wire",
          slot: 0,
          maxVolts: thermal.maxVolts,
          ratedCurrent: thermal.ratedCurrent,
          nominalResistance: resistance,
          nominalCelsius: FoamCutterFixture.WORKING_CELSIUS,
          settlingSeconds: settlingSeconds,
          ambient: thermal.ambient,
          thermalAssumed: true,
          transformerCapacity: thermal.transformerCapacity,
          transformerLoss: thermal.transformerLoss,
          ratedRise: thermal.ratedRise,
          cutoutCelsius: thermal.cutoutCelsius
        },
        mach3: {
          axisLetters: ["X", "Y", "Z", "A"],
          workOffsets: [for (_ in 0...6) [0.0, 0.0, 0.0, 0.0]],
          fullScaleS: 1000.0,
          fullScaleWatts: thermal.maxVolts * thermal.maxVolts / resistance,
          powerScale: "voltage",
          dwellPSeconds: 1.0,
          cvTolerance: CORNER_TOLERANCE
        }};
  }

  public static function channels(cutter:FoamCutterFixture, channels:ToolpathChannels):HeaterChannels
    return HeaterChannels(channels.heaterTarget("wire"), null, cutter.wireSupply().spec.maxVolts);

  /** The virtual output report, not a physical temperature sensor. */
  public static function setup(cutter:FoamCutterFixture, channels:ToolpathChannels, slot:Int = 0):HeaterSetup {
    final wirePlant = plant(cutter);
    final first = wirePlant.wires[0];
    final maxVolts = cutter.wireSupply().spec.maxVolts;
    final tuning:HeaterTuning = {
      r0Ohm: 100000.0,
      t0Celsius: 25.0,
      beta: 3950.0,
      pullupOhm: 4700.0,
      vRef: 3.3,
      kp: 0.0,
      ki: 0.0,
      kd: 0.0,
      maxDuty: 1.0,
      maxTemperature: wirePlant.cutoutCelsius,
      bandCelsius: 1.0,
      pidRangeCelsius: 1.0,
      gainWindowSeconds: 1.0,
      gainMinCelsius: 1.0,
      hysteresisCelsius: 1.0,
      hysteresisWindowSeconds: 1.0,
      heatCapacity: first.capacity,
      power: maxVolts * maxVolts / first.resistance,
      loss: first.loss,
      fanLoss: 0.0,
      ambient: wirePlant.ambient
    };
    final setup = HeaterSetup("wire", "wire-supply-output", slot, channels.heaterTarget("wire"), tuning);
    setup.openLoopFullScale = maxVolts;
    return setup;
  }
}
