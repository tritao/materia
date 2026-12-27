package trajectorykit.validation;

import std.Int64;
import std.collections.ReadonlyArray;

/** Explicit executor/modal allocation for isolated unresolved clock cells.
 * Physical V/A/J limits stay separate; sustained spans use pointwise jerk.
 */
class ClockStepAdmission {
  public final windowNs:Int64;
  public final resolutionNs:Int64;
  public final jointCount:Int;
  public final source:String;
  final rows:Array<Null<ClockStepCoordinate>>;

  public function new(windowNs:Int64, resolutionNs:Int64, coordinates:ReadonlyArray<Null<ClockStepCoordinate>>) {
    if (Int64.compare(windowNs, Int64.ofInt(0)) <= 0 || Int64.compare(resolutionNs,
      Int64.ofInt(0)) <= 0) {
      throw "Clock-step jerk admission needs positive clock intervals";
    }
    var remaining = windowNs, fits = false;
    for (_ in 0...4) {
      if (Int64.compare(remaining, resolutionNs) <= 0) {
        fits = true;
        break;
      }
      remaining = Int64.sub(remaining, resolutionNs);
    }
    if (!fits) throw "Clock-step jerk admission must fit at most four executor ticks";
    if (coordinates == null
      || coordinates.length == 0) {
      throw "Clock-step admission needs its indexed coordinate claims";
    }
    var descriptions:Array<String> = [], ids = new Map<String, Bool>();
    for (index in 0...coordinates.length) {
      var row = coordinates[index];
      if (row == null) continue;
      if (ids.exists(row.id)) throw "Clock-step coordinate identities must be unique";
      ids.set(row.id, true);
      descriptions.push('$index:${row.id} [${row.unit}/s2]: ${row.source}');
    }
    if (descriptions.length == 0) throw "Clock-step admission needs at least one sourced allocation";
    this.windowNs = windowNs;
    this.resolutionNs = resolutionNs;
    this.jointCount = coordinates.length;
    this.rows = coordinates.copy();
    this.source = descriptions.join("; ");
  }

  /** Null rows deliberately retain the ordinary strict certificate. */
  public function coordinate(joint:Int):Null<ClockStepCoordinate> {
    if (joint < 0 || joint >= jointCount) throw "Clock-step coordinate index out of range";
    return rows[joint];
  }

  /** Check the authored mapping before a named machine consumes indexed rows. */
  public function validateCoordinates(ids:Null<Array<String>>):Void {
    if (ids == null
      || ids.length != jointCount) {
      throw "Clock-step admission needs the machine's indexed joint identities";
    }
    for (joint in 0...jointCount) {
      var row = rows[joint];
      if (row != null
        && row.id != ids[joint]) {
        throw 'Clock-step coordinate ${row.id} does not match joint ${ids[joint]} at $joint';
      }
    }
  }

  public function coordinates():ReadonlyArray<Null<ClockStepCoordinate>> return rows;
}
