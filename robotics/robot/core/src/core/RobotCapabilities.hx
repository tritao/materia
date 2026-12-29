package materia.robot.core;

import std.collections.ReadonlyArray;

/** Immutable transport-independent capabilities with bounded execution contracts. */
class RobotCapabilities {
  final modes:Array<JointTargetMode>;
  final streamKinds:Array<String>;
  public var controlModes:ReadonlyArray<JointTargetMode> {
    get return modes;
  }
  public var streams:ReadonlyArray<String> {
    get return streamKinds;
  }
  public function new(public final id:RobotId,
      public final jointCount:Int,
      controlModes:ReadonlyArray<JointTargetMode>,
      public final execution:ExecutionCapabilities,
      public final timing:TimingCapabilities,
      ?streams:ReadonlyArray<String>) {
    if (jointCount < 0
      || controlModes == null || execution == null || timing == null) {
      throw "Invalid robot capabilities";
    }
    modes = controlModes.copy();
    streamKinds = streams?.copy() ?? [];
  }
  public function accepts(mode:JointTargetMode):Bool {
    for (candidate in modes) {
      if (candidate == mode) return true;
    }
    return false;
  }
}
