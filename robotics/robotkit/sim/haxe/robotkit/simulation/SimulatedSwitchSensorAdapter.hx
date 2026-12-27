package robotkit.simulation;

import robotkit.core.ImmutableFloatArray;
import robotkit.model.SwitchReading;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.SwitchDriveBinding;
import std.Int64;

/** Publish mechanical switch observations after each simulation tick.
 * The reader supplies actual joint coordinates, including any simulated slip. */
class SimulatedSwitchSensorAdapter implements SimulationStepObserver {
  final runtime:RobotRuntime;
  final readPositionsInto:(Array<Float>) -> Void;
  final positions:Array<Float>;
  final counters:Array<Float>;
  final values:Array<Float> = [0.0, 0.0, 0.0, 0.0];
  final readings:Array<SwitchReading> = [];
  final joints:Array<Int> = [];
  final drives:Array<SwitchDriveBinding> = [];
  final capturedCounters:Array<Null<Float>> = [];
  final capturedEdges:Array<Int> = [];
  final cachedValues:Array<Null<ImmutableFloatArray>> = [];
  final cachedActive:Array<Float> = [];
  final cachedHasEdge:Array<Float> = [];
  final cachedEdge:Array<Float> = [];
  final cachedCount:Array<Float> = [];
  final jointCount:Int;
  var sequence:Int64 = Int64.ofInt(0);

  public function new(blueprint:RobotRuntimeBlueprint, runtime:RobotRuntime, readPositionsInto:(Array<Float>) -> Void) {
    if (blueprint == null || blueprint.identity == null || runtime == null || readPositionsInto
      == null) {
      throw "Switch sensor adapter needs a model, runtime, actual-position reader and clock";
    }
    this.runtime = runtime;
    this.readPositionsInto = readPositionsInto;
    jointCount = blueprint.jointCount;
    positions = [for (_ in 0...jointCount) 0.0];
    counters = [for (_ in 0...jointCount) 0.0];
    var indices = bindingIndices(blueprint);
    for (index in indices) joints.push(index);
    for (contact in blueprint.switches) {
      readings.push(new SwitchReading(contact));
      drives.push(SwitchDriveBinding.resolve(blueprint, contact));
      capturedCounters.push(null);
      capturedEdges.push(0);
      cachedValues.push(null);
      cachedActive.push(-1.0);
      cachedHasEdge.push(-1.0);
      cachedEdge.push(0.0);
      cachedCount.push(-1.0);
    }
  }

  /** Validate before creating a native robot, so bad mounts cannot leave a partial addition. */
  public static function bindingIndices(blueprint:RobotRuntimeBlueprint):Array<Int> {
    if (blueprint == null || blueprint.identity == null) throw "Switches require a semantic runtime identity";
    var indices:Array<Int> = [], ids = new Map<String, Bool>();
    for (contact in blueprint.switches) {
      if (contact == null || ids.exists(contact.id)) throw "Switch layout has a null or duplicate switch";
      ids.set(contact.id, true);
      var index = -1;
      for (i in 0...blueprint.jointCount) {
        if (blueprint.identity.jointId(i) == contact.joint) index = i;
      }
      if (index < 0) throw 'Switch ${contact.id} has no monitored joint';
      var mounted = false;
      for (sensor in blueprint.sensors) {
        if (sensor.id == contact.id
          && sensor.kind == "trip_switch" && sensor.frameId == contact.frameId) {
          mounted = true;
        }
      }
      if (!mounted) throw 'Switch ${contact.id} has no matching external sensor mount';
      indices.push(SwitchDriveBinding.resolve(blueprint, contact).joint);
    }
    return indices;
  }

  /** Reset mechanical history and deterministic repeatability after a robot power cycle.
   * Publication sequence stays monotonic for existing sensor stream consumers. */
  public function reset():Void {
    for (i in 0...readings.length) {
      readings[i] = new SwitchReading(readings[i].source);
      capturedCounters[i] = null;
      capturedEdges[i] = 0;
      cachedValues[i] = null;
      cachedActive[i] = -1.0;
      cachedHasEdge[i] = -1.0;
      cachedEdge[i] = 0.0;
      cachedCount[i] = -1.0;
    }
  }

  public function reading(id:String):SwitchReading {
    for (value in readings) {
      if (value.source.id == id) return value;
    }
    throw 'Unknown simulated switch "$id"';
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    readPositionsInto(positions);
    // Use the joint sample's source time, avoiding rounding differences between
    // the session's floating-point clock and the observer's integer tick clock.
    var sourceTime = runtime.copyJointObservationInto(counters);
    var clockId = runtime.endpoint.sourceClockId();
    sequence = Int64.add(sequence, Int64.ofInt(1));
    for (i in 0...readings.length) {
      var value = readings[i];
      var active = value.sample(drives[i].position(positions[joints[i]]));
      var physicalEdge = value.closingEdgePosition;
      var joint = joints[i];
      // Capture once at the closing edge. Subsequent load deflection must not move a captured motor counter.
      if (physicalEdge != null && value.closingEdges != capturedEdges[i]) {
        capturedCounters[i] = physicalEdge
          + drives[i].position(counters[joint] - runtime.referenceOffset(joint)) - drives[i].position(positions[joint]);
        capturedEdges[i] = value.closingEdges;
      }
      var edge = capturedCounters[i];
      var v0 = active ? 1.0 : 0.0;
      var v1 = edge == null ? 0.0 : 1.0;
      var v2 = edge ?? 0.0;
      var v3:Float = value.closingEdges;
      values[0] = v0;
      values[1] = v1;
      values[2] = v2;
      values[3] = v3;
      var owned = cachedValues[i];
      if (owned == null || cachedActive[i] != v0 || cachedHasEdge[i] != v1 || cachedEdge[i] != v2
        || cachedCount[i] != v3) {
        if (!Math.isFinite(v0) || !Math.isFinite(v1) || !Math.isFinite(v2) || !Math.isFinite(v3))
          throw 'Sensor "${value.source.id}" publication has a non-finite value';
        owned = new ImmutableFloatArray([v0, v1, v2, v3], false);
        cachedValues[i] = owned;
        cachedActive[i] = v0;
        cachedHasEdge[i] = v1;
        cachedEdge[i] = v2;
        cachedCount[i] = v3;
      }
      runtime.publishSensorFrameImmutable(value.source.id, values, owned, sequence, sourceTime, clockId, null);
    }
  }
}
