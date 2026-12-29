package materia.motion.trajectory;

import TrajectoryCore;
#if (target.threaded && !eval)
import std.thread.Mutex;
#end

/**
 * One shared native output buffer for trajectory and plan evaluations.
 *
 * A `mk_trajectory_state` is 2 KB because its arrays are sized for `MK_MAX_JOINTS`, however many joints a
 * robot has. Allocating and zeroing one per evaluation dominated a simulation tick, so evaluations borrow
 * this buffer instead: `acquire`, make the native call, `copyOut`, and always `release`. The native call
 * sets `joint_count` and writes only that many entries, and `copyOut` reads no more than that, so stale
 * entries beyond it are never observed.
 */
class TrajectoryStateBuffer {
  @:processWide("shared native output buffer, guarded by its mutex from acquire to release")
  static final shared = SharedTrajectoryState();

  /** Locks the shared buffer. Every `acquire` needs exactly one `release`, including when the call throws. */
  public static function acquire():mk_trajectory_state {
    #if (target.threaded && !eval)
    shared.mutex.acquire();
    #end
    shared.state.set_struct_size(mk_trajectory_state.byteSize());
    return shared.state;
  }

  public static function release():Void {
    #if (target.threaded && !eval)
    shared.mutex.release();
    #end
  }

  /** Copies only positions. Call between `acquire` and `release`. */
  public static function copyPositions():Array<Float> {
    final positions:Array<Float> = [];
    copyPositionsInto(positions);
    return positions;
  }

  /** Overwrites a caller-owned array. Call between `acquire` and `release`. */
  public static function copyPositionsInto(positions:Array<Float>):Void {
    positions.resize(shared.state.get_joint_count());
    for (joint in 0...positions.length) positions[joint] = shared.state.get_position(joint);
  }

  /** Copies the joint values the last native call wrote. Call between `acquire` and `release`. */
  public static function copyOut():TrajectoryState {
    final count = shared.state.get_joint_count();
    final positions:Array<Float> = [];
    final velocities:Array<Float> = [];
    final accelerations:Array<Float> = [];
    final jerks:Array<Float> = [];
    positions.resize(count);
    velocities.resize(count);
    accelerations.resize(count);
    jerks.resize(count);
    for (joint in 0...count) {
      positions[joint] = shared.state.get_position(joint);
      velocities[joint] = shared.state.get_velocity(joint);
      accelerations[joint] = shared.state.get_acceleration(joint);
      jerks[joint] = shared.state.get_jerk(joint);
    }
    return TrajectoryState(positions, velocities, accelerations, jerks);
  }
}

private class SharedTrajectoryState {
  public final state = new mk_trajectory_state();
  #if (target.threaded && !eval)
  public final mutex = Mutex();
  #end

  public function new() state.set_struct_size(mk_trajectory_state.byteSize());
}
