package materia.project.artifact;

import materia.project.artifact.SceneArtifactMissionTypes.SceneArtifactPowerUpOffset;
import materia.project.artifact.SceneArtifactMissionTypes.SceneArtifactPowerUpSideOffset;

typedef SceneArtifactMachiningMission = {
  var id:String;
  var label:String;
}

/** Geometric setup condition, in metres for translation and radians for rotation. */
typedef SceneArtifactMachiningSetupJoint = {
  var joint:String;
  var position:Float;
  var tolerance:Float;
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
typedef SceneArtifactMachining = {
  @:optional var setupJoints:Array<SceneArtifactMachiningSetupJoint>;
  /** Explicit ideal-motion preview: travel checks apply, motor-load qualification does not. */
  @:optional var kinematicPreview:Bool;
  @:optional var mission:SceneArtifactMachiningMission;
  @:optional var powerUpOffsets:Array<SceneArtifactPowerUpOffset>;
  @:optional var powerUpSideOffsets:Array<SceneArtifactPowerUpSideOffset>;
  @:optional var program:String;
  /** Relative to the source project or prebuilt artifact; exactly one program source. */
  @:optional var programFile:String;
  @:optional var programSha256:String;
  @:optional var workOffsets:Array<{number:Int, offset:Array<Float>}>;
  /** Stock sampling pitch in metres; defaults to 0.5 mm. */
  @:optional var stockSpacing:Float;
  /** Finished meshes in the named stock's local SI frame. */
  @:optional var targets:Array<{id:String, part:String, stock:String, position:Array<Float>, angle:Float}>;
  var axes:Array<String>;
  /** A rotary joint the program indexes with its A word (3+1): the stock turns with it under the spindle. */
  @:optional var rotaryAxis:String;
  var spindle:String;
  /** Process-channel namespace, explicitly selected by the machine generator. */
  var channelScope:String;
  var workOffset:Array<Float>;
  var tools:Array<SceneArtifactTool>;
  var stocks:Array<String>;
  @:optional var sacrificial:Array<String>;
  @:optional var toolPart:String;
  @:optional var loadedTool:Int;
  @:optional var target:String;
  @:optional var loop:Bool;
  @:optional var controller:SceneArtifactController;
  @:optional var controllerId:String;
  /** Where a robot-tended machine parks for loading, in machine coordinates. */
  @:optional var loadPosition:Array<Float>;
}

/**
 * The controller generates at most `stepTickHz` step edges a second per channel. Driver
 * microstepping and input-rate limits belong to the machine's actuators; binding combines them.
 */
@:wire typedef SceneArtifactController = {
  @:id(1) var stepTickHz:Int;
}

/** One tool of a machining job's tool table; see SceneArtifactMachining. */
typedef SceneArtifactTool = {
  var number:Int;
  var length:Float;
  var profile:Array<Array<Float>>;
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
typedef SceneArtifactShaper = {
  var axis:String;
  var kind:String;
  var frequency:Float;
  var damping:Float;
}

/** One heater of a print job; see SceneArtifactPrinting. */
typedef SceneArtifactHeater = {
  var name:String;
  var sensor:String;
  var slot:Int;
  var mount:String;
  var target:String;
  @:optional var fan:String;
  /** The heater feeds the extruder: pushing filament while it is cold is a fault. */
  var feedsExtruder:Bool;
  var r0Ohm:Float;
  var t0Celsius:Float;
  var beta:Float;
  var pullupOhm:Float;
  var vRef:Float;
  var kp:Float;
  var ki:Float;
  var kd:Float;
  var maxDuty:Float;
  var maxTemperature:Float;
  var bandCelsius:Float;
  var pidRangeCelsius:Float;
  var gainWindowSeconds:Float;
  var gainMinCelsius:Float;
  var hysteresisCelsius:Float;
  var hysteresisWindowSeconds:Float;
  var heatCapacity:Float;
  var power:Float;
  var loss:Float;
  var fanLoss:Float;
  var ambient:Float;
}

/** Versioned, producer-independent scene geometry exchange format. */
