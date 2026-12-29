package materia.toolpath.machining;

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
