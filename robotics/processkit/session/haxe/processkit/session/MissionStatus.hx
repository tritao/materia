package processkit.session;

import processkit.session.MissionPlayer.MissionProgress;
import std.Observable;

/** What a mission shows its operator at one tick. Immutable, so the thread that ran the tick can hand it to the UI. */
class MissionStatus {
  public final progress:MissionProgress;
  /** Steps finished since the session started. */
  public final completed:Int;
  /** The axis being homed before the first step, and what its homing is doing. */
  public final startupAxis:Null<String>;
  public final startupPhase:Null<String>;
  /** The status line, short and in full. */
  public final label:String;
  public final detail:String;

  public function new(progress:MissionProgress,
      completed:Int,
      startupAxis:Null<String>,
      startupPhase:Null<String>,
      label:String,
      detail:String) {
    this.progress = progress;
    this.completed = completed;
    this.startupAxis = startupAxis;
    this.startupPhase = startupPhase;
    this.label = label;
    this.detail = detail;
  }

  /** The status of a mission still being built. */
  internal static function blank():MissionStatus return new MissionStatus({
    phase: "",
    stepIndex: 0,
    completedInLoop: 0,
    loop: 1,
    failure: null
  }, 0, null, null, "", "");
}

/**
 * The mission status views follow. Only the UI thread writes it, in `MissionPlayer.present`: the mission itself runs on
 * the playback thread, which may not write a field a view has read.
 */
class MissionPresentation implements Observable {
  public private(set) var status:MissionStatus;

  public function new(status:MissionStatus) this.status = status;

  internal function show(next:MissionStatus):Void if (status != next) status = next;
}
