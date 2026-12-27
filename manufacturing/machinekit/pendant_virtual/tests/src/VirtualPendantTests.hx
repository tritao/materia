import machinekit.operator.PendantDisplaySignals;
import machinekit.pendant.device.VirtualPendant;
import std.bytes.Bytes;

class VirtualPendantTests {
  static function check(condition:Bool, what:String):Void {
    if (!condition) throw what;
  }

  static function lit(pixels:Bytes):Int {
    var count = 0;
    for (i in 0...pixels.length) {
      if (pixels.get(i) != 0) count++;
    }
    return count;
  }

  /** The pendant layout's display: one display on the glass, framed on the active area, bound to the pendant's joints. */
  static function checkModelDisplay():Void {
    var module = new machinekit.hmi.OledModule();
    var plainBodies = 0;
    var moduleBodies = module.bodies();
    if (moduleBodies != null) {
      for (body in moduleBodies) {
        if (body.id == "glass") {
          var plain = body.solid();
          check(cadkit.threads.Details.renderData(plain.shape).length == 0, "an undriven module's glass is plain");
          plain.close();
          plainBodies++;
        }
      }
    }
    check(plainBodies == 1, "the module has a glass body");
    var layout = machinekit.pendant.ReferencePendant.layout();
    var oled:Null<machinekit.hmi.OledModule> = null;
    for (placed in layout.controls) {
      if (placed.id == "display") oled = cast(placed.part, machinekit.hmi.OledModule);
    }
    if (oled == null) throw "the layout has a display";
    var found = 0;
    var oledBodies = oled.bodies();
    if (oledBodies != null) {
      for (body in oledBodies) {
        if (body.id != "glass") continue;
        var glass = body.solid();
        var details = cadkit.threads.Details.renderData(glass.shape);
        glass.close();
        check(details.length == 1, "the glass has one detail");
        var d = details[0];
        check(d.kind == materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.DISPLAY, "it is a display");
        check(d.source == PendantDisplaySignals.SOURCE, "it names the pendant OLED source");
        check(d.profile == machinekit.pendant.PendantMachine.reference().profile, "it names its operator profile");
        check(Math.abs(d.width - 57.01) < 1e-6 && Math.abs(d.height - 29.49) < 1e-6, "the active area's size");
        // x to the right and z toward the operator, so y is up; the active area is centred on the module's origin.
        check(Math.abs(d.xDirection[0] - 1) < 1e-9 && Math.abs(d.direction[2] - 1) < 1e-9, "the picture reads upright");
        check(Math.abs(d.origin[0]) < 1e-6 && Math.abs(d.origin[1]) < 1e-6, "centred on the module's origin");
        var joints = [for (j in machinekit.pendant.ReferencePendant.assembly().definition().joints) j.id => true];
        var expected = [
          PendantDisplaySignals.AXIS,
          PendantDisplaySignals.STEP,
          PendantDisplaySignals.WHEEL,
          PendantDisplaySignals.WHEEL_ENABLE,
          PendantDisplaySignals.ESTOP
        ].concat(PendantDisplaySignals.keys());
        check(d.bindings.length == expected.length, "every signal is bound: " + d.bindings.length);
        for (binding in d.bindings) {
          check(expected.contains(binding.signal), "a known signal: " + binding.signal);
          check(joints.exists(binding.joint), "a bound joint exists in the assembly: " + binding.joint);
        }
        materia.project.SurfaceDetailRenderData.SurfaceDetailRenderDataValues.validate(d);
        found++;
      }
    }
    check(found == 1, "the display module has a glass body");
  }

  /** A model whose joints are all at rest, as a display driver reads them. */
  static function restingInputs():materia.project.LiveDisplay.LiveInputs {
    return new RestingInputs();
  }

  static function brightest(rgba:Bytes):Int {
    var most = 0;
    for (i in 0...(rgba.length / 4).toInt()) most = Math.max(most, rgba.get(i * 4 + 2)).toInt();
    return most;
  }

  /** The display driver follows the pendant's own timeline: labels arrive, then it dims and blanks, whenever it is next called. */
  static function checkDriverTimeline():Void {
    var bindings = new Map<String, String>();
    for (binding in machinekit.pendant.ReferencePendant.displayBindings()) bindings.set(binding.signal, binding.joint);
    var config = new materia.project.LiveDisplay.LiveDisplayConfig(PendantDisplaySignals.SOURCE,
      machinekit.pendant.PendantMachine.reference().profile,
      bindings);
    var driver = new machinekit.pendant.device.PendantDisplayDriver(config);
    defer driver.dispose();
    var inputs = restingInputs();
    var first = driver.advance(0, inputs);
    check(first != null && first.length == 128 * 64 * 4, "the driver draws a first picture");
    var now = 0;
    var changes = 0;
    while (now < 3000) {
      now += 16;
      if (driver.advance(now, inputs) != null) changes++;
    }
    check(changes >= 3, "the link comes up and the labels arrive while it runs: " + changes + " pictures");
    check(driver.advance(3000, inputs) == null, "nothing changes while nothing happens");
    // Pushing the E-stop's head opens the chain the pendant reads back, and it says so; releasing it clears the alert.
    var estopJoint = bindings.get(PendantDisplaySignals.ESTOP);
    if (estopJoint == null) throw "the layout binds the E-stop joint";
    var stopped = driver.advance(3010, new PressedInputs(estopJoint));
    check(stopped != null, "pushing the E-stop changes the picture");
    check(driver.advance(3020, inputs) != null, "releasing the E-stop changes it back");
    // The editor draws nothing for a while: the next call finds the display dimmed, and later blank.
    var dimmed = driver.advance(15000, inputs);
    check(dimmed != null && brightest(dimmed) > 0 && brightest(dimmed) < 120, "dimmed after ten seconds idle");
    var blank = driver.advance(70000, inputs);
    check(blank != null && brightest(blank) == 0, "blank after a minute idle");
  }

  /** Every output of one pendant shares one simulation, which stops with its last user. */
  static function checkSharedDevice():Void {
    var bindings = new Map<String, String>();
    for (binding in machinekit.pendant.ReferencePendant.displayBindings()) bindings.set(binding.signal, binding.joint);
    var config = new materia.project.LiveDisplay.LiveDisplayConfig(PendantDisplaySignals.SOURCE,
      machinekit.pendant.PendantMachine.reference().profile,
      bindings);
    var before = machinekit.pendant.device.PendantDevice.active();
    var a = new machinekit.pendant.device.PendantDisplayDriver(config);
    defer a.dispose();
    var b = new machinekit.pendant.device.PendantDisplayDriver(config);
    defer b.dispose();
    check(machinekit.pendant.device.PendantDevice.active() == before + 1,
      "two outputs of one pendant run one simulation");
    var inputs = restingInputs();
    var pa = a.advance(100, inputs);
    var pb = b.advance(100, inputs);
    check(pa != null && pb != null && pa.compare(pb) == 0, "both see the same picture");
    a.release();
    check(machinekit.pendant.device.PendantDevice.active() == before + 1, "it keeps running for the one left");
    b.release();
    b.release();
    check(machinekit.pendant.device.PendantDevice.active() == before,
      "it stops with its last user, and a repeated release counts once");
  }

  /** A key's cap is lit by the pendant's own LED bits: the Stop key lights while the E-stop chain reads open. */
  static function checkKeyLed():Void {
    var bindings = new Map<String, String>();
    for (binding in machinekit.pendant.ReferencePendant.displayBindings()) bindings.set(binding.signal, binding.joint);
    var config = new materia.project.LiveDisplay.LiveDisplayConfig(PendantDisplaySignals.LED_SOURCE,
      machinekit.pendant.PendantMachine.reference().profile,
      bindings,
      PendantDisplaySignals.STOP);
    var led = new machinekit.pendant.device.PendantLedDriver(config);
    defer led.dispose();
    var inputs = restingInputs();
    var now = 0;
    var picture = led.advance(now, inputs);
    if (picture == null) throw "the LED draws a first picture";
    check(picture.length == led.width() * led.height() * 4, "the LED draws a first picture");
    var unlit = picture.get(0);
    while (now < 1000) {
      now += 16;
      led.advance(now, inputs);
    }
    var estopJoint = bindings.get(PendantDisplaySignals.ESTOP);
    if (estopJoint == null) throw "the layout binds the E-stop joint";
    var stopped = new PressedInputs(estopJoint);
    var lit:Null<Bytes> = null;
    for (_ in 0...20) {
      now += 16;
      var next = led.advance(now, stopped);
      if (next != null) lit = next;
    }
    check(lit != null && lit.get(0) > unlit * 2,
      "the Stop LED lights when the chain opens: " + unlit + " -> " + (lit?.get(0) ?? -1));
    led.release();
  }

  /** Turning the wheel with an axis selected asks the model to move the joint the model binds to that axis. */
  static function checkWheelJogsBoundJoint():Void {
    var bindings = new Map<String, String>();
    for (binding in machinekit.pendant.ReferencePendant.displayBindings()) bindings.set(binding.signal, binding.joint);
    bindings.set(PendantDisplaySignals.jog("x"), "machine/x");
    var config = new materia.project.LiveDisplay.LiveDisplayConfig(PendantDisplaySignals.SOURCE,
      machinekit.pendant.PendantMachine.reference().profile,
      bindings);
    var driver = new machinekit.pendant.device.PendantDisplayDriver(config);
    defer driver.dispose();
    var wheel = new WheelInputs(bindings);
    var now = 0;
    while (now < 2000) {
      now += 16;
      driver.advance(now, wheel);
    }
    check(driver.takeJogs().length == 0, "nothing turns, nothing jogs");
    // Four counts of a 400-count wheel, at x100 (0.1 per count).
    wheel.degrees = 4 * 360 / 400;
    var moved = 0.0;
    for (_ in 0...40) {
      now += 16;
      driver.advance(now, wheel);
      for (jog in driver.takeJogs()) {
        check(jog.joint == "machine/x", "the jog moves the bound joint: " + jog.joint);
        moved += jog.delta;
      }
    }
    check(Math.abs(moved - 0.4) < 1e-9, "four counts at x100 are 0.4 mm: " + moved);
    driver.release();
  }

  static function main():Void {
    checkModelDisplay();
    checkWheelJogsBoundJoint();
    checkKeyLed();
    checkSharedDevice();
    checkDriverTimeline();
    var pendant = new VirtualPendant(0);
    var pixels = pendant.pixels(0);
    check(pixels.length == VirtualPendant.WIDTH * VirtualPendant.HEIGHT, "the OLED is 128x64");
    check(lit(pixels) > 100, "NO LINK is drawn");
    check(pendant.checksum(0) != 0, "the frame has a checksum");
    check(pendant.displayPower(0) == VirtualPendant.POWER_ON, "awake at power-up");

    check(pendant.tick(10, 0, 3, 1, 0, true, true), "a state frame is due at 10 ms");
    check(pendant.frame().length == 8, "PENDANT_STATE is 8 bytes");
    check(!pendant.tick(11, 0, 3, 1, 0, true, true), "none is due a millisecond later");
    check(!pendant.onFrame(12, 0x202, Bytes.alloc(0)), "an empty controller frame is refused");
    check(pendant.leds(12) == 0, "no LEDs without a controller");

    check(lit(pendant.pixels(70000)) == 0, "blanked after a minute idle");
    check(pendant.displayPower(70000) == VirtualPendant.POWER_OFF, "reports the display off");
    pendant.close();

    // A controller attached, with a profile compiled the way the host does: the link comes up and the screen changes.
    var compiled = machinekit.operator.PendantCompiler.compile(machinekit.operator.ReferenceOperatorProfiles.hobber(),
      [1, 10, 100],
      50,
      250);
    var linked = new VirtualPendant(0);
    var bare = linked.checksum(0);
    linked.attachController(0, compiled.profile, compiled.reasons, compiled.labels);
    var now = 0;
    while (now < 2000) {
      linked.tick(now, 0, 5, 0, 0, true, true);
      now += 16;
    }
    check(linked.checksum(now) != bare, "the screen follows the controller");
    check(linked.takeJog() == null, "no wheel turns, no jog");
    linked.close();
    trace("virtual pendant tests passed");
  }
}

/** Every joint at rest: nothing pressed, every position the first. */
private class RestingInputs implements materia.project.LiveDisplay.LiveInputs {
  public function new() {}

  public function position(joint:String):Float return 0.0;

  public function detentIndex(joint:String):Int return 0;

  public function pressed(joint:String):Bool return false;
}

/** Every joint at rest except one that is pressed. */
private class PressedInputs extends RestingInputs {
  final joint:String;

  public function new(joint:String) {
    super();
    this.joint = joint;
  }

  override public function pressed(id:String):Bool return id == joint;
}

/** The hobber's X axis selected (position 1), x100, the wheel enabled, the wheel at `degrees`. */
private class WheelInputs implements materia.project.LiveDisplay.LiveInputs {
  public var degrees = 0.0;
  final wheel:String;
  final axis:String;
  final step:String;
  final enable:String;

  public function new(bindings:Map<String, String>) {
    wheel = bound(bindings, PendantDisplaySignals.WHEEL);
    axis = bound(bindings, PendantDisplaySignals.AXIS);
    step = bound(bindings, PendantDisplaySignals.STEP);
    enable = bound(bindings, PendantDisplaySignals.WHEEL_ENABLE);
  }

  /** The joint `signal` is bound to; a pendant that leaves a control unbound fails the test here. */
  static function bound(bindings:Map<String, String>, signal:String):String {
    var joint = bindings.get(signal);
    if (joint == null) throw 'No joint is bound to $signal';
    return joint;
  }

  public function position(joint:String):Float return joint == wheel ? degrees : 0.0;

  public function detentIndex(joint:String):Int return joint == axis ? 1 : joint == step ? 2 : 0;

  public function pressed(joint:String):Bool return joint == enable;
}
