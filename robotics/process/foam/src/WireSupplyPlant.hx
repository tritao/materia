package materia.process.foam;

private struct FoamContact {
  public final model:WireFoamThermalModel;
  public final wireLength:Float;
  public final contactLength:Float;
}

/** Optional thermal model parameters for the wire supply transformer. */
typedef WireSupplyThermalOptions = {
  ?ambient:Float,
  ?transformerCapacity:Float,
  ?transformerLoss:Float,
  ?ratedRise:Float,
  ?cutoutCelsius:Float
}

/** Simulation truth for parallel resistance wires on an open-loop transformer.
    No wire temperature or continuity is fed back to the controller. The supply
    rating sets I² heating, and its own thermal cutout latches wire power off. */
class WireSupplyPlant {
  public final wires:Array<WireThermalSpec>;
  public final ambient:Float;
  public final transformerCapacity:Float;
  public final transformerLoss:Float;
  public final ratedRise:Float;
  public final cutoutCelsius:Float;
  public private(set) var transformerCelsius:Float;
  public private(set) var tripped:Bool = false;
  public private(set) var volts:Float = 0;
  public private(set) var amps:Float = 0;
  public private(set) var duty:Float = 0;
  public private(set) var elapsed:Float = 0;
  final temperatures:Array<Float>;
  final connected:Array<Bool>;
  final cuttingLoads:Array<Float>;
  final powers:Array<Float>;
  final foamContacts:Array<Null<FoamContact>>;

  public function new(wires:Array<WireThermalSpec>,
      public final maxVolts:Float,
      public final ratedCurrent:Float,
      ?thermal:WireSupplyThermalOptions) {
    final ambient = thermal?.ambient ?? 20.0;
    final transformerCapacity = thermal?.transformerCapacity ?? 500.0;
    final transformerLoss = thermal?.transformerLoss ?? 2.0;
    final ratedRise = thermal?.ratedRise ?? 40.0;
    final cutoutCelsius = thermal?.cutoutCelsius ?? 100.0;
    if (wires.length == 0) throw "A wire supply needs wires";
    final names = Map<String, Bool>();
    for (wire in wires) {
      if (names.exists(wire.name) || !(wire.ohms(ambient) > 0)) throw "Invalid or duplicate wire";
      names.set(wire.name, true);
    }
    for (v in [maxVolts, ratedCurrent, transformerCapacity, transformerLoss, ratedRise]) {
      if (!(v > 0) || !Math.isFinite(v)) throw "Invalid wire supply parameters";
    }
    if (!Math.isFinite(ambient) || !Math.isFinite(cutoutCelsius) || cutoutCelsius <= ambient)
      throw "The supply cutout must be above ambient";
    this.wires = wires.copy();
    this.ambient = ambient;
    this.transformerCapacity = transformerCapacity;
    this.transformerLoss = transformerLoss;
    this.ratedRise = ratedRise;
    this.cutoutCelsius = cutoutCelsius;
    transformerCelsius = ambient;
    temperatures = [for (_ in wires) ambient];
    connected = [for (_ in wires) true];
    cuttingLoads = [for (_ in wires) 0.0];
    powers = [for (_ in wires) 0.0];
    foamContacts = [for (_ in wires) null];
  }

  /** Virtual input: a broken wire stays broken until repaired explicitly.
      This changes only the plant and the run report, never motion state. */
  public function setConnected(index:Int, value:Bool):Void {
    checkIndex(index);
    connected[index] = value;
    refresh();
  }

  /** Energy taken by foam, watts. FC9 supplies removalRate * energyPerVolume. */
  public function setCuttingLoad(index:Int, watts:Float):Void {
    checkIndex(index);
    if (!Math.isFinite(watts) || watts < 0) throw "Wire cutting load must be non-negative watts";
    if (watts != 0 && foamContacts[index] != null)
      throw "Measured cutting loads and a foam transfer boundary cannot be counted together";
    cuttingLoads[index] = watts;
  }

  public function setRemovalRate(index:Int, cubicMetresPerSecond:Float, joulesPerCubicMetre:Float):Void {
    for (v in [cubicMetresPerSecond, joulesPerCubicMetre]) {
      if (!Math.isFinite(v) || v < 0) throw "Wire removal rate and specific energy must be non-negative";
    }
    setCuttingLoad(index, cubicMetresPerSecond * joulesPerCubicMetre);
  }

  public function temperature(index:Int):Float {
    checkIndex(index);
    return temperatures[index];
  }

  /** Geometry supplies the actual immersed length, including independent
      contact with each stock. The remaining wire loses heat to air. */
  public function setFoamContact(index:Int, model:WireFoamThermalModel, wireLength:Float, contactLength:Float):Void {
    checkIndex(index);
    if (model.cuttingOnsetCelsius <= ambient || !Math.isFinite(wireLength) || wireLength <= 0
      || !Math.isFinite(contactLength) || contactLength < 0 || contactLength > wireLength
      || !Math.isFinite(contactLength * model.conductancePerLength)) {
      throw "Foam contact needs its transfer model and physical lengths";
    }
    if (cuttingLoads[index] != 0)
      throw "Measured cutting loads and a foam transfer boundary cannot be counted together";
    foamContacts[index] = FoamContact(model:, wireLength:, contactLength:);
  }

  public function clearFoamContact(index:Int):Void {
    checkIndex(index);
    foamContacts[index] = null;
  }

  public function cuttingPowerPerLength(index:Int):Float {
    checkIndex(index);
    final contact = foamContacts[index];
    if (contact == null) throw "Cutting flux needs an explicit foam heat-transfer model";
    return connected[index] ? contact.model.cuttingPowerPerLength(temperatures[index]) : 0;
  }

  public function foamHeatWatts(index:Int):Float {
    checkIndex(index);
    final contact = foamContacts[index];
    return contact == null || !connected[index] ? 0 : contact.contactLength
      * contact.model.heatPerLength(temperatures[index], ambient);
  }

  public function power(index:Int):Float {
    checkIndex(index);
    return powers[index];
  }

  public function canCut(index:Int):Bool {
    checkIndex(index);
    if (!connected[index]) return false;
    final contact = foamContacts[index];
    // A calibrated thermal boundary distinguishes a powered cold wire from
    // residual cutting heat after the output or supply cutout switches off.
    return contact == null ? powers[index] > 0
      && !tripped : contact.model.cuttingPowerPerLength(temperatures[index]) > 0;
  }

  public function brokenWires():Array<String> return [for (i in 0...wires.length) if (!connected[i]) wires[i].name];

  /** Simulation-only readiness: every connected wire's temperature is settling.
      There is no measured-temperature condition on the real controller. */
  public function settled(rateCelsiusPerSecond:Float = 0.5):Bool {
    if (!(rateCelsiusPerSecond > 0) || !Math.isFinite(rateCelsiusPerSecond)) throw "Invalid settling rate";
    if (duty == 0 || tripped) return false;
    for (i in 0...wires.length) {
      if (connected[i] && Math.abs(derivative(i, temperatures[i])) > rateCelsiusPerSecond) return false;
    }
    return true;
  }

  /** Forecast sensorless preheat from ambient with every installed wire
      intact and outside foam. Does not mutate this plant or expose invented
      controller feedback. Returns the first sampled time when every wire
      reaches the target, using this model's thermal assumptions. */
  public function coldPreheatSeconds(outputDuty:Float,
      targetCelsius:Float,
      maxSeconds:Float = 120,
      sampleSeconds:Float = 0.01,
      maxSamples:Int = 100000):Float {
    if (!Math.isFinite(outputDuty) || outputDuty <= 0 || outputDuty > 1 || !Math.isFinite(targetCelsius)
      || targetCelsius <= ambient || !Math.isFinite(maxSeconds) || maxSeconds <= 0 || !Math.isFinite(sampleSeconds)
      || sampleSeconds <= 0 || maxSamples < 1) {
      throw "Wire preheat needs positive duty, target above ambient and finite positive forecast budgets";
    }
    final voltage = maxVolts * outputDuty;
    for (wire in wires) {
      final net = voltage * voltage / wire.ohms(targetCelsius) - wire.loss * (targetCelsius - ambient);
      if (!Math.isFinite(net) || net <= 0)
        throw 'Wire ${wire.name} cannot reach $targetCelsius C at the requested voltage';
    }
    final forecast = WireSupplyPlant(wires, maxVolts, ratedCurrent, {
      ambient: ambient,
      transformerCapacity: transformerCapacity,
      transformerLoss: transformerLoss,
      ratedRise: ratedRise,
      cutoutCelsius: cutoutCelsius
    });
    var samples = 0;
    while (forecast.elapsed < maxSeconds) {
      if (++samples > maxSamples) throw "Wire preheat forecast sample budget exhausted";
      forecast.step(Math.min(sampleSeconds, maxSeconds - forecast.elapsed), outputDuty);
      if (forecast.tripped) throw "Wire supply thermal cutout trips before preheat completes";
      var ready = true;
      for (i in 0...wires.length) {
        if (forecast.temperature(i) < targetCelsius) {
          ready = false;
          break;
        }
      }
      if (ready) return forecast.elapsed;
    }
    throw "Wire preheat does not complete within the forecast horizon";
  }

  public function step(seconds:Float, outputDuty:Float, maxSubsteps:Int = 1000000):Void {
    if (!Math.isFinite(seconds) || seconds < 0 || !Math.isFinite(outputDuty) || outputDuty < 0 || outputDuty > 1)
      throw "Wire plant needs non-negative time and duty from zero to one";
    if (maxSubsteps < 1) throw "Wire thermal integration needs a positive substep budget";
    var maxStep = 0.01;
    for (i in 0...wires.length) {
      final wire = wires[i];
      final contact = foamContacts[i];
      var conductance = wire.loss;
      if (contact != null && connected[i]) {
        conductance = wire.loss * (1 - contact.contactLength / contact.wireLength)
          + contact.contactLength * contact.model.conductancePerLength;
      }
      if (conductance > 0) maxStep = Math.min(maxStep, wire.capacity / conductance / 20);
    }
    maxStep = Math.min(maxStep, transformerCapacity / transformerLoss / 20);
    if (!(maxStep > 0) || !Math.isFinite(maxStep) || seconds / maxStep > maxSubsteps)
      throw "Wire thermal integration budget exhausted";
    final substeps = Math.ceil(seconds / maxStep);
    final dt = substeps > 0 ? seconds / substeps : 0.0;
    duty = outputDuty;
    refresh();
    for (_ in 0...substeps) {
      for (i in 0...wires.length) {
        final t = temperatures[i];
        // RK4 for R(T), bounded substeps for both thermal time constants.
        final a = derivative(i, t);
        final b = derivative(i, t + a * dt / 2);
        final c = derivative(i, t + b * dt / 2);
        final d = derivative(i, t + c * dt);
        temperatures[i] = Math.max(ambient, t + dt * (a + 2 * b + 2 * c + d) / 6);
      }
      refresh();
      final heat = transformerLoss * ratedRise * Math.pow(amps / ratedCurrent, 2);
      final equilibrium = ambient + heat / transformerLoss;
      transformerCelsius = equilibrium
        + (transformerCelsius - equilibrium) * Math.exp(-transformerLoss * dt / transformerCapacity);
      if (transformerCelsius >= cutoutCelsius) {
        tripped = true;
        refresh();
      }
    }
    elapsed += seconds;
  }

  /** The thermal cutout may be reset only after cooling below the rated rise. */
  public function resetCutout():Void {
    if (duty != 0) throw "Switch wire power off before resetting the cutout";
    if (transformerCelsius > ambient + ratedRise) throw "The transformer is too hot to reset";
    tripped = false;
    refresh();
  }

  function derivative(index:Int, temperature:Float):Float {
    final wire = wires[index];
    temperature = Math.max(ambient, temperature);
    final p = connected[index] && !tripped ? volts * volts / wire.ohms(temperature) : 0.0;
    final contact = foamContacts[index];
    var loss = wire.loss * (temperature - ambient);
    if (contact != null && connected[index]) {
      loss = loss * (1 - contact.contactLength / contact.wireLength)
        + contact.contactLength * contact.model.heatPerLength(temperature, ambient);
    }
    return (p - loss - (connected[index] ? cuttingLoads[index] : 0.0)) / wire.capacity;
  }

  function refresh():Void {
    volts = tripped ? 0.0 : maxVolts * duty;
    amps = 0.0;
    for (i in 0...wires.length) {
      final current = connected[i] ? volts / wires[i].ohms(temperatures[i]) : 0.0;
      powers[i] = volts * current;
      amps += current;
    }
  }

  function checkIndex(index:Int):Void if (index < 0 || index >= wires.length) throw "Wire index is outside the supply";
}
