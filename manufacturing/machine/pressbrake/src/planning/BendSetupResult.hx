package materia.machine.pressbrake.planning;

import materia.cad.sheetmetal.process.BendProcessResult;
import std.collections.ReadonlyArray;

/** Construction payload for a rebuilt single-bend setup result. */
typedef BendSetupResultData = {
  bend:Int,
  station:String,
  orientation:BendOrientation,
  gaugeEdge:GaugeEdge,
  registration:BendRegistration,
  process:BendProcessResult,
  ramTravel:Float,
  sampledSwing:PressEnvelope,
  stroke:Array<PressSheetPose>
}

/** Rebuilt single-bend data. Stroke poses are sampled geometry, not a collision clearance certificate. */
class BendSetupResult {
  public final bend:Int;
  public final station:String;
  public final orientation:BendOrientation;
  public final gaugeEdge:GaugeEdge;
  public final registration:BendRegistration;
  public final process:BendProcessResult;
  public final ramTravel:Float;
  public final sampledSwing:PressEnvelope;
  final strokePoses:Array<PressSheetPose>;

  public function new(data:BendSetupResultData) {
    bend = data.bend;
    station = data.station;
    orientation = data.orientation;
    gaugeEdge = data.gaugeEdge;
    registration = data.registration;
    process = data.process;
    ramTravel = data.ramTravel;
    sampledSwing = data.sampledSwing;
    strokePoses = data.stroke.copy();
  }

  public function stroke():ReadonlyArray<PressSheetPose> return strokePoses;
}
