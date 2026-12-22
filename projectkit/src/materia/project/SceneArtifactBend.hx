package materia.project;

import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionWaypoint;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.sheetmetal.ProcessRuleRecord.ProcessToolingRecord;

/** A bend names authored stock and a rebuilt press step; its tool frame is the mission step's `at`. */
typedef SceneArtifactBend = {
  var stock:String;
  var bend:Int;
  var programStep:Int;
  var orientation:SceneArtifactBendOrientation;
  var grip:SceneArtifactSheetGrip;
  /** Unit direction of registration travel in the bound press process frame. */
  var registrationAxis:Array<Float>;
  var control:SceneArtifactBendControl;
  /** Material grip translation at sheet height, clear of the gauge faces, in press-frame metres. */
  var registrationEntry:Array<Float>;
  /** Translation from released grip to tooling-clear grip, in press-frame metres. */
  var withdrawalTranslation:Array<Float>;
  /** Optional new material grip, sealed while the press holds at the clamping point. */
  @:optional var clampRegrip:SceneArtifactSheetGrip;
  /** Checked primary-tool joint approach, reached with a planned free-tool move while the press owns the stock. */
  @:optional var clampApproach:Array<SceneArtifactJointTarget>;
}

/** Stock face, gauge-facing end and lateral bend centre; press dimensions use millimetres. */
typedef SceneArtifactBendOrientation = {
  var faceAUp:Bool;
  var reverse:Bool;
  var bedCenterMm:Float;
}

/** The physical grip belongs to wall material, independent of native face or child-body handles. */
typedef SceneArtifactSheetGrip = {
  var wall:Int;
  var xMm:Float;
  var yMm:Float;
  var faceA:Bool;
  var rotation:Float;
}

/** Explicit robot-side bounds; the active controller supplies the servo period. */
typedef SceneArtifactBendControl = {
  var creepSpeedMetresPerSecond:Float;
  var maximumCreepMetres:Float;
  var phaseTimeoutSeconds:Float;
  var gain:Float;
  var maximumLinearSpeed:Float;
  var maximumAngularSpeed:Float;
  var maximumFollowDeviationMetres:Float;
  var registrationDistanceMetres:Float;
  var registrationAngleRadians:Float;
}

/** Place the held stock on the step's support, then contact the named wall grip afresh. */
typedef SceneArtifactRegrip = {
  var stock:String;
  var grip:SceneArtifactSheetGrip;
  var toolFrame:SceneArtifactPlace;
  /** Checked new pickup approach, reached through the shared collision planner after releasing the stock. */
  @:optional var approach:Array<SceneArtifactMissionWaypoint>;
}

/** Installed process facts live once on the press binding, rebuilt from its assembly and tooling. */
@:wire typedef SceneArtifactPressBending = {
  @:id(1) var frame:SceneArtifactPlace;
  @:id(2) var carrier:String;
  @:id(3) var stations:Array<SceneArtifactBendingStation>;
}

/** Contact datums at measured zero ram travel, in press-frame millimetres. */
@:wire typedef SceneArtifactBendingStation = {
  @:id(1) var id:String;
  @:id(2) var dieTopHeightMm:Float;
  @:id(3) var punchLineYmm:Float;
  @:id(4) var openTipHeightMm:Float;
  @:id(5) var tooling:ProcessToolingRecord;
}
