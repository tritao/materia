package machinekit.assembly;

import cadkit.Shape;
import cadkit.modeling.Part;
import machinekit.assembly.PosedParts.PartBox;

typedef InterferenceSolid = {
  /** Occurrence ID, unique in the check. */
  var id:String;
  /** The occurrence's solid in world millimetres. It stays the caller's: the check works on a clone. */
  var borrow:Void->Shape;
}

typedef InterferencePair = {
  var a:String;
  var b:String;
  /** Measured common volume, mm³. */
  var volume:Float;
  /** Volume the pair may share, mm³. Infinite for engagements such as a threaded screw. */
  var allowance:Float;
}

typedef UncheckedPair = {
  var a:String;
  var b:String;
  var reason:String;
}

typedef MissingSolid = {
  var id:String;
  var reason:String;
}

class InterferenceReport {
  /** Pairs sharing more than their allowance. */
  public final interfering:Array<InterferencePair> = [];
  /** Pairs sharing more than the tolerance that their allowance covers. */
  public final allowed:Array<InterferencePair> = [];
  /** Pairs without an answer. Any entry means the check is incomplete. */
  public final unchecked:Array<UncheckedPair> = [];
  /** Occurrences with no usable solid. */
  public final missing:Array<MissingSolid> = [];
  /** Pairs with a measured answer, including clear ones. */
  public var checkedPairs:Int = 0;

  public function new() {}

  public function complete():Bool return unchecked.length == 0 && missing.length == 0;

  /** Only a complete check without interference is clear. */
  public function clear():Bool return complete() && interfering.length == 0;
}

/**
 * Static interference between solids at their current poses. It is advisory and measures volume only: touching parts
 * are clear, and motion between poses is not considered.
 */
class InterferenceCheck {
  /** Shared volume (mm³) treated as numerical noise for any pair. */
  public static inline final VOLUME_TOLERANCE:Float = AssemblyIntegrity.OVERLAP_LIMIT;

  /**
   * Each unordered pair of `solids` once. `allowance` answers the declared volume for a pair, or null. `commonVolume`
   * replaces the boolean, for tests.
   */
  public static function run(solids:Array<InterferenceSolid>, ?allowance:(String, String) -> Null<Float>,
      ?commonVolume:(Part, PartBox, Part, PartBox) -> Float):InterferenceReport {
    final report = new InterferenceReport();
    final measure = commonVolume ?? PosedParts.commonVolume;
    final parts:Array<Null<Part>> = [];
    final boxes:Array<Null<PartBox>> = [];
    function release():Void for (part in parts) if (part != null) part.close();
    defer release();
    for (solid in solids) {
      var part:Null<Part> = null;
      var box:Null<PartBox> = null;
      try {
        // A Part owns and closes its shape, so it wraps a clone. Its constructor closes a shape it rejects.
        final made = new Part(solid.borrow().cloneShape());
        part = made;
        if (made.isEmpty()) throw new Exception("empty geometry");
        box = PosedParts.boxOf(made);
      } catch (error:Exception) {
        if (part != null) part.close();
        part = null;
        report.missing.push({id: solid.id, reason: error.message});
      }
      parts.push(part);
      boxes.push(box);
    }
    for (i in 0...solids.length) for (j in i + 1...solids.length) {
      final a = solids[i].id, b = solids[j].id;
      final first = parts[i], second = parts[j], firstBox = boxes[i], secondBox = boxes[j];
      if (first == null || second == null || firstBox == null || secondBox == null) {
        report.unchecked.push({a: a, b: b, reason: "missing geometry"});
        continue;
      }
      try {
        final volume = measure(first, firstBox, second, secondBox);
        if (!Math.isFinite(volume) || volume < -VOLUME_TOLERANCE) throw new Exception("invalid volume " + volume);
        if (volume <= VOLUME_TOLERANCE) {
          report.checkedPairs++;
          continue;
        }
        final declared = allowance == null ? null : allowance(a, b);
        if (declared != null && (Math.isNaN(declared) || declared < 0))
          throw new Exception("Invalid engagement allowance");
        final limit = declared == null ? VOLUME_TOLERANCE : Math.max(declared, VOLUME_TOLERANCE);
        final pair = {a: a, b: b, volume: volume, allowance: limit};
        if (volume > limit) report.interfering.push(pair);
        else report.allowed.push(pair);
        report.checkedPairs++;
      } catch (error:Exception) {
        report.unchecked.push({a: a, b: b, reason: error.message});
      }
    }
    return report;
  }
}
