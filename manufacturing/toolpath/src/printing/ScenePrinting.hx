package materia.toolpath.printing;

import materia.toolpath.machining.SceneMachining.SceneArtifactController;

/*
 * A print job the generator made for its own printer. Lengths are metres, whatever the scene's unit.
 *
 * `source` is the program as the printer's G-code (Klipper flavour: relative extrusion, `M104`/`M109`/`M140`/`M190`,
 * `M106`/`M107`), in machine coordinates: the positions of the three `axes`, prismatic joints whose values are
 * machine X, Y and Z (the bed's Z grows as the bed goes down, so the nozzle rises relative to it). The machine starts
 * where the assembly's initial pose puts it, referenced: a leading `G28` is not run, because the virtual device has
 * no switch inputs for a CoreXY yet. The `extruder` is the joint of the filament drive gear: it turns
 * `1 / gearRadius` radians per metre of filament, and the hotend melts at most `maxFlow` cubic metres a second.
 * `pressureAdvance` seconds (0 is off) is how far the extruder runs ahead of the flow it feeds, averaged over
 * `pressureAdvanceWindow` seconds; `rampLength` is how far along the path its rate ramps. `meltLag` seconds is how long
 * the melt takes to follow the filament: what flows out of the nozzle is the feed through a lag of that time, which
 * pressure advance (of the same time) cancels. `controller` is the
 * controller the steppers are wired to, as in a machining job.
 *
 * Each heater (the hotend, the bed) is run by the controller: the host sets its target on the analog channel
 * `target`, the board's PID and watchdog do the rest, and its report is the `tool_heater` sensor `sensor`, in the
 * board's slot `slot`, mounted on the occurrence `mount`. The numbers are the controller's tuning and the part's
 * assumed thermal plant. A heater's `fan` is the analog channel (duty 0 to 1) of the part fan that blows on it;
 * `feedsExtruder` says that pushing filament while it is below `minExtrusionTemperature` is a fault. `deposit`, when
 * given, is the occurrence that shows what is printed: the simulation lays the material on it as geometry of its own,
 * in the frame of the occurrence, whose origin is the machine's zero (the bed's front left corner at its surface),
 * and it rides the bed. `shaping`, when given, names the axes whose motion is input-shaped and with what: the shaper
 * (`zv`, `mzv` or `ei`) cancels the vibration of a mode at `frequency` hertz and `damping` ratio, and the other joints
 * are delayed to stay in step (see `InputShaper`).
 */
/** `@:wire` metadata for a print job; `source` (up to 40 MB Klipper G-code) is framed separately as raw UTF-8. */
@:wire typedef SceneArtifactPrintingHeader = {
  @:id(1) var axes:Array<String>;
  @:id(2) var extruder:String;
  @:id(3) var filamentDiameter:Float;
  @:id(4) var gearRadius:Float;
  @:id(5) var maxFlow:Float;
  @:id(6) var pressureAdvance:Float;
  @:id(7) var pressureAdvanceWindow:Float;
  @:id(8) var meltLag:Float;
  @:id(9) var rampLength:Float;
  @:id(10) var heaters:Array<SceneArtifactHeater>;
  @:id(11) var controller:SceneArtifactController;
  @:id(12) var minExtrusionTemperature:Float;
  @:id(13) @:optional var deposit:String;
  @:id(14) @:optional var shaping:Array<SceneArtifactShaper>;
}

typedef SceneArtifactPrinting = {
  var source:String;
  var axes:Array<String>;
  var extruder:String;
  var filamentDiameter:Float;
  var gearRadius:Float;
  var maxFlow:Float;
  var pressureAdvance:Float;
  var pressureAdvanceWindow:Float;
  var meltLag:Float;
  var rampLength:Float;
  var heaters:Array<SceneArtifactHeater>;
  var controller:SceneArtifactController;
  /** The material's minimum extrusion temperature, degrees Celsius: the static check and the controller refuse to extrude colder. */
  var minExtrusionTemperature:Float;
  @:optional var deposit:String;
  @:optional var shaping:Array<SceneArtifactShaper>;
}

/** One axis's input shaper in a print job; see SceneArtifactPrinting. */
@:wire typedef SceneArtifactShaper = {
  @:id(1) var axis:String;
  @:id(2) var kind:String;
  @:id(3) var frequency:Float;
  @:id(4) var damping:Float;
}

/** One heater of a print job; see SceneArtifactPrinting. */
@:wire typedef SceneArtifactHeater = {
  @:id(1) var name:String;
  @:id(2) var sensor:String;
  @:id(3) var slot:Int;
  @:id(4) var mount:String;
  @:id(5) var target:String;
  @:id(6) @:optional var fan:String;
  /** The heater feeds the extruder: pushing filament while it is cold is a fault. */
  @:id(7) var feedsExtruder:Bool;
  @:id(8) var r0Ohm:Float;
  @:id(9) var t0Celsius:Float;
  @:id(10) var beta:Float;
  @:id(11) var pullupOhm:Float;
  @:id(12) var vRef:Float;
  @:id(13) var kp:Float;
  @:id(14) var ki:Float;
  @:id(15) var kd:Float;
  @:id(16) var maxDuty:Float;
  @:id(17) var maxTemperature:Float;
  @:id(18) var bandCelsius:Float;
  @:id(19) var pidRangeCelsius:Float;
  @:id(20) var gainWindowSeconds:Float;
  @:id(21) var gainMinCelsius:Float;
  @:id(22) var hysteresisCelsius:Float;
  @:id(23) var hysteresisWindowSeconds:Float;
  @:id(24) var heatCapacity:Float;
  @:id(25) var power:Float;
  @:id(26) var loss:Float;
  @:id(27) var fanLoss:Float;
  @:id(28) var ambient:Float;
}
