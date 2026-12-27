package machinekit.extrusion;

import machinekit.extrusion.ExtrusionSchedule.ExtrusionCutLine;

typedef ExtrusionOffcut = {
  var profile:String;
  var length:Float;
  var quantity:Int;
}

typedef ExtrusionStockBar = {
  var profile:String;
  var length:Float;
  var reused:Bool;
  var cuts:Array<Float>;
  var remaining:Float;
  var kerfLoss:Float;
}

typedef ExtrusionPurchase = {
  var profile:String;
  var length:Float;
  var quantity:Int;
}

/** Deterministic greedy cutting plan, not a guarantee of the global optimum.
 * Uses matching offcuts first, then chooses the best-filled available stock size.
 * A cut consumes one full kerf unless it uses the entire remaining bar. No end trim.
 */
class ExtrusionStockPlan {
  public final bars:Array<ExtrusionStockBar> = [];
  public final kerf:Float;
  public final reusableMinimum:Float;
  public private(set) var purchasedLength:Float = 0;
  public private(set) var cutLength:Float = 0;
  public private(set) var kerfLoss:Float = 0;
  public private(set) var reusableLength:Float = 0;
  public private(set) var scrapLength:Float = 0;
  static inline final EPS = 0.000001;

  public function new(lines:Array<ExtrusionCutLine>,
      stockLengths:Array<Float>,
      kerf:Float = 3,
      reusableMinimum:Float = 100,
      ?offcuts:Array<ExtrusionOffcut>) {
    if (!Math.isFinite(kerf) || kerf < 0 || !Math.isFinite(reusableMinimum) || reusableMinimum < 0)
      throw "Kerf and minimum reusable offcut must be finite and nonnegative";
    if (stockLengths.length == 0 || stockLengths.length > 100) throw "Enter 1 to 100 available stock lengths";
    var stocks:Array<Float> = [];
    for (value in stockLengths) {
      positive(value);
      if (!stocks.contains(value)) stocks.push(value);
    }
    std.Comparison.sort(stocks);
    this.kerf = kerf;
    this.reusableMinimum = reusableMinimum;
    var groups:Map<String, Array<Float>> = [], inventory:Array<ExtrusionOffcut> = [];
    var count = 0;
    for (line in lines) {
      positive(line.length);
      quantity(line.quantity);
      count += line.quantity;
      if (count > 100000) throw "Cut plan exceeds 100000 pieces";
      if (line.profile == "") throw "Cut profile is required";
      var group = groups.get(line.profile);
      if (group == null) {
        group = [];
        groups.set(line.profile, group);
      }
      for (_ in 0...line.quantity) group.push(line.length);
    }
    var offcutCount = 0;
    if (offcuts != null) {
      for (item in offcuts) {
        positive(item.length);
        quantity(item.quantity);
        offcutCount += item.quantity;
        if (offcutCount > 100000) throw "Offcut inventory exceeds 100000 bars";
        if (item.profile == "") throw "Offcut profile is required";
        inventory.push(item);
      }
    }
    var profiles = [for (profile in groups.keys()) profile];
    std.Comparison.sort(profiles);
    for (profile in profiles) {
      var pending = groups.get(profile);
      pending.sort((a, b) -> std.Comparison.compare(b, a));
      var available:Array<Float> = [];
      for (item in inventory) {
        if (item.profile == profile) {
          for (_ in 0...item.quantity) available.push(item.length);
        }
      }
      // Short offcuts first, preserving long stock when a shorter one can do the job.
      std.Comparison.sort(available);
      for (length in available) {
        var bar = pack(profile, length, true, pending, false);
        if (bar.cuts.length > 0) {
          pack(profile, length, true, pending, true);
          bars.push(bar);
        }
      }
      while (pending.length > 0) {
        var best:Null<ExtrusionStockBar> = null;
        for (length in stocks) {
          var candidate = pack(profile, length, false, pending, false);
          if (candidate.cuts.length == 0) continue;
          // A new bar must fit the longest remaining cut, avoiding starvation.
          if (candidate.cuts[0] != pending[0]) continue;
          if (best == null || candidate.remaining / candidate.length < best.remaining / best.length - EPS
            || (Math.abs(candidate.remaining / candidate.length - best.remaining / best.length) <= EPS
            && candidate.length < best.length)) {
            best = candidate;
          }
        }
        if (best == null) throw "No stock length can fit " + profile + " × " + pending[0] + " mm including kerf";
        pack(profile, best.length, false, pending, true);
        bars.push(best);
        purchasedLength += best.length;
      }
    }
    for (bar in bars) {
      for (cut in bar.cuts) cutLength += cut;
      kerfLoss += bar.kerfLoss;
      if (bar.remaining + EPS >= reusableMinimum) reusableLength += bar.remaining;
      else scrapLength += bar.remaining;
    }
  }

  function pack(profile:String,
      length:Float,
      reused:Bool,
      pending:Array<Float>,
      consume:Bool):ExtrusionStockBar {
    var cuts:Array<Float> = [];
    var remaining = length;
    var kerfLoss = 0.0;
    var selected:Array<Int> = [];
    for (i in 0...pending.length) {
      var cut = pending[i], gap = remaining - cut;
      if (gap < -EPS || (gap > EPS && gap + EPS < kerf)) continue;
      var loss = gap <= EPS ? 0 : kerf;
      cuts.push(cut);
      selected.push(i);
      remaining = Math.max(0, gap - loss);
      kerfLoss += loss;
    }
    if (consume) {
      selected.reverse();
      for (i in selected) pending.splice(i, 1);
    }
    return {
      profile: profile,
      length: length,
      reused: reused,
      cuts: cuts,
      remaining: remaining,
      kerfLoss: kerfLoss
    };
  }

  public function purchases():Array<ExtrusionPurchase> {
    var result:Array<ExtrusionPurchase> = [];
    for (bar in bars) {
      if (!bar.reused) {
        var found = false;
        for (i in 0...result.length) {
          if (result[i].profile == bar.profile && result[i].length == bar.length) {
            result[i] = {
              profile: result[i].profile,
              length: result[i].length,
              quantity: result[i].quantity + 1
            };
            found = true;
            break;
          }
        }
        if (!found) result.push({profile: bar.profile, length: bar.length, quantity: 1});
      }
    }
    result.sort((a, b) -> a.profile == b.profile ? std.Comparison.compare(a.length, b.length)
      : std.Comparison.compare(a.profile, b.profile));
    return result;
  }

  public function csv():String {
    var rows = ["bar,profile,source,stock_length_mm,cut_sequence_mm,kerf_loss_mm,reusable_offcut_mm,scrap_mm"];
    for (i in 0...bars.length) {
      var bar = bars[i], reusable = bar.remaining + EPS >= reusableMinimum;
      rows.push([
        '${i + 1}',
        cell(bar.profile),
        bar.reused ? "offcut" : "purchase",
        '${bar.length}',
        cell([for (cut in bar.cuts) '$cut'].join(" + ")),
        '${bar.kerfLoss}',
        '${reusable ? bar.remaining : 0}',
        '${reusable ? 0 : bar.remaining}'
      ].join(","));
    }
    return rows.join("\r\n") + "\r\n";
  }

  static function positive(value:Float):Void {
    if (!Math.isFinite(value) || value <= 0) throw "Lengths must be finite and positive";
  }

  static function quantity(value:Int):Void {
    if (value <= 0 || value > 100000) throw "Quantities must be between 1 and 100000";
  }

  static function cell(value:String):String return '"' + value.replace('"', '""') + '"';
}
