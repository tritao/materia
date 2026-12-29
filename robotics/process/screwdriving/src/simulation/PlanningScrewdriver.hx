package materia.process.screwdriving.simulation;

import materia.process.screwdriving.ScrewdriverFeedback;
import materia.process.screwdriving.ScrewdriverOutputs;
import materia.process.screwdriving.ScrewdriverReading;
import materia.process.screwdriving.ScrewdriverSensor;
import materia.process.screwdriving.TighteningModel;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.TighteningModel.TighteningInput;
import materia.process.screwdriving.TighteningModel.TighteningJoint;

/**
 * Explicit geometry and attachment events for one identified planning job.
 * The owner validates pickup/entry geometry and owns the canonical scene.
 * These callbacks supply process inputs; they are not physical measurements.
 */
typedef PlanningScrewdriverSetup = {
  slot:Int,
  program:TighteningProgram,
  joint:TighteningJoint,
  present:() -> Bool,
  pickup:() -> Void,
  geometry:() -> TighteningInput,
  engage:() -> Void,
  advance:(Float, Float) -> Void,
  retain:() -> Void
};

/** Same rated units as the physical tool: mm, rad/s, N m and N/mm. */
typedef PlanningScrewdriverCapacity = {
  strokeMm:Float,
  maxSpeed:Float,
  maxTorque:Float,
  springRate:Float
};

/**
 * The shared runner's process-level tool adapter. Pickup and engagement are
 * canonical attachment events. Tightening reuses the shared clocked model;
 * this owner allocates no physics session and advances no native simulation.
 */
class PlanningScrewdriver implements ScrewdriverOutputs implements ScrewdriverFeedback {
  final capacity:PlanningScrewdriverCapacity;
  var setup:Null<PlanningScrewdriverSetup>;
  var model:Null<TighteningModel>;
  var selected = false;
  var held = false;
  var lastAdvance = 0.0;
  public private(set) var process:Null<ClockedTighteningProcess>;
  public private(set) var elapsedSeconds = 0.0;

  public function new(rated:PlanningScrewdriverCapacity) {
    if (rated == null) throw "Planning screwdriver needs its actual tool capacity";
    for (value in [rated.strokeMm, rated.maxSpeed, rated.maxTorque, rated.springRate]) {
      if (!Math.isFinite(value) || value <= 0) throw "Planning screwdriver capacity must be finite and positive";
    }
    capacity = {
      strokeMm: rated.strokeMm,
      maxSpeed: rated.maxSpeed,
      maxTorque: rated.maxTorque,
      springRate: rated.springRate
    };
  }

  public function configure(binding:PlanningScrewdriverSetup):Void {
    if (held) throw "Planning screwdriver needs explicit recovery of its retained screw";
    if (binding == null || binding.slot <= 0 || binding.program == null || binding.joint == null
      || binding.present == null || binding.pickup == null || binding.geometry == null || binding.engage == null
      || binding.advance == null || binding.retain == null) {
      throw "Planning screwdriver needs a qualified program, geometry and canonical attachment owner";
    }
    final next = TighteningModel(binding.program, binding.joint);
    final settings = binding.program.settings;
    if (settings.runDownSpeed > capacity.maxSpeed || settings.finalSpeed > capacity.maxSpeed
      || settings.finalTorqueLimit > capacity.maxTorque || settings.maximumStroke > capacity.strokeMm
      || binding.joint.springRate != capacity.springRate) {
      throw "Planning program exceeds its actual tool capacity, stroke or spring rating";
    }
    final existing = process;
    existing?.cancel();
    setup = {
      slot: binding.slot,
      program: binding.program,
      joint: next.joint,
      present: binding.present,
      pickup: binding.pickup,
      geometry: binding.geometry,
      engage: binding.engage,
      advance: binding.advance,
      retain: binding.retain
    };
    model = next;
    process = null;
    selected = false;
    elapsedSeconds = 0;
    lastAdvance = 0;
  }

  public function selectProgram(slot:Int):Void {
    final binding = requireSetup();
    if (slot != binding.slot || held) throw "Planning program selection must name the unstarted bound screw";
    selected = true;
  }

  public function vacuum(on:Bool):Void {
    final active = process;
    if (!on && active == null && !held) return;
    final binding = requireSetup();
    if (active != null) {
      active.vacuum(on);
      held = active.reading().vacuum;
      return;
    }
    if (on) {
      if (!selected) throw "Select the bound planning program before pickup";
      if (held || !binding.present()) return;
      binding.pickup();
      held = true;
    } else if (held) throw "An unengaged planning pickup needs an explicit reject/recovery primitive";
  }

  public function start(on:Bool):Void {
    var active = process;
    if (!on && active == null) return;
    final binding = requireSetup();
    if (active == null && on) {
      if (!selected || !held) throw "Planning engagement needs its actual retained pickup";
      final current = model;
      if (current == null) throw "Planning screwdriver has no bound model";
      // Validate the complete process sample before changing canonical ownership.
      final next = ClockedTighteningProcess(current, binding.slot, binding.geometry(), binding.retain);
      try binding.engage() catch (error:Exception) {
        next.cancel();
        throw error;
      }
      process = next;
      active = next;
    }
    active?.start(on);
  }

  public function reverse(on:Bool):Void {
    if (on) throw "Planning backout needs an explicit recovery primitive";
    final active = process;
    active?.reverse(false);
  }

  public function update(dt:Float):Void {
    if (!Math.isFinite(dt) || dt <= 0) throw "Planning screwdriver needs positive finite elapsed time";
    elapsedSeconds += dt;
    final active = process;
    if (active != null) {
      active.update(dt);
      if (active.reading().vacuum && active.model.advanceMm != lastAdvance) {
        final binding = requireSetup();
        final advance = active.model.advanceMm;
        if (advance < lastAdvance) throw "Planning advancement needs an explicit backout primitive";
        binding.advance(advance, dt);
        lastAdvance = advance;
      }
    }
  }

  public function reading():ScrewdriverReading {
    final active = process;
    if (active != null) return active.reading();
    final result = ScrewdriverSensor.idle();
    return result with {vacuum: held};
  }

  function requireSetup():PlanningScrewdriverSetup {
    final binding = setup;
    if (binding == null) throw "Planning screwdriver has no bound job";
    return binding;
  }
}
