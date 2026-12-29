package materia.robot.time;

import std.Int64;
private class ClockRoute {

  public function new(public final clockId:String, public final valueNs:Int64, public final errorBoundNs:Int64,
      public final visited:Array<String>) {}
}

/** Explicit directed mappings; no inverse edge or clock relationship is inferred. */
class ClockMappings {
  final mappings:Array<ClockMapping> = [];

  public function new() {}

  /** Replaces an older mapping for the same directed clock pair. */
  public function add(mapping:ClockMapping):Void {
    if (mapping == null) throw "Clock mapping is required";
    for (index in 0...mappings.length) {
      if (mappings[index].fromClockId == mapping.fromClockId
        && mappings[index].toClockId == mapping.toClockId) {
        mappings[index] = mapping;
        return;
      }
    }
    mappings.push(mapping);
  }

  /** Chooses the valid path with the lowest sum of error bounds.
   * Equal-bound paths differing by more than one nanosecond are ambiguous. */
  public function map(timestampNs:Int64, fromClockId:String, toClockId:String):Null<MappedTimestamp> {
    if (fromClockId == null
      || fromClockId == "" || toClockId == null || toClockId == "") {
      throw "Clock IDs are required";
    }
    if (fromClockId == toClockId) return MappedTimestamp(timestampNs, Int64.ofInt(0));
    final pending:Array<ClockRoute> = [ClockRoute(fromClockId, timestampNs, Int64.ofInt(0), [fromClockId])];
    var best:Null<MappedTimestamp> = null;
    var ambiguous = false;
    while (pending.length > 0) {
      final route = pending.pop();
      if (route == null) break;
      for (mapping in mappings) {
        if (mapping.fromClockId != route.clockId || route.visited.contains(mapping.toClockId)) continue;
        final mapped = mapping.map(route.valueNs);
        if (mapped == null) continue;
        final bound = ClockMapping.checkedAdd(route.errorBoundNs, mapped.errorBoundNs);
        if (bound == null) continue;
        if (best != null && Int64.compare(bound, best.errorBoundNs) > 0) continue;
        if (mapping.toClockId == toClockId) {
          if (best == null || Int64.compare(bound, best.errorBoundNs) < 0) {
            best = MappedTimestamp(mapped.valueNs, bound);
            ambiguous = false;
          } else {
            final difference = ClockMapping.checkedSubtract(mapped.valueNs, best.valueNs);
            if (difference == null || Int64.compare(difference, Int64.ofInt(1)) > 0 || Int64.compare(difference,
              Int64.ofInt(-1)) < 0) {
              ambiguous = true;
            }
          }
        } else {
          final visited = route.visited.copy();
          visited.push(mapping.toClockId);
          pending.push(ClockRoute(mapping.toClockId, mapped.valueNs, bound, visited));
        }
      }
    }
    return ambiguous ? null : best;
  }
}
