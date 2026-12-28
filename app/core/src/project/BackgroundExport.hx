package app.core.project;

import haxeon.platform.event.EventPump;
import haxeon.ui.host.EventPumpScheduler;
import std.Observable;
import std.async.Future;
import std.async.Scheduler;

/** One export at a time on a worker thread, with what to show while it runs. */
class BackgroundExport implements Observable {
  /**
   * What to show while a file is exported, such as "Exporting PDF…", and "" otherwise. Only the UI thread writes it, so a
   * build can read it without a lock.
   */
  public private(set) var label = "";

  /** Whether an export is running, whichever panel or command started it. */
  public var running:Bool {
    get return label != "";
  }

  public function new() {}

  /**
   * Runs `work` on a worker thread and then `done` on `scheduler`; an `EventPumpScheduler` wakes an idle editor for it.
   * Edits happen at any time, so `work` takes only values that no edit changes. What it throws becomes its error.
   * Callers check `running` first, since a second export is refused.
   */
  public function runOn(scheduler:Scheduler, label:String, escaping work:() -> Result<Void, String>,
      escaping done:(Result<Void, String>) -> Void):Void {
    if (running) {
      done(Err("Another export is still running"));
      return;
    }
    this.label = label;
    _ = Future.offThread(_ -> work(), scheduler, null, "export").onComplete(outcome -> {
      this.label = "";
      done(switch outcome {
        case Success(Ok(result)): result;
        case Success(Err(error)): Err(error.message);
        case Failed(error): Err(error.message);
        case Cancelled | Stopped: Err("Export cancelled");
      });
    });
  }

  /** Runs `work` on a worker thread and delivers `done` on the thread that polls `events`. */
  public function run(events:EventPump, label:String, escaping work:() -> Result<Void, String>,
      escaping done:(Result<Void, String>) -> Void):Void
    runOn(EventPumpScheduler(events), label, work, done);

  /** Reports a written file. `changed` says that its source was edited after the export started. */
  public static function saved(path:String, changed:Bool):String
    return "Saved " + path + (changed ? ". It does not have your later changes." : "");
}
