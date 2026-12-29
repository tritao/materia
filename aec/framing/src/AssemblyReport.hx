package materia.framing;

import std.text.StringBuilder;

class AssemblyReport {
  static function rounded(value:Float):Float return value.roundTo(2);
  static function escape(value:String):String return value.replace("&", "&amp;").replace("<", "&lt;").replace(">",
    "&gt;");

  public static function read(plan:AssemblyPlan):String {
    final out = StringBuilder();
    final prod = plan.production;
    final checks = plan.checks;
    final limit = plan.limits;
    out.append('# Assembly review · ${plan.label} · ${limit.revision}\n\n');
    out.append('**${prod.audit.members} pieces · ${plan.kits.length} kits · ${rounded(prod.audit.kg)} kg nominal steel**\n\n');
    out.append('Packing targets are ${limit.mass} kg, ${limit.count} pieces and ${limit.span} mm per kit. '
      + '${plan.special} pieces need individual handling review. Mass excludes packaging, fixings, boards and finishes.\n\n');
    out.append(SteelReconciliation.section(prod.audit));
    out.append('## Release checks\n\n');
    out.append('- Reconcile the supplier cut list and drawing revision before labelling. Stock holds ${prod.stockHolds}. Delivery holds ${prod.held.length}.\n');
    out.append('- Connection audit · ${checks.verifiedPins} verified pins, ${checks.errors} errors, ${checks.reviews} review items. Resolve all findings before release.\n');
    out.append('- Confirm support and anchor locations, lifting, temporary stability and the erection sequence with the responsible engineer.\n\n');
    out.append('## Proposed staging sequence\n\nGroup by level and stage. Rows in a stage share a preparation queue. '
      + 'Support IDs identify interfaces to check. A missing reference needs review. This order does not authorise erection.\n\n');
    final stages:Array<String> = [];
    for (h in plan.hosts) {
      if (h.kits.length > 0) {
        final key = h.level + " / " + h.stage;
        if (stages.contains(key)) continue;
        stages.push(key);
        final gate = switch h.stage {
          case "Base": "Confirm foundation and bearing survey records.";
          case "Exterior": "Review base fixings, corner connections and temporary bracing.";
          case "Interior": "Review wall junctions and reconcile openings with the service register.";
          case "Horizontal": "Confirm supporting walls, beams and hanger or bearing details.";
          default: "Review eave supports, uplift ties, ridge interfaces and the approved lifting plan.";
        };
        out.append('${stages.length}. **$key** · $gate\n');
      }
    }
    out.append('\n');
    out.append('| Level | Stage | Host | Assembly | Support references | Pieces | Kits | Steel kg | Longest mm |\n|---|---|---|---|---|---:|---|---:|---:|\n');
    for (h in plan.hosts) {
      if (h.kits.length > 0) {
        final range = h.kits[0].id + (h.kits.length > 1 ? "–" + h.kits[h.kits.length - 1].id : "");
        final refs = h.supports.length == 0 ? "Review" : h.supports.join(", ");
        out.append('| ${h.level} | ${h.stage} | ${h.id} | ${h.label} | $refs | ${h.pieces.length} | $range | ${rounded(h.kg)} | ${rounded(h.span)} |\n');
      }
    }
    out.append('\n## Kit checklist\n\nKeep each member with its host and panel. Check quantity, orientation and match marks before signing off a kit.\n\n');
    out.append('| Kit | Host | Panel | Dispatch | Handling | Pieces | Net kg | Span mm | Checked |\n|---|---|---|---|---|---:|---:|---:|---|\n');
    for (h in plan.hosts) {
      for (k in h.kits)
        out.append('| ${k.id} | ${h.id} | ${k.panel} | ${k.status()} | ${k.handling} | ${k.pieces.length} | ${rounded(k.kg)} | ${rounded(k.span)} | ☐ |\n');
    }
    return out.toString();
  }

  static function locator(plan:AssemblyPlan):String {
    final out = StringBuilder();
    for (level in plan.frame.building.storeys) {
      final walls = plan.frame.walls.filter(r -> r.storey.id == level.id).map(r -> r.wall);
      if (walls.length == 0) continue;
      var west = walls[0].left();
      var east = walls[0].right();
      var north = walls[0].top();
      var south = walls[0].bottom();
      for (w in walls) {
        west = Math.min(west, w.left());
        east = Math.max(east, w.right());
        north = Math.max(north, w.top());
        south = Math.min(south, w.bottom());
      }
      final scale = Math.min(484 / Math.max(1, east - west), 318 / Math.max(1, north - south));
      function x(v:Float):Float return rounded(265 + (v - (west + east) / 2) * scale);
      function y(v:Float):Float return rounded(180 - (v - (north + south) / 2) * scale);
      out.append('<section><svg viewBox="0 0 530 360" aria-label="Select a wall">');
      for (w in walls) {
        final cx = x((w.left() + w.right()) / 2);
        final cy = y((w.bottom() + w.top()) / 2);
        final id = escape(w.id).replace('"', "&quot;");
        out.append('<g data-host="$id" role="button" tabindex="0"><title>${escape(w.label)} · $id</title>'
          + '<rect x="${x(w.left())}" y="${y(w.top())}" width="${rounded((w.right()-w.left())*scale)}" height="${rounded((w.top()-w.bottom())*scale)}"/>'
          + '<rect rx="4" x="${cx-16}" y="${cy-10}" width="32" height="20"/><text x="$cx" y="${cy+4}">$id</text></g>');
      }
      out.append('</svg><aside><h2>${escape(level.label)} · wall locator</h2><p>Select a wall to filter the cards. Select it again to clear. The outlines show wall locations only.</p>');
      for (h in plan.hosts) {
        if (h.level == level.id && h.stage != "Exterior" && h.stage != "Interior")
          out.append('<button data-host="${escape(h.id).replace('"',"&quot;")}">${escape(h.label)} · ${h.kits.length} kits</button>');
      }
      out.append('<p>Check revision ${plan.limits.revision} before printing. Net steel weights exclude packing and hardware.</p></aside></section>');
    }
    return out.toString();
  }

  public static function labels(plan:AssemblyPlan):String {
    final out = StringBuilder();
    out.append(Embed.text("assembly-labels.html"));
    out.append('<h1>${escape(plan.label)}</h1><p>${plan.kits.length} kit cards · ${plan.production.audit.members} member labels · Review only</p>');
    out.append('<nav><select id="mode" aria-label="Label type"><option value="kits">Kit cards</option><option value="parts">Member labels</option></select>'
      + '<select id="host" aria-label="Host"><option value="">All hosts</option>');
    for (h in plan.hosts) out.append('<option>${escape(h.id)}</option>');
    out.append('</select><input id="kit" placeholder="Kit ID, e.g. K1" aria-label="Kit ID"><button onclick="print()">Print selection</button><output></output></nav></header>');
    out.append(locator(plan));
    for (mode in ["kits", "parts"]) {
      out.append('<main id="$mode">');
      for (h in plan.hosts) {
        for (k in h.kits) {
          final flag = k.stockHold || k.handling != "GROUP" || k.dispatch.startsWith("HOLD");
          final place = escape(h.id + (k.panel == "" ? "" : " · " + k.panel));
          final header = '<article class="' + (flag ? "flag" : "normal")
            + '"><small>${plan.limits.revision} · ${escape(h.stage)} · ${escape(h.level)} · <span>${escape(h.id)}</span></small>';
          if (mode == "kits") {
            out.append(header + '<b>${k.id}</b><strong>${escape(h.label)}</strong><div>$place</div>'
              + '<div>${k.pieces.length} pcs · ${rounded(k.kg)} kg net · ${rounded(k.span)} mm max</div>'
              + '<div>${k.status()} · ${k.handling}</div><footer>□ Received &nbsp; □ Checked &nbsp; · &nbsp; Review</footer></article>');
          } else {
            for (i in 0...k.pieces.length) {
              final p = k.pieces[i];
              final m = p.part.entry.member;
              final hand = m.flipped ? "FLIPPED" : "BASE";
              out.append(header + '<b>${k.id}</b><em>-${i+1} · ${escape(m.mark())}</em>'
                + '<div>${escape(m.component.id)}</div><div>${escape(m.profile)} · ${rounded(p.length)} mm cut · ${p.family.id}</div>'
                + '<footer>$hand · ${k.status()} · ${k.handling} · Review</footer></article>');
            }
          }
        }
      }
      out.append('</main>');
    }
    out.append('<script>refresh()</script></body></html>');
    return out.toString();
  }
}
