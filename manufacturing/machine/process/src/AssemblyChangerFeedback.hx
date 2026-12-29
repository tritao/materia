package materia.machine.process;

import materia.machine.process.AssemblyToolRuntimes.AssemblyToolRuntime;
import materia.motion.event.EventValue;
import materia.process.session.CellSignals.CellSignalInputOverride;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.robot.core.SensorFrame;
import materia.robot.runtime.RobotRuntime;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationStepObserver;
import materia.robot.time.SourceClock;
import materia.robot.tool.ClockedChangerLock;
import std.Int64;

/** A commissioned interface owns a concrete joint; feedback verifies that joint in the physics snapshot. */
class AssemblyChangerFeedback implements SimulationStepObserver {
  public private(set) var lock:ClockedChangerLock;
  final tools:Array<AssemblyToolRuntime>;
  final clock = SourceClock("cell.changer.physics");
  var frames:Array<SensorFrame> = [];
  var sequence:Int64 = Int64.ofInt(0);
  var acquiredStep:Null<Int64>;
  var acquiredTime:Null<Int64>;
  var fault:Null<String>;

  public function new(public final program:SceneArtifactMission,
      final runtime:RobotRuntime,
      final simulation:Simulation,
      tools:Array<AssemblyToolRuntime>,
      final simulationTime:() -> Float) {
    this.tools = tools.copy();
    lock = makeLock();
    sample();
    lock.observation();
  }

  function makeLock():ClockedChangerLock {
    final changer = program.toolChanger;
    if (changer == null) throw "Changer feedback has no commissioned interface";
    final lockOutput = changer.lockOutput;
    final identities = Map<Int, String>();
    for (tool in changer.tools) identities.set(tool.identityCode, tool.id);
    return ClockedChangerLock(changer.lockedInput,
      changer.identityInputs,
      identities,
      Int64.fromFloat(changer.maximumObservationAgeSeconds * 1e9),
      () -> {
        final currentFault = fault;
        if (currentFault != null) throw currentFault;
        return {sourceClockId: clock.id(), sourceTimestampNs: now(), frames: frames.copy()};
      },
        (on, _) -> runtime.writeDigitalOutput(lockOutput, on));
  }

  function now():Int64 return Int64.fromFloat(simulationTime() * 1e9);

  public function ownsInput(name:String):Bool {
    final changer = program.toolChanger;
    return changer != null && (name == changer.lockedInput || changer.identityInputs.contains(name));
  }

  public function input(name:String):Null<CellSignalInputOverride> {
    if (!ownsInput(name)) return null;
    try {
      lock.observation();
      for (frame in frames) {
        if (frame.sensorId == name) return {value: EventValue.Digital(frame.values.get(0) == 1.0)};
      }
    } catch (_:Exception) {
      // A missing or stale acquisition remains unavailable rather than becoming a false input.
    }
    return {value: null};
  }

  public function afterSimulationStep(_:Int64):Void sample();

  public function reset():Void {
    clock.beginEpoch();
    acquiredStep = null;
    acquiredTime = null;
    frames = [];
    fault = null;
    lock = makeLock();
    sample();
  }

  function sample():Void {
    try {
      final changer = program.toolChanger;
      if (changer == null) throw "Changer feedback lost its commissioned interface";
      var code = 0;
      var count = 0;
      var step:Null<Int64> = null;
      var stamp:Null<Int64> = null;
      for (entry in tools) {
        final observed = simulation.observeRobotMount(entry.robotIndex);
        final time = Int64.fromFloat(observed.simulationTime * 1e9);
        if (step != null && stamp != null && (Int64.compare(step, observed.stepIndex) != 0
          || Int64.compare(stamp, time) != 0)) {
          throw "Changer tool observations do not share one physics acquisition";
        }
        step = observed.stepIndex;
        stamp = time;
        if (observed.mounted) {
          // Remembering a request or a role is insufficient: this exact joint must still exist.
          final expectedMount = entry.mount;
          if (expectedMount == null || observed.joint != expectedMount)
            throw 'Changer tool "${entry.tool.id}" has an uncommissioned physical attachment';
          if (entry.atMaster) {
            count++;
            code = entry.tool.identityCode;
          }
        }
      }
      if (count > 1) throw "Changer has conflicting physical tool identities at its master";
      if (step == null || stamp == null) throw "Changer has no physics acquisition";
      final previousStep = acquiredStep;
      final previousTime = acquiredTime;
      if (previousStep != null && previousTime != null && Int64.compare(step, previousStep) == 0
        && Int64.compare(stamp, previousTime) == 0) {
        return;
      }
      final on = switch runtime.channelValue(changer.lockOutput) {
        case Digital(value): value;
        case _: throw "Changer lock command is not digital";
      };
      clock.observe(stamp);
      sequence = Int64.add(sequence, Int64.ofInt(1));
      final values = [count == 1 && on];
      for (bit in 0...changer.identityInputs.length) values.push((code & (1 << bit)) != 0);
      final names = [changer.lockedInput].concat(changer.identityInputs);
      final next:Array<SensorFrame> = [];
      for (index in 0...names.length) {
        next.push(runtime.publishSensorFrameAndGet(names[index],
          [values[index] ? 1.0 : 0.0],
          sequence,
          stamp,
          clock.id()));
      }
      frames = next;
      acquiredStep = step;
      acquiredTime = stamp;
      fault = null;
    } catch (error:Exception) {
      frames = [];
      fault = '$error';
    }
  }
}
