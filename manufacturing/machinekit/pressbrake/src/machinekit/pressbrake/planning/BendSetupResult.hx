package machinekit.pressbrake.planning;

import cadkit.sheetmetal.process.BendProcessResult;
import std.collections.ReadonlyArray;

/** Rebuilt single-bend data. Stroke poses are sampled geometry, not a collision clearance certificate. */
class BendSetupResult {
  final strokePoses:Array<PressSheetPose>;
  public function new(public final bend:Int,
      public final station:String,
      public final orientation:BendOrientation,
      public final gaugeEdge:GaugeEdge,
      public final registration:BendRegistration,
      public final process:BendProcessResult,
      public final ramTravel:Float,
      public final sampledSwing:PressEnvelope,
      stroke:Array<PressSheetPose>) {
    strokePoses = stroke.copy();
  }
  public function stroke():ReadonlyArray<PressSheetPose> return strokePoses;
}
