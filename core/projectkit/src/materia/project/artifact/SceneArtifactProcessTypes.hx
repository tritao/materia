package materia.project.artifact;

import materia.project.artifact.SceneArtifactMissionTypes.SceneArtifactPowerUpOffset;
import materia.project.artifact.SceneArtifactMissionTypes.SceneArtifactPowerUpSideOffset;

@:wire typedef SceneArtifactMachiningMission = {
  @:id(1) var id:String;
  @:id(2) var label:String;
}

/** Geometric setup condition, in metres for translation and radians for rotation. */
@:wire typedef SceneArtifactMachiningSetupJoint = {
  @:id(1) var joint:String;
  @:id(2) var position:Float;
  @:id(3) var tolerance:Float;
}

/**
 * A machining job the generator made for its own machine, with everything needed to run it (since
 * version 20). Lengths are metres, whatever the scene's unit.
 *
 * The machine's `axes` are three prismatic joints whose positions are machine X, Y and Z, and machine
	 * coordinates name where the spindle's gauge line is: the origin of the `spindle` occurrence, whose
	 * +Z runs up the spindle axis. `workOffset` is G54 in machine coordinates. Each tool in `tools` hangs
 * `length` below the gauge line and has the shape `profile` (a toolpath cutter profile's `encode`),
	 * so the program's G43 H numbers are the tool numbers. `stocks` are the occurrences the tool may cut and
 * `sacrificial` those it may run into without harm, such as a spoilboard under through holes.
 * `toolPart` is the occurrence that shows the tool in the spindle, whose shape changes with the tool,
 * and `loadedTool` the number of the tool in the spindle when the job starts.
 * `target` names a part of the artifact that no occurrence uses: the finished part, in the stock's
 * frame, to compare the machined stock with. A looping job starts again when the program ends.
 * `controller` is the controller the machine's steppers are nominally wired to: the machine's own
 * limits are the motors' and drives', and the controller's step rate caps them further.
 */
@:wire typedef SceneArtifactWorkOffset = {
  @:id(1) var number:Int;
  @:id(2) var offset:Array<Float>;
}

@:wire typedef SceneArtifactMachiningTarget = {
  @:id(1) var id:String;
  @:id(2) var part:String;
  @:id(3) var stock:String;
  @:id(4) var position:Array<Float>;
  @:id(5) var angle:Float;
}

@:wire typedef SceneArtifactMachining = {
  @:id(1) @:optional var setupJoints:Array<SceneArtifactMachiningSetupJoint>;
  /** Explicit ideal-motion preview: travel checks apply, motor-load qualification does not. */
  @:id(2) @:optional var kinematicPreview:Bool;
  @:id(3) @:optional var mission:SceneArtifactMachiningMission;
  @:id(4) @:optional var powerUpOffsets:Array<SceneArtifactPowerUpOffset>;
  @:id(5) @:optional var powerUpSideOffsets:Array<SceneArtifactPowerUpSideOffset>;
  @:id(6) @:optional var program:String;
  /** Relative to the source project or prebuilt artifact; exactly one program source. */
  @:id(7) @:optional var programFile:String;
  @:id(8) @:optional var programSha256:String;
  @:id(9) @:optional var workOffsets:Array<SceneArtifactWorkOffset>;
  /** Stock sampling pitch in metres; defaults to 0.5 mm. */
  @:id(10) @:optional var stockSpacing:Float;
  /** Finished meshes in the named stock's local SI frame. */
  @:id(11) @:optional var targets:Array<SceneArtifactMachiningTarget>;
  @:id(12) var axes:Array<String>;
  /** A rotary joint the program indexes with its A word (3+1): the stock turns with it under the spindle. */
  @:id(13) @:optional var rotaryAxis:String;
  @:id(14) var spindle:String;
  /** Process-channel namespace, explicitly selected by the machine generator. */
  @:id(15) var channelScope:String;
  @:id(16) var workOffset:Array<Float>;
  @:id(17) var tools:Array<SceneArtifactTool>;
  @:id(18) var stocks:Array<String>;
  @:id(19) @:optional var sacrificial:Array<String>;
  @:id(20) @:optional var toolPart:String;
  @:id(21) @:optional var loadedTool:Int;
  @:id(22) @:optional var target:String;
  @:id(23) @:optional var loop:Bool;
  @:id(24) @:optional var controller:SceneArtifactController;
  @:id(25) @:optional var controllerId:String;
  /** Where a robot-tended machine parks for loading, in machine coordinates. */
  @:id(26) @:optional var loadPosition:Array<Float>;
}

/**
 * The controller generates at most `stepTickHz` step edges a second per channel. Driver
 * microstepping and input-rate limits belong to the machine's actuators; binding combines them.
 */
@:wire typedef SceneArtifactController = {
  @:id(1) var stepTickHz:Int;
}

/** One tool of a machining job's tool table; see SceneArtifactMachining. */
@:wire typedef SceneArtifactTool = {
  @:id(1) var number:Int;
  @:id(2) var length:Float;
  @:id(3) var profile:Array<Array<Float>>;
}


/**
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

/** Versioned, producer-independent scene geometry exchange format. */
