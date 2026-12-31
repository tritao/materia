package materia.sim.runtime;

import materia.sim.runtime.SessionBuild.SessionEntry;
import materia.sim.runtime.SessionSlot.SessionClearPhase;
import materia.sim.runtime.SessionSlot.SessionReplacePhase;

/** A point in a session's lifecycle at which some of its members are retired. */
enum SessionRetirementPoint {
  ReplaceBeforeWorld;
  ReplaceAfterInstall;
  ReplaceAfterVisuals;
  ClearBeforeParticipants;
  ClearAfterParticipants;
  BuildFailed;
}

/** Retires a session's members as their slots declare. */
class SessionRetirement {
  /** Disposes the members of `entries` whose slot names `point`, in that point's order. */
  public static function retire(entries:Array<SessionEntry>, point:SessionRetirementPoint,
      ?releases:Array<() -> Void>):Void {
    for (entry in due(entries, point)) entry.member.dispose(releases);
  }

  static function due(entries:Array<SessionEntry>, point:SessionRetirementPoint):Array<SessionEntry> {
    final indexed:Array<{entry:SessionEntry, rank:Int, index:Int}> = [];
    for (index in 0...entries.length) {
      final slot = entries[index].slot;
      final applies = switch point {
        case ReplaceBeforeWorld: slot.replacePhase == SessionReplacePhase.BeforeWorld;
        case ReplaceAfterInstall: slot.replacePhase == SessionReplacePhase.AfterInstall;
        case ReplaceAfterVisuals: slot.replacePhase == SessionReplacePhase.AfterVisuals;
        case ClearBeforeParticipants: slot.clearPhase == SessionClearPhase.BeforeParticipants;
        case ClearAfterParticipants: slot.clearPhase == SessionClearPhase.AfterParticipants;
        case BuildFailed: slot.retireOnFailedBuild;
      }
      if (!applies) continue;
      final rank = switch point {
        case ClearBeforeParticipants | ClearAfterParticipants: slot.clearOrder;
        case _: slot.order;
      }
      indexed.push({entry: entries[index], rank: rank, index: index});
    }
    indexed.sort((a, b) -> a.rank != b.rank ? a.rank - b.rank : a.index - b.index);
    return [for (item in indexed) item.entry];
  }
}
