package materia.toolpath.motion;

import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningMission;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningSetupJoint;
import materia.toolpath.tool.Tool;

/** A stock occurrence a CNC job may cut: its raw geometry and CAD bounds in metres. */
typedef CncJobStock = {
  var occurrence:String;
  var minimum:Array<Float>;
  var maximum:Array<Float>;
  var center:Array<Float>;
  var density:Float;
  var mesh:{positions:Array<Float>, indices:Array<Int>};
}

typedef CncJob = {
  @:optional var setupJoints:Array<SceneArtifactMachiningSetupJoint>;
  @:optional var kinematicPreview:Bool;
  @:optional var mission:SceneArtifactMachiningMission;
  @:optional var powerUpSideOffsets:Array<materia.project.SceneArtifact.SceneArtifactPowerUpSideOffset>;
  @:optional var powerUpOffsets:Array<materia.project.SceneArtifact.SceneArtifactPowerUpOffset>;
  var source:String;
  var axes:Array<String>;
  /** The rotary joint the program indexes with its A word; see SceneArtifactMachining. */
  @:optional var rotaryAxis:String;
  var spindle:String;
  /** Explicit process-channel namespace; independent of the spindle occurrence path. */
  var channelScope:String;
  /** G54 in machine coordinates. */
  var workOffset:Array<Float>;
  @:optional var workOffsets:Array<{number:Int, offset:Array<Float>}>;
  @:optional var stockSpacing:Float;
  @:optional var targets:Array<{id:String, stock:String, positions:Array<Float>, indices:Array<Int>}>;
  /** The tool table; G43 H numbers are tool numbers. */
  var tools:Array<Tool>;
  var loop:Bool;
  /** All stock occurrences the job may cut, selected by the machine's part-presence input. */
  var stocks:Array<String>;
  /** Each stock occurrence's raw geometry and CAD bounds in metres. */
  var stockSources:Array<CncJobStock>;
  /** The finished part, a closed mesh in the stock part's frame: the cut stock is compared with it. */
  @:optional var target:{positions:Array<Float>, indices:Array<Int>};
  /** The part showing the tool in the spindle; each loaded tool's shape replaces its geometry. */
  @:optional var toolPart:String;
  /** The tool in the spindle when the job starts. */
  @:optional var loadedTool:Int;
  /** The controller the machine's steppers are nominally wired to; its step rate caps the axes. */
  @:optional var controller:{stepTickHz:Int};
  @:optional var controllerId:String;
  /** Where a robot-tended machine parks for loading, in machine coordinates; its program ends there. */
  @:optional var loadPosition:Array<Float>;
}
