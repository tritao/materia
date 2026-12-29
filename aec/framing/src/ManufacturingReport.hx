package materia.framing;

import materia.framing.ManufacturingAudit.PartFamily;
import std.text.StringBuilder;

/** Markdown summary for supplier review. Trial geometry is never selected for production. */
class ManufacturingReport {
  static function rounded(value:Float):Float return value.roundTo(3);

  public static function read(frame:ResolvedFraming, window:Float = 15):String {
    final audit = ManufacturingAudit.resolve(frame, window);
    final checks = ConnectionAudit(frame);
    final out = StringBuilder();
    final profiles:Map<String, Array<PartFamily>> = [];
    var singles = 0;
    var longParts = 0;
    var maxLength = 0.0;
    for (f in audit.families) {
      final profile = f.parts[0].entry.member.profile;
      final rows = profiles.get(profile) ?? [];
      rows.push(f);
      profiles.set(profile, rows);
      if (f.parts.length == 1) singles++;
      if (f.length > 6000) longParts += f.parts.length;
      maxLength = Math.max(maxLength, f.length);
    }
    final names = [for (name in profiles.keys()) name];
    names.sort((a, b) -> std.Comparison.compare(a, b));
    final blankCount = [for (k in audit.blanks.keys()) k].length;
    out.append('# Manufacturing review · ${frame.building.label}\n\n');
    out.append('**${audit.members} members · $blankCount blank sizes · ${audit.families.length} part families · ${rounded(audit.kg)} kg nominal stock**\n\n');
    out.append('${audit.members-singles} pieces belong to repeated families. $singles pieces are unique. '
      + '$longParts pieces exceed 6 m. Longest cut $maxLength mm. Confirm feed and transport limits.\n\n');
    out.append(SteelReconciliation.section(audit));
    final hostKg:Map<String, Float> = [];
    for (f in audit.families) {
      for (p in f.parts) {
        final key = p.storey + "/" + p.host;
        hostKg.set(key, (hostKg.get(key) ?? 0.0) + p.entry.member.length * f.kgPerMetre / 1000);
      }
    }
    final hosts = frame.hosts();
    out.append('## Host assemblies\n\n| Level | Host | Type | Members | Fasteners | Steel kg |\n|---|---|---|---:|---:|---:|\n');
    for (host in hosts) {
      final kg = hostKg.get(host.level + "/" + host.id) ?? 0.0;
      out.append('| ${host.level} | ${host.id} | ${host.kind()} | ${host.schedule.length} | ${host.fastenerCount()} | ${rounded(kg)} |\n');
    }
    for (host in frame.roofs()) {
      if (host.source is GeneralRoofHost(rf)) {
        var bevelCuts = 0;
        for (m in rf.members) {
          if (m.startCut.kind != Square || m.endCut.kind != Square) bevelCuts++;
        }
        out.append('\n- **${rf.id}** (${rf.roof.spec.label}) · ${rf.topology.faces.length} faces, '
          + '${rf.topology.sharedEdges().length} shared roof edges, ${rf.dormers.length} dormers, '
          + '${rf.penetrations.length} penetrations, $bevelCuts non-square end-cut members, '
          + '${rf.connections.length} verified roof connections.\n');
      }
    }
    out.append('\n## Stock and repetition\n\n| Stock | Pieces | Blanks | Families | Singletons | kg | Operations |\n|---|---:|---:|---:|---:|---:|---:|\n');
    for (name in names) {
      final rows = profiles.get(name) ?? [];
      final sizes:Map<String, Bool> = [];
      var count = 0;
      var one = 0;
      var mass = 0.0;
      var ops = 0;
      for (f in rows) {
        sizes.set(f.blank, true);
        count += f.parts.length;
        if (f.parts.length == 1) one++;
        mass += f.length * f.parts.length * f.kgPerMetre / 1000;
        ops += f.tools.length * f.parts.length;
      }
      final n = [for (k in sizes.keys()) k].length;
      out.append('| $name | $count | $n | ${rows.length} | $one | ${rounded(mass)} | $ops |\n');
    }
    out.append('\n## Tooling review · ${audit.operations} operations\n\n| Operation | Occurrences |\n|---|---:|\n');
    final types = [for (key in audit.tools.keys()) key];
    types.sort((a, b) -> std.Comparison.compare(a, b));
    for (key in types) out.append('| $key | ${audit.tools.get(key)} |\n');
    out.append('\n## Standardisation review · $window mm search window\n\n'
      + 'These are independent design comparisons. Check supports, mating parts and clearances before any change. '
      + 'Stock changes cover only the affected pieces. No savings are booked.\n\n');
    if (audit.options.length == 0) out.append('No matching alternatives.\n');
    for (o in audit.options) {
      final source = o.source.parts[0];
      final target = o.target.parts[0];
      out.append('- **${o.source.id} → ${o.target.id}** · ${o.source.parts.length} × ${source.entry.member.profile}, '
        + '${source.host}/${source.entry.member.component.id} → ${target.host}/${target.entry.member.component.id}. '
        + 'Cut ${rounded(o.source.length)} → ${rounded(o.target.length)} mm, maximum station shift ${rounded(o.shift)} mm, '
        + 'stock change ${rounded(o.stockChangeKg())} kg.\n');
    }
    out.append('\n## Connection checks\n\nOriginal frame · ${checks.verifiedPins} verified pins, ${checks.errors} errors, ${checks.reviews} reviews.\n');
    if (frame.cassettes.exists(unit -> unit.bearings.length > 0)) {
      final trial = ResolvedFraming(frame.building, true);
      final comparison = ManufacturingAudit.resolve(trial, window);
      final other = ConnectionAudit(trial);
      out.append('\nCentred eave foot trial · ${comparison.members} pieces, ${comparison.families.length} families, '
        + '${comparison.operations} operations, ${rounded(comparison.kg)} kg, ${other.verifiedPins} verified pins, '
        + '${other.errors} errors, ${other.reviews} reviews.\n\n');
      for (unit in frame.cassettes) {
        final next = trial.cassettes.find(c -> c.id == unit.id) ?? throw Exception("Missing trial cassette");
        for (seat in unit.bearings) {
          final after = next.bearings.find(s -> s.wall.id == seat.wall.id)
            ?? throw Exception("Missing trial bearing");
          for (i in 0...seat.stations.length) {
            final movement = after.stations[i] - seat.stations[i];
            if (Math.abs(movement) > 1e-6) {
              final id = unit.schedule[seat.bays[i].slot].member.component.id;
              out.append('- ${unit.id}/$id · move ${rounded(movement)} mm along cassette X.\n');
            }
          }
        }
      }
    }
    out.append('\nReview only. Matching schedules do not establish structural capacity, supplier tooling compatibility or assembly approval.\n');
    return out.toString();
  }
}
