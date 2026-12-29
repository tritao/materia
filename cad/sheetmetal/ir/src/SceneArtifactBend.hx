package materia.cad.sheetmetal.ir;

import materia.cad.sheetmetal.ir.ProcessRuleRecord.ProcessToolingRecord;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionWaypoint;
import materia.project.SceneArtifact.SceneArtifactPlace;

/** A bend names authored stock and a rebuilt press step; its tool frame is the mission step's `at`. */
@:wire typedef SceneArtifactBend = {
  @:id(1) var stock:String;
  @:id(2) var bend:Int;
  @:id(3) var programStep:Int;
  @:id(4) var orientation:SceneArtifactBendOrientation;
  @:id(5) var grip:SceneArtifactSheetGrip;
  /** Unit direction of registration travel in the bound press process frame. */
  @:id(6) var registrationAxis:Array<Float>;
  @:id(7) var control:SceneArtifactBendControl;
  /** Material grip translation at sheet height, clear of the gauge faces, in press-frame metres. */
  @:id(8) var registrationEntry:Array<Float>;
  /** Translation from released grip to tooling-clear grip, in press-frame metres. */
  @:id(9) var withdrawalTranslation:Array<Float>;
  /** Optional new material grip, sealed while the press holds at the clamping point. */
  @:id(10) @:optional var clampRegrip:SceneArtifactSheetGrip;
  /** Checked primary-tool joint approach, reached with a planned free-tool move while the press owns the stock. */
  @:id(11) @:optional var clampApproach:Array<SceneArtifactJointTarget>;
}

/** Stock face, gauge-facing end and lateral bend centre; press dimensions use millimetres. */
@:wire typedef SceneArtifactBendOrientation = {
  @:id(1) var faceAUp:Bool;
  @:id(2) var reverse:Bool;
  @:id(3) var bedCenterMm:Float;
}

/** The physical grip belongs to wall material, independent of native face or child-body handles. */
@:wire typedef SceneArtifactSheetGrip = {
  @:id(1) var wall:Int;
  @:id(2) var xMm:Float;
  @:id(3) var yMm:Float;
  @:id(4) var faceA:Bool;
  @:id(5) var rotation:Float;
}

/** Explicit robot-side bounds; the active controller supplies the servo period. */
@:wire typedef SceneArtifactBendControl = {
  @:id(1) var creepSpeedMetresPerSecond:Float;
  @:id(2) var maximumCreepMetres:Float;
  @:id(3) var phaseTimeoutSeconds:Float;
  @:id(4) var gain:Float;
  @:id(5) var maximumLinearSpeed:Float;
  @:id(6) var maximumAngularSpeed:Float;
  @:id(7) var maximumFollowDeviationMetres:Float;
  @:id(8) var registrationDistanceMetres:Float;
  @:id(9) var registrationAngleRadians:Float;
}

/** Place the held stock on the step's support, then contact the named wall grip afresh. */
@:wire typedef SceneArtifactRegrip = {
  @:id(1) var stock:String;
  @:id(2) var grip:SceneArtifactSheetGrip;
  @:id(3) var toolFrame:SceneArtifactPlace;
  /** Checked new pickup approach, reached through the shared collision planner after releasing the stock. */
  @:id(4) @:optional var approach:Array<SceneArtifactMissionWaypoint>;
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
