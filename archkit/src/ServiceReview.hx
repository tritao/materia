package archkit;

import archkit.ServiceLayout.ServiceSegment;

/** Route lengths in a validated containment tree. Each circuit uses a common
    segment once regardless of downstream device count. No conductor sizing. */
class ServiceReview {
  public final circuitMetres:Map<String, Float> = [];
  public var longest(default, null) = 0.0;
  public var shared(default, null) = 0.0;
  public var peak(default, null) = 0;
  final groups:Map<String, Array<String>> = [];
  final segments:Array<ServiceSegment>;

  public function new(routes:Array<ServiceSegment>) {
    segments = routes.filter(s -> s.system == "electrical");
    final parent:Map<String, ServiceSegment> = [];
    for (s in segments) parent.set(s.b.id, s);
    for (s in segments) if (s.b.circuit != "") {
      final circuit = s.b.circuit;
      var p = s.b, path = 0.0;
      var hops = 0;
      while (p.device != "board") {
        if (++hops > segments.length) throw new Exception("Cycle in electrical route");
        final edge = parent.get(p.id) ?? throw new Exception("Missing upstream containment");
        final users = groups.get(p.id) ?? [];
        final metres = edge.length() / 1000;
        if (!users.contains(circuit)) {
          users.push(circuit);
          groups.set(p.id, users);
          circuitMetres.set(circuit, (circuitMetres.get(circuit) ?? 0) + metres);
          if (users.length == 2) shared += metres;
          if (users.length > peak) peak = users.length;
        }
        path += metres;
        p = edge.a;
      }
      longest = Math.max(longest, path);
    }
  }

  public function csv():String {
    final rows = ["run,segment,start,end,diameter_mm,length_mm,circuit_count,circuits"];
    final text = QuantityExport.field;
    for (s in segments) {
      final users = groups.get(s.b.id) ?? [];
      users.sort((a, b) -> std.Comparison.compare(a, b));
      rows.push('${text(s.id)},${s.index},${text(s.a.id)},${text(s.b.id)},${s.diameter},${s.length()},${users.length},${text(users.join(" "))}');
    }
    return rows.join("\r\n") + "\r\n";
  }
}
