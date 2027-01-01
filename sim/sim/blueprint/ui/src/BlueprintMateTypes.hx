package materia.sim.blueprint.ui;

import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.TopologyKind;
import materia.sim.blueprint.ui.BlueprintMateTool.MateKindOption;
import materia.sim.blueprint.ui.BlueprintMateTool.MatePreviewStatus;
import materia.sim.blueprint.ui.BlueprintMateTool.MateSurfaceKind;
import materia.sim.blueprint.ui.BlueprintMateTool.PortMarkerRole;

/** Origin of a picked mate anchor: an existing named port or a raw B-Rep face/axis. */
enum MatePickSource {
  Port(ref:String, occurrenceId:String, portName:String, portKind:String, isTopologyResolved:Bool);
  BrepFace(occurrenceId:String, faceIndex:Int, surfaceKind:MateSurfaceKind, topoKind:TopologyKind, selector:String);
}

/** World-space 3D descriptor for one blueprint port (origin in metres, orthonormal world basis). */
typedef PortMarker3D = {
  final ref:String;
  final occurrenceId:String;
  final portName:String;
  final portKind:String;
  final origin:Array<Float>;
  final axisX:Array<Float>;
  final axisY:Array<Float>;
  final axisZ:Array<Float>;
  final worldPoseMm:BlueprintPose;
  final role:PortMarkerRole;
  final isTopologyResolved:Bool;
  final surfaceKind:MateSurfaceKind;
}

/** World-space and part-local descriptor of a picked named port or raw B-Rep face/axis. */
typedef MatePickTarget = {
  final occurrenceId:String;
  final source:MatePickSource;
  final surfaceKind:MateSurfaceKind;
  final displayLabel:String;
  final origin:Array<Float>;
  final axisX:Array<Float>;
  final axisY:Array<Float>;
  final axisZ:Array<Float>;
  final localPoseMm:BlueprintPose;
  final worldPoseMm:BlueprintPose;
}

/** Pure-data live pre-commit dry-run solve diagnosis and resulting preview poses. */
typedef MatePreviewDiagnosis = {
  final status:MatePreviewStatus;
  final statusLabel:String;
  final summary:String;
  final effectiveKind:MateKindOption;
  final effectiveAlign:String;
  final freeDofs:Int;
  final impliedMates:Array<String>;
  final conflictingMates:Array<String>;
  final previewPoses:Map<String, BlueprintPose>;
}

/** Structured outcome of a single click, stage, or confirm action in `BlueprintMateTool`. */
typedef MateClickResult = {
  final accepted:Bool;
  final completed:Bool;
  final mateId:Null<String>;
  final mateKind:Null<String>;
  final fromRef:Null<String>;
  final toRef:Null<String>;
  final align:Null<String>;
  final rollDeg:Float;
  final synthesizedPorts:Array<String>;
  final reusedPorts:Array<String>;
  final preview:Null<MatePreviewDiagnosis>;
  final message:String;
}
