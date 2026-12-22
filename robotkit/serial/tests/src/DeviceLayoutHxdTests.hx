import robotkit.device.DeviceChannel;
import robotkit.device.DeviceInput;
import robotkit.device.DeviceLayout;
import robotkit.device.DeviceLayoutHxd;
import robotkit.device.DeviceLayoutHxdSchema;
import robotkit.device.DeviceLayoutHxdUnits;

/** HXD device layout tests: dimensional units, programmatic parity, lossless edit, and structural edits. */
class DeviceLayoutHxdTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("DeviceLayoutHxdTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-12):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw new Exception('DeviceLayoutHxdTests failed ($message): expected $expected, got $actual');
  }

  static function gantryLayoutSource():String {
    return '
// Dual-drive gantry + rotary spindle device layout in Haxeon Document (HXD).
device_layout "gantry-rkd6" #0001 {
  version = 1
  step_tick_rate = 20kHz // 50us step tick period

  board "gantry_main" #0010 {
    transport = "serial"

    axis "x_axis" #0101 {
      actuator = "motor/x_drive"
      direction = 1
      direction_setup_ticks = 2
    }

    axis "y_left" #0102 {
      actuator = "motor/y_left"
      direction = 1
      direction_setup_time = 100us // 2 ticks at 20kHz
      skew_bound = 2mm // dual-drive linear racking guard
    }

    axis "y_right" #0103 {
      actuator = "motor/y_right"
      direction = -1
      direction_setup_time = 0.1ms
      skew_bound = axis.y_left.skew_bound
    }

    encoder "y_left_enc" #0201 {
      actuator = "motor/y_left"
      counts_per_rev = 4096
      sample_rate = 1kHz
      pin_a = "PB0"
      pin_b = "PB1"
    }

    input "y_left_home" #0301 {
      switch_id = "switch/y_left_home"
      actuator = "motor/y_left"
      active_high = false
      pin = "PA0"
      debounce = 2ms
    }

    input "y_right_home" #0302 {
      switch_id = "switch/y_right_home"
      actuator = "motor/y_right"
      active_high = false
      pin = "PA1"
      debounce = 2ms
    }
  }

  board "rotary_aux" #0020 {
    step_tick_rate = 50000Hz
    transport = "can"

    axis "c_table" #0104 {
      actuator = "motor/c_table"
      direction = 1
      direction_setup_time = 0.04ms // 2 ticks at 50kHz
      skew_bound = 0.5deg // rotary table angular skew guard
    }

    axis "a_tilt" #0105 {
      actuator = "motor/a_tilt"
      direction = -1
      skew_bound = 0.01rad
    }

    input "c_index" #0303 {
      actuator = "motor/c_table"
      active_high = true
      pin = "PC2"
    }
  }
}
';
  }

  static function parityWithProgrammaticLayout():Void {
    final parsed = DeviceLayoutHxd.parse(gantryLayoutSource()).unwrap();
    final expected = new DeviceLayout([
      new DeviceChannel(0, "motor/x_drive", 1, 2, 0.0),
      new DeviceChannel(1, "motor/y_left", 1, 2, 0.002),
      new DeviceChannel(2, "motor/y_right", -1, 2, 0.002),
      new DeviceChannel(3, "motor/c_table", 1, 2, 0.5 * Math.PI / 180.0),
      new DeviceChannel(4, "motor/a_tilt", -1, 0, 0.01)
    ], [
      new DeviceInput(0, "switch/y_left_home", "motor/y_left", false, "PA0"),
      new DeviceInput(1, "switch/y_right_home", "motor/y_right", false, "PA1"),
      new DeviceInput(2, "c_index", "motor/c_table", true, "PC2")
    ]);

    check(parsed.name == "gantry-rkd6", "layout name");
    check(parsed.stepTickHz == 20000, "root 20kHz -> 20000 Hz");
    check(parsed.boards.length == 2, "2 controller boards");
    check(parsed.boards[0].stepTickHz == 20000 && parsed.boards[1].stepTickHz == 50000,
      "board step_tick_rate inheritance and override");
    check(parsed.encoders.length == 1 && parsed.encoders[0].countsPerRev == 4096,
      "encoder metadata compiled");
    final encRate = parsed.encoders[0].sampleRateHz;
    check(encRate != null, "encoder sample rate parsed");
    if (encRate != null) near(encRate, 1000.0, "1kHz encoder sample rate");

    final actual = parsed.layout;
    check(actual.channels.length == expected.channels.length, "channel count parity");
    for (i in 0...expected.channels.length) {
      final a = actual.channels[i];
      final e = expected.channels[i];
      check(a.index == e.index && a.actuator == e.actuator && a.direction == e.direction
        && a.directionSetupTicks == e.directionSetupTicks,
        'channel[$i] scalar parity');
      near(a.skewBound, e.skewBound, 'channel[$i] skewBound parity');
    }

    check(actual.inputs.length == expected.inputs.length, "input count parity");
    for (i in 0...expected.inputs.length) {
      final a = actual.inputs[i];
      final e = expected.inputs[i];
      check(a.index == e.index && a.switchId == e.switchId && a.actuator == e.actuator
        && a.activeHigh == e.activeHigh && a.pin == e.pin,
        'input[$i] parity');
    }

    // Verify compiled DeviceLayout round-trips identically through DeviceLayout JSON codec
    final roundTripped = DeviceLayout.decode(DeviceLayout.encode(actual));
    check(roundTripped.channels.length == 5 && roundTripped.inputs.length == 3,
      "HXD-compiled DeviceLayout survives JSON encode/decode round-trip");
    near(roundTripped.channels[1].skewBound, 0.002, "round-tripped linear skewBound");
    near(roundTripped.channels[3].skewBound, 0.5 * Math.PI / 180.0, "round-tripped rotary skewBound");
  }

  static function losslessEditsAndStructureTransactions():Void {
    final originalSource = gantryLayoutSource();
    final doc = DeviceLayoutHxd.parse(originalSource).unwrap();

    // 1. Lossless edit on linear skew_bound (2mm -> 3.5mm): preserves comments and updates y_right via formula
    final wider = doc.editField("0102", "skew_bound", DeviceLayoutHxdUnits.length(0.0035)).unwrap();
    final expectedSource = originalSource.replace("skew_bound = 2mm // dual-drive linear racking guard",
      "skew_bound = 3.5mm // dual-drive linear racking guard");
    check(wider.source == expectedSource,
      "Binding.edit preserves comments, formatting, and untouched formulas byte-for-byte");
    near(wider.layout.channels[1].skewBound, 0.0035, "y_left skew_bound updated to 3.5mm");
    near(wider.layout.channels[2].skewBound, 0.0035, "y_right follows y_left formula to 3.5mm");

    // 2. Lossless edit on rotary skew_bound (0.5deg -> 1.5deg)
    final rotary = wider.editField("0104", "skew_bound", DeviceLayoutHxdUnits.angle(1.5 * Math.PI / 180.0)).unwrap();
    check(rotary.source.contains("skew_bound = 1.5deg // rotary table angular skew guard"),
      "Binding.edit preserves unit suffix (deg) and inline comment");
    near(rotary.layout.channels[3].skewBound, 1.5 * Math.PI / 180.0, "c_table skew_bound updated to 1.5deg");

    // 3. Reject direct edit of a formula field without mutating original snapshot
    check(doc.editField("0103", "skew_bound", DeviceLayoutHxdUnits.length(0.004)).isErr(),
      "Binding.edit rejects editing a formula field directly");
    check(doc.source == originalSource, "failed edit keeps original snapshot intact");

    // 4. Lossless setField inserting an optional skew_bound on x_axis (#0101)
    final withXSkew = doc.setField("0101", "skew_bound", "0.001m").unwrap();
    near(withXSkew.layout.channels[0].skewBound, 0.001, "setField inserts 0.001m skew_bound");
    check(withXSkew.source.contains("// dual-drive linear racking guard"), "setField preserves comments");

    // 5. StructureTransaction.Rename on 2-segment block path:
    //    Rename y_left (#0102) -> y_master; formula in y_right rewrites cleanly!
    final renamed = doc.renameBlock("0102", "y_master").unwrap();
    check(!renamed.source.contains("axis.y_left."), "Rename rewrites old 2-segment axis.y_left.* reference");
    check(renamed.source.contains("skew_bound = axis.y_master.skew_bound"),
      "y_right formula rewrites to axis.y_master.skew_bound");
    check(renamed.source.contains("// dual-drive linear racking guard"), "Rename preserves inline comments");
    near(renamed.layout.channels[2].skewBound, 0.002, "renamed reference still resolves to 2mm");

    // 6. StructureTransaction.Move: move a_tilt (#0105) from rotary_aux (#0020) to gantry_main (#0010)
    final moved = renamed.moveBlock("0105", "0010").unwrap();
    check(moved.boards[0].channelCount == 4 && moved.boards[1].channelCount == 1,
      "StructureTransaction.Move updates board channel counts (4 main, 1 aux)");
    check(moved.layout.channels[3].actuator == "motor/a_tilt"
      && moved.layout.channels[4].actuator == "motor/c_table",
      "moved axis re-indexes sequentially in new board order");

    // Verify 2-segment slug helper edge cases
    check(DeviceLayoutHxdSchema.slug("4th Axis - Rotary!") == "_4th_axis_rotary",
      "slug normalizes leading digits and punctuation");
  }

  static function validationRejectsInvalidLayouts():Void {
    final base = gantryLayoutSource();
    // Wrong dimension for skew_bound (time instead of length/angle)
    check(DeviceLayoutHxd.parse(base.replace("skew_bound = 2mm", "skew_bound = 5ms")).isErr(),
      "reject time quantity for skew_bound");
    // Dimensionless number for skew_bound
    check(DeviceLayoutHxd.parse(base.replace("skew_bound = 2mm", "skew_bound = 0.002")).isErr(),
      "reject dimensionless skew_bound");
    // Negative skew_bound
    check(DeviceLayoutHxd.parse(base.replace("skew_bound = 2mm", "skew_bound = -1mm")).isErr(),
      "reject negative skew_bound");
    // Invalid direction
    check(DeviceLayoutHxd.parse(base.replace("direction = -1", "direction = 2")).isErr(),
      "reject direction other than 1 or -1");
    // Duplicate pin
    check(DeviceLayoutHxd.parse(base.replace("pin = \"PA1\"", "pin = \"PA0\"")).isErr(),
      "reject duplicate input pin");
    // Duplicate switch_id
    check(DeviceLayoutHxd.parse(base.replace("switch_id = \"switch/y_right_home\"",
      "switch_id = \"switch/y_left_home\"")).isErr(),
      "reject duplicate switch_id");
    // Unsupported schema version
    check(DeviceLayoutHxd.parse(base.replace("version = 1", "version = 2")).isErr(),
      "reject unsupported schema version");
    // direction_setup_time without step_tick_rate
    final noRate =
      '
device_layout "no-rate" #b001 {
  board "b0" #b010 {
    axis "x" #b101 {
      actuator = "motor/x"
      direction_setup_time = 100us
    }
  }
}
';
    check(DeviceLayoutHxd.parse(noRate).isErr(),
      "reject direction_setup_time when no step_tick_rate is set");
  }

  public static function main():Void {
    parityWithProgrammaticLayout();
    losslessEditsAndStructureTransactions();
    validationRejectsInvalidLayouts();
    println("DeviceLayout HXD tests passed");
  }
}
