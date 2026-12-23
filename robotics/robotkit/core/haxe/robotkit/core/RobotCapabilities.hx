package robotkit.core;

import std.collections.ReadonlyArray;


/** Immutable transport-independent capabilities with bounded execution contracts. */
class RobotCapabilities {
  public final id:RobotId;
  public final jointCount:Int;
  final modes:Array<JointTargetMode>;
  final streamKinds:Array<String>;
  public var controlModes(get, never):ReadonlyArray<JointTargetMode>;
  public final execution:ExecutionCapabilities;
  public final timing:TimingCapabilities;
  public var streams(get, never):ReadonlyArray<String>;
  public function new(id:RobotId,
      jointCount:Int,
      controlModes:ReadonlyArray<JointTargetMode>,
      execution:ExecutionCapabilities,
      timing:TimingCapabilities,
      ?streams:ReadonlyArray<String>) {
    if (jointCount < 0
      || controlModes == null || execution == null || timing == null) throw "Invalid robot capabilities";
    this.id = id;
    this.jointCount = jointCount;
    modes = controlModes.copy();
    streamKinds = streams == null ? [] : streams.copy();
    this.execution = execution;
    this.timing = timing;
  }
  function get_controlModes():ReadonlyArray<JointTargetMode> return modes;
  function get_streams():ReadonlyArray<String> return streamKinds;
  public function accepts(mode:JointTargetMode):Bool {
    for (candidate in modes) if (candidate == mode) return true;
    return false;
  }
}
