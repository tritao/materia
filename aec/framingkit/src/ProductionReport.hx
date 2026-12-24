package framingkit;

import std.text.StringBuilder;

/** Compare indicative procurement quantities without changing the model or budget. */
class ProductionReport {
  static function rounded(value:Float):Float return Math.fround(value * 100) / 100;

  public static function read(label:String, plan:ProductionPlan):String {
    final out = new StringBuilder();
    final limits = plan.limits;
    out.append('# Production study · $label\n\n');
    out.append('**${plan.audit.members} parts · ${plan.batches.length} stock batches · ${rounded(plan.audit.kg)} kg nominal steel**\n\n');
    out.append(SteelReconciliation.section(plan.audit));
    out.append('## Channel supply comparison\n\n');
    out.append('Stock choices ${limits.lengths().join(", ")} mm. Allow ${limits.kerf} mm per cut and ${limits.trim} mm per bar. '
      + 'Continuous feed assumes ${limits.startLoss} mm lost per stock batch and zero cut loss. Confirm all assumptions with the supplier.\n\n');
    out.append('Net channel stock is ${rounded(plan.channelKg)} kg. Sheet items account for ${rounded(plan.audit.kg-plan.channelKg)} kg before nesting losses.\n\n');
    if (plan.stockHolds == 0) {
      out.append('| Channel route | Input kg | Above net kg |\n|---|---:|---:|\n');
      out.append('| Fixed bars by family | ${rounded(plan.isolatedKg)} | ${rounded(plan.isolatedKg-plan.channelKg)} |\n');
      out.append('| Fixed bars pooled by section | ${rounded(plan.orderedKg)} | ${rounded(plan.orderedKg-plan.channelKg)} |\n');
      out.append('| Continuous feed by section | ${rounded(plan.channelKg+plan.coilLossKg)} | ${rounded(plan.coilLossKg)} |\n\n');
      out.append('Pooling reduces fixed-bar input by ${rounded(plan.isolatedKg-plan.orderedKg)} kg. '
        + 'The pooled plan contains ${rounded(plan.trimKg)} kg of cut and trim loss and ${rounded(plan.tailKg)} kg of offcuts before any reuse.\n\n');
    } else out.append('**Incomplete bar plan.** ${plan.stockHolds} members exceed usable stock. Totals for partial plans are excluded.\n\n');
    out.append('## Production batches\n\n| Batch | Stock | Families | Parts | Net kg | Channel feed m | Bars by length (mm × count) | Offcuts kg | Stock holds |\n'
      + '|---|---|---:|---:|---:|---:|---|---:|---:|\n');
    for (i in 0...plan.batches.length) {
      final b = plan.batches[i];
      final bars = [for (length in limits.lengths()) if (b.bars.exists(bar -> bar.length == length))
        '$length × ${b.bars.filter(bar -> bar.length==length).length}'];
      out.append('| B${i+1} | ${b.profile} | ${b.families.length} | ${b.pieces.length} | ${rounded(b.netKg)} | ');
      if (b.sheet) out.append('sheet | — | — | — |\n');
      else out.append('${rounded(b.feedMm/1000)} | ${bars.join(", ")} | ${rounded(b.remnantKg)} | ${b.oversize.length} |\n');
    }
    out.append('\n## Delivery screen\n\nUsable length ${limits.deck} mm and net steel allowance ${limits.payload} kg. '
      + '${plan.held.length} pieces on hold. Groups below omit held pieces.\n\n');
    for (i in 0...plan.loads.length) {
      final load = plan.loads[i];
      out.append('- D${i+1} · ${load.pieces.length} pieces, ${rounded(load.kg)} kg, maximum span ${rounded(load.span)} mm.\n');
    }
    final spans = [for (b in plan.batches) for (p in b.pieces) p.span];
    out.append('\n| Usable length mm | Pieces too long |\n|---:|---:|\n');
    final decks = [6000.0, 9000.0, 11000.0, 12000.0];
    if (!decks.contains(limits.deck)) decks.push(limits.deck);
    decks.sort((a, b) -> std.Comparison.compare(a, b));
    for (length in decks) out.append('| $length | ${spans.filter(s -> s>length).length} |\n');
    out.append('\nPlanning only. Check tooling, bundle dimensions, packing weight, axle loading, restraint, delivery access and unloading separately. No members have been split.\n');
    return out.toString();
  }
}
