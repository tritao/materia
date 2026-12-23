import processkit.foam.WireFoamThermalModel;
import processkit.foam.WireSupplyPlant;
import processkit.foam.WireThermalSpec;

/** Synthetic coefficients isolate the heat balance; these are not foam data. */
class WireFoamThermalTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function close(a:Float, b:Float, tolerance:Float, message:String):Void
    check(Math.abs(a - b) <= tolerance, '$message: $a vs $b');

  static function refuse(action:Void->Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.indexOf(fragment) >= 0, 'Expected "$fragment", got "$message"');
  }

  static function plant():WireSupplyPlant return new WireSupplyPlant([
    new WireThermalSpec("contact", 10, 0, 1, 0.1),
    new WireThermalSpec("air", 10, 0, 1, 0.1)
  ], 10, 100);

  public static function run():Void {
    checks = 0;
    var model = new WireFoamThermalModel(0.3, 50);
    check(model.assumed, "Unmeasured contact coefficients remain explicitly assumed");
    close(model.heatPerLength(70, 20), 15, 1e-12, "Total transfer includes foam preheating");
    close(model.cuttingPowerPerLength(70), 6, 1e-12, "Cutting flux counts only heat above onset");
    close(model.cuttingPowerPerLength(50), 0, 0, "An onset-temperature wire has no excess cutting heat");
    close(model.cuttingPowerPerLength(20), 0, 0, "A cold wire has no cutting heat");
    var measured = WireFoamThermalModel.calibrate(70, 20, 0.5, 7.5, 50);
    check(!measured.assumed, "Independent heat-transfer calibration records its provenance");
    close(measured.conductancePerLength, 0.3, 1e-12, "Heat-transfer measurement round trip");
    refuse(() -> {
      WireFoamThermalModel.calibrate(20, 20, 0.5, 7.5, 50);
    }, "positive independently measured heat");
    refuse(() -> {
      new WireFoamThermalModel(0, 50);
    }, "positive finite conductance");
    refuse(() -> {
      model.heatPerLength(70, 60);
    }, "onset above ambient");
    refuse(() -> {
      model.cuttingPowerPerLength(Math.NaN);
    }, "finite wire temperature");

    var p = plant();
    refuse(() -> {
      p.cuttingPowerPerLength(0);
    }, "explicit foam heat-transfer model");
    p.setFoamContact(0, model, 1, 0.5);
    p.step(0, 1);
    check(p.power(0) > 0 && !p.canCut(0), "Electrical power cannot make a cold wire remove foam");
    p.step(80, 1);
    // Constant R gives 10 W. Half the wire in air loses 0.05*(T-20),
    // half in foam loses 0.15*(T-20). Therefore T=70, not the T=60
    // obtained by double-counting air loss over the immersed half.
    close(p.temperature(0), 70, 1e-5, "Air cooling is replaced only over the immersed length");
    close(p.temperature(1), 120, 0.04, "The other parallel wire remains in air");
    close(p.foamHeatWatts(0), 7.5, 1e-5, "Foam heat transfer is actual contact length times local flux");
    close(p.cuttingPowerPerLength(0), 6, 1e-5, "Kerf query uses temperature-derived effective heat");
    check(Math.abs(p.cuttingPowerPerLength(0) - p.power(0)) > 1, "Supply watts per metre are not cutting heat");
    close(p.power(0), p.foamHeatWatts(0) + 0.05 * (p.temperature(0) - 20), 1e-5,
      "Steady electrical, foam and air powers balance");
    var before = p.temperature(0);
    p.step(0.001, 0);
    var derivative = (p.temperature(0) - before) / 0.001;
    close(derivative, -0.2 * (before - 20), 0.002, "Cooling rate accounts for stored heat and both environments");
    check(p.power(0) == 0 && p.cuttingPowerPerLength(0) > 0 && p.canCut(0),
      "Stored wire heat survives a supply-off command");
    p.setConnected(0, false);
    check(p.cuttingPowerPerLength(0) == 0 && p.foamHeatWatts(0) == 0 && !p.canCut(0),
      "A broken wire supplies no installed cutting line");
    p.setConnected(0, true);
    refuse(() -> {
      p.setCuttingLoad(0, 1);
    }, "cannot be counted together");
    refuse(() -> {
      p.setRemovalRate(0, 1e-6, 1e6);
    }, "cannot be counted together");
    refuse(() -> {
      p.setFoamContact(0, model, 1, 1.1);
    }, "physical lengths");
    p.setFoamContact(0, model, 1, 1);
    p.step(80, 1);
    close(p.temperature(0), 20 + 10 / 0.3, 1e-5, "Full immersion replaces all free-air cooling");
    p.setFoamContact(0, model, 1, 0);
    p.step(120, 1);
    close(p.temperature(0), 120, 0.001, "Leaving foam restores free-air heat loss");
    close(p.foamHeatWatts(0), 0, 0, "A configured model does not imply physical foam contact");
    p.clearFoamContact(0);
    p.setCuttingLoad(0, 1);
    refuse(() -> {
      p.setFoamContact(0, model, 1, 0.5);
    }, "cannot be counted together");

    p = plant();
    p.setFoamContact(0, new WireFoamThermalModel(1000000, 50), 1, 1);
    refuse(() -> {
      p.step(1, 1, 1000);
    }, "integration budget");
    check(p.elapsed == 0 && p.duty == 0 && p.temperature(0) == 20,
      "Rejected thermal work does not partially change the plant");
    // Strong contact needs its own thermal time constant, independent of the
    // wire's free-air one. A fixed 10 ms integrator would diverge here.
    p = plant();
    p.setFoamContact(0, new WireFoamThermalModel(10000, 20.0001), 1, 1);
    p.step(0.01, 1);
    close(p.temperature(0), 20.001, 1e-9, "Contact conductance bounds integration steps");
    println('Wire/foam thermal boundary: $checks assertions passed');
  }
}
