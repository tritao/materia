package processkit.screwdriving.simulation;

import processkit.screwdriving.ScrewdriverFeedback;
import processkit.screwdriving.ScrewdriverOutputs;
import processkit.screwdriving.ScrewdriverReading;
import processkit.screwdriving.TighteningModel;
import processkit.screwdriving.TighteningModel.TighteningInput;
import robotkit.tool.ScrewdriverContract;

/**
 * Continuation of an already qualified engagement on the planning clock.
 * Adopts the existing model and sampled geometry; never claims measured shaft
 * rotation, clamp force or hardware stop. The attachment owner commits release
 * before feedback reports that the socket is free.
 */
class ClockedTighteningProcess implements ScrewdriverOutputs implements ScrewdriverFeedback {
  public final model:TighteningModel;
  public final slot:Int;
  public private(set) var elapsedSeconds = 0.0;
  final geometry:TighteningInput;
  final attach:() -> Void;
  var driving = false;
  var held = true;
  var cancelled = false;
  var angle:Float;
  var observed:ScrewdriverReading;

  public function new(model:TighteningModel, slot:Int, sample:TighteningInput, attach:() -> Void) {
    if (model == null || slot <= 0 || sample == null || attach == null || sample.start || !sample.screwPresent
      || !sample.vacuum || model.reading.result != ScrewdriverContract.NONE) {
      throw "Process continuation needs a stopped, retained engagement and an attachment owner";
    }
    for (value in [sample.angle, sample.strokeMm, sample.radialErrorMm, sample.axialErrorMm, sample.axisAngle]) {
      if (!Math.isFinite(value)) throw "Process handoff geometry must be finite";
    }
    if (sample.strokeMm < 0 || sample.radialErrorMm < 0 || sample.axisAngle < 0
      || sample.angle != model.reading.angle) {
      throw "Process handoff must preserve its model angle and nonnegative geometry";
    }
    this.model = model;
    this.slot = slot;
    this.attach = attach;
    geometry = sample with {start: false};
    angle = sample.angle;
    observed = model.step(geometry);
  }

  public function selectProgram(selected:Int):Void {
    live();
    if (selected != slot) throw "A process continuation cannot change its engaged joint program";
  }

  public function start(on:Bool):Void {
    live();
    if (on && !held) throw "A released process cannot restart";
    driving = on;
    if (!on) observed = withReading(observed, 0, observed.vacuum);
  }

  public function reverse(on:Bool):Void {
    live();
    if (on) throw "Process continuation backout requires a separate recovery primitive";
  }

  public function vacuum(on:Bool):Void {
    live();
    if (on) {
      if (!held) throw "A released engagement cannot be reacquired by its old continuation";
      return;
    }
    if (!held) return;
    if (driving || observed.speed != 0 || observed.result != ScrewdriverContract.OK)
      throw "Process attachment requires an accepted result and modeled rest";
    attach();
    held = false;
    observed = withReading(observed, observed.speed, false);
  }

  /** Advance from the owning scene's elapsed time, without stepping physics. */
  public function update(dt:Float):Void {
    live();
    if (!Math.isFinite(dt) || dt <= 0) throw "Process continuation needs positive finite elapsed time";
    elapsedSeconds += dt;
    if (!held) return;
    if (driving) angle += model.speed() * dt;
    observed = model.step(geometry with {vacuum: held, start: driving, angle: angle});
    angle = observed.angle;
    if (!driving) observed = withReading(observed, 0, observed.vacuum);
  }

  public function reading():ScrewdriverReading {
    live();
    return observed;
  }

  /** Invalidate outstanding handoffs when their physical session resets. */
  public function cancel():Void {
    cancelled = true;
    driving = false;
  }

  function live():Void {
    if (cancelled) throw "Process continuation was invalidated by its owner";
  }

  static function withReading(value:ScrewdriverReading, speed:Float, vacuum:Bool):ScrewdriverReading return value with {
    speed: speed,
    vacuum: vacuum
  };
}
