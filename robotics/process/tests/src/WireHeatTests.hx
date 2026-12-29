import materia.process.foam.WireSupplyPlant;
import materia.process.foam.WireThermalSpec;
import materia.spatial.Vec3;
import materia.toolpath.motion.HeaterBinding;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.path.HeatSetpoint;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.tool.ToolLibrary;

class WireHeatTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function near(a:Float, b:Float, tolerance:Float, message:String):Void
    check(Math.abs(a - b) < tolerance, '$message: $a versus $b');

  static function wire(name:String, coefficient:Float = 0):WireThermalSpec
    return WireThermalSpec(name, 10, coefficient, 1, 0.2);

  static function plant(count:Int, limit:Float = 100):WireSupplyPlant
    return WireSupplyPlant([for (i in 0...count) wire('wire-$i')], 20, limit, {
      ambient: 20,
      transformerCapacity: 1,
      transformerLoss: 1,
      ratedRise: 40,
      cutoutCelsius: 80
    });

  public static function run():Void {
    checks = 0;
    final cold = plant(1);
    final predicted = cold.coldPreheatSeconds(0.5, 50);
    final analytic = -5 * Math.log(1 - 30 / 50);
    check(predicted >= analytic && predicted - analytic < 0.0100001,
      "preheat bounds the analytic RC heating time to one forecast sample");
    check(cold.elapsed == 0 && cold.temperature(0) == 20 && cold.duty == 0, "forecast leaves the live plant unchanged");
    final slow = WireSupplyPlant([wire("fast"), WireThermalSpec("slow", 10, 0, 2, 0.2)], 20, 100);
    near(slow.coldPreheatSeconds(0.5, 50), 2 * analytic, 0.0100001,
      "parallel preheat waits for the slowest installed wire");
    var failure = "";
    try cold.coldPreheatSeconds(0.5, 70) catch (error:Exception) failure = '$error';
    check(failure.contains("cannot reach"), "preheat refuses an unattainable equilibrium temperature");
    failure = "";
    try cold.coldPreheatSeconds(0.5, 50, 0.01) catch (error:Exception) failure = '$error';
    check(failure.contains("forecast horizon"), "preheat obeys its time horizon");
    failure = "";
    try cold.coldPreheatSeconds(0.5, 50, 120, 0.01, 1) catch (error:Exception) failure = '$error';
    check(failure.contains("sample budget"), "preheat obeys its calculation budget");
    final undersized = WireSupplyPlant([WireThermalSpec("load", 0.1, 0, 10000, 0.01)], 10, 1, {
      ambient: 20,
      transformerCapacity: 0.1,
      transformerLoss: 1,
      ratedRise: 40,
      cutoutCelsius: 80
    });
    failure = "";
    try undersized.coldPreheatSeconds(1, 400) catch (error:Exception) failure = '$error';
    check(failure.contains("cutout"), "preheat refuses a transformer trip before the wire is hot");
    final one = plant(1);
    final tau = one.wires[0].timeConstant();
    one.step(tau, 0.5); // 10 V / 10 ohm -> 10 W, equilibrium 70 C.
    near(one.temperature(0), 20 + 50 * (1 - Math.exp(-1)), 1e-8, "wire follows its analytic time constant");
    check(!one.settled(), "one time constant has not settled");
    one.step(30, 0.5);
    check(one.settled(), "wire settles without measured temperature feedback");
    near(one.temperature(0), 70, 0.05, "steady wire energy balance");
    one.setRemovalRate(0, 2e-6, 2e6); // 4 W into foam.
    one.step(40, 0.5);
    near(one.temperature(0), 50, 0.02, "foam load lowers wire temperature");
    final drifting = WireSupplyPlant([wire("resistive", 0.001)], 20, 100);
    drifting.step(40, 0.5);
    check(drifting.power(0) < 10 && drifting.temperature(0) < 70, "R(T) makes open-loop power drift");
    final six = plant(6);
    final single = plant(1);
    six.step(0, 0.5);
    single.step(0, 0.5);
    near(six.amps, 6 * single.amps, 1e-12, "parallel wires draw six times the current");
    final overloaded = plant(6, 2);
    overloaded.step(0.2, 0.5);
    check(overloaded.tripped && overloaded.volts == 0,
      "over-current heats the transformer until its thermal cutout trips");
    overloaded.step(0, 0);
    var refused = false;
    try overloaded.resetCutout() catch (_:Exception) refused = true;
    check(refused, "hot transformer cannot be reset");
    final before = overloaded.temperature(0);
    overloaded.step(1, 0.5);
    check(overloaded.temperature(0) < before, "tripped supply cools the wires");
    overloaded.step(20, 0);
    overloaded.resetCutout();
    check(!overloaded.tripped, "cooled transformer can be reset");
    six.setConnected(2, false);
    six.step(0, 0.5);
    near(six.amps, 5, 1e-12, "broken wire no longer draws current");
    check(!six.canCut(2) && six.canCut(0), "broken wire stops its own heat and cut");
    check(six.brokenWires().join(",") == "wire-2", "run report names the broken wire");
    final binding = HeaterBinding(10, 20, 10, 6);
    near(binding.command(Power(10)), 10, 1e-12, "power maps to nominal voltage, not PID temperature");
    refused = false;
    try binding.command(Temperature(200)) catch (_:Exception) refused = true;
    check(refused, "wire binding refuses a temperature target");
    refused = false;
    try HeaterBinding().command(Power(10)) catch (_:Exception) refused = true;
    check(refused, "printer binding refuses a power target");
    refused = false;
    try binding.command(Power(40)) catch (_:Exception) refused = true;
    check(refused, "preflight refuses supply current excess");
    final channels = ToolpathChannels("");
    final machine = MachineBinding("work", "x", "y", "z", 0.1, channels);
    machine.heaters.set("wire", binding);
    final span = Provenance(1, 1, 0);
    final program = ToolpathProgram([ToolpathOp.Heat("wire", Power(10), true, span)], ToolLibrary(),
      [Setup("work", Vec3(0, 0, 0))]);
    final lowered = ToolpathMotion.lower(program, machine).program;
    if (lowered == null) throw "wire heat did not lower";
    check(lowered.ops.length == 2, "wire heat lowers without a printer binding");
    switch lowered.ops[0] {
      case SetOutput(name, Analog(value)):
        check(name == "heater.wire.target" && value == 10, "lowering writes nominal voltage");
      case _:
        throw "wire heat did not set its supply output";
    }
    switch lowered.ops[1] {
      case WaitInput(name, _, _):
        check(name == "heater.wire.settled", "wire wait uses plant settling, not measured temperature");
      case _:
        throw "wire heat did not wait for settling";
    }
    println('Wire heat tests passed ($checks assertions)');
  }
}
