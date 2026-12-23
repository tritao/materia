package framingkit;

import framingkit.ManufacturingAudit.PartFamily;
import framingkit.ManufacturingAudit.ShopPart;
import std.text.StringBuilder;

/** Quotation scenarios only. Lengths in mm and payload in kg. */
struct ProductionLimits {
  public final deck:Float = 12000;
  public final payload:Float = 3000;
  public final shortBar:Float = 6000;
  public final longBar:Float = 12000;
  public final kerf:Float = 3;
  public final trim:Float = 10;
  public final startLoss:Float = 1000;

  public final extra:Float = 0;

  public function lengths():Array<Float> {
    final values = [shortBar];
    if (longBar > shortBar) values.push(longBar);
    if (extra > longBar) values.push(extra);
    return values;
  }

  public function maximum():Float return Math.max(longBar, extra);

  public function validate():Void {
    for (n in [deck, payload, shortBar, longBar, kerf, trim, startLoss, extra])
      if (!n.isFinite() || n < 0) throw new Exception("Expected finite non-negative production limits");
    if (deck == 0 || payload == 0 || shortBar <= trim + kerf || longBar < shortBar || (extra != 0 && extra <= longBar))
      throw new Exception("Check deck, payload, stock lengths and cutting allowances");
  }
}

class ProductionPiece {
  public final family:PartFamily;
  public final part:ShopPart;
  public final length:Float;
  public final span:Float;
  public final kg:Float;
  public final key:String;
  public var dispatch:String = "";

  public function new(family:PartFamily, part:ShopPart) {
    this.family = family;
    this.part = part;
    final member = part.entry.member;
    length = member.length;
    span = member.sheetPiece == null ? length : Math.max(length, member.sheetPiece.blank);
    kg = family.kgPerMetre * length / 1000;
    key = part.storey + "/" + part.host + "/" + member.component.id;
  }
}

class StockBar {
  public final pieces:Array<ProductionPiece> = [];
  public var used(default, null):Float;
  public var length(default, null):Float;

  public function new(limit:Float, trim:Float) {
    length = limit;
    used = trim;
  }

  public function add(piece:ProductionPiece, kerf:Float):Void {
    used += piece.length + kerf;
    pieces.push(piece);
  }

  public function finish(lengths:Array<Float>):Void {
    length = lengths.find(n -> used <= n) ?? throw new Exception("Bar exceeds usable length");
  }
}

class ProductionBatch {
  public final stock:String;
  public final profile:String;
  public final sheet:Bool;
  public final pieces:Array<ProductionPiece> = [];
  public final families:Array<PartFamily> = [];
  public final bars:Array<StockBar> = [];
  public final oversize:Array<ProductionPiece> = [];
  public var netKg(default, null) = 0.0;
  public var feedMm(default, null) = 0.0;
  public var kerfTrimKg(default, null) = 0.0;
  public var remnantKg(default, null) = 0.0;
  public var separateKg(default, null) = 0.0;
  public var coilLossKg(default, null) = 0.0;

  public function new(first:PartFamily) {
    stock = first.stock;
    profile = first.parts[0].entry.member.profile;
    sheet = first.parts[0].entry.member.sheetPiece != null;
  }

  /** Best fit in decreasing length order. Reduce the stock size after filling. */
  static function pack(items:Array<ProductionPiece>, limit:Float, rules:ProductionLimits):Array<StockBar> {
    final result:Array<StockBar> = [];
    final lengths = rules.lengths();
    for (piece in items) {
      final need = piece.length + rules.kerf;
      if (need + rules.trim > rules.maximum()) continue;
      var best:Null<StockBar> = null;
      var remaining = Math.POSITIVE_INFINITY;
      for (bar in result) {
        final free = bar.length - (bar.used + need);
        if (free >= 0 && free < remaining) {
          remaining = free;
          best = bar;
        }
      }
      if (best == null) {
        final stock = lengths.find(n -> n >= limit && n >= need + rules.trim)
          ?? throw new Exception("Missing stock size");
        best = new StockBar(stock, rules.trim);
        result.push(best);
      }
      best.add(piece, rules.kerf);
    }
    for (bar in result) bar.finish(lengths);
    return result;
  }

  static function total(bars:Array<StockBar>):Float {
    var mm = 0.0;
    for (bar in bars) mm += bar.length;
    return mm;
  }

  static function better(option:Array<StockBar>, previous:Array<StockBar>):Bool {
    final a = total(option), b = total(previous);
    return a < b || (a == b && option.length < previous.length);
  }

  public function plan(rules:ProductionLimits):Void {
    final perMm = families[0].kgPerMetre / 1000;
    final isolated:Array<StockBar> = [];
    for (f in families) {
      final group = [for (part in f.parts) new ProductionPiece(f, part)];
      group.sort((a, b) -> std.Comparison.compare(a.key, b.key));
      for (piece in group) {
        pieces.push(piece);
        netKg += piece.kg;
        feedMm += piece.length;
        if (!sheet && piece.length + rules.kerf + rules.trim > rules.maximum()) oversize.push(piece);
      }
      if (!sheet) {
        var best = pack(group, rules.maximum(), rules);
        for (limit in rules.lengths()) if (limit != rules.maximum()) {
          final option = pack(group, limit, rules);
          if (better(option, best)) best = option;
        }
        for (bar in best) isolated.push(bar);
      }
    }
    if (sheet) return;
    coilLossKg = rules.startLoss * perMm;
    separateKg = total(isolated) * perMm;
    final descending = pieces.copy();
    descending.sort((a, b) -> a.length == b.length ? std.Comparison.compare(a.key,
      b.key) : std.Comparison.compare(b.length, a.length));
    var chosen = isolated;
    for (limit in rules.lengths()) {
      final mixed = pack(descending, limit, rules);
      if (better(mixed, chosen)) chosen = mixed;
    }
    for (bar in chosen) {
      bars.push(bar);
      remnantKg += (bar.length - bar.used) * perMm;
      kerfTrimKg += (rules.trim + rules.kerf * bar.pieces.length) * perMm;
    }
  }

  public function purchasedKg():Float return total(bars) * families[0].kgPerMetre / 1000;
}

class DispatchLoad {
  public function new() {}
  public final pieces:Array<ProductionPiece> = [];
  public var kg:Float = 0;
  public var span:Float = 0;
}

/** Alternative channel supply routes with one shared finished-member dispatch screen. */
class ProductionPlan {
  public final batches:Array<ProductionBatch> = [];
  public final loads:Array<DispatchLoad> = [];
  public final held:Array<ProductionPiece> = [];
  public final limits:ProductionLimits;
  public final audit:ManufacturingAudit;
  public var stockHolds(default, null) = 0;
  public var channelKg(default, null) = 0.0;
  public var orderedKg(default, null) = 0.0;
  public var isolatedKg(default, null) = 0.0;
  public var coilLossKg(default, null) = 0.0;
  public var trimKg(default, null) = 0.0;
  public var tailKg(default, null) = 0.0;

  public function new(audit:ManufacturingAudit, limits:ProductionLimits) {
    limits.validate();
    this.limits = limits;
    this.audit = audit;
    final byStock:Map<String, ProductionBatch> = [];
    final shipping:Array<ProductionPiece> = [];
    for (family in audit.families) {
      final batch = byStock.get(family.stock) ?? new ProductionBatch(family);
      batch.families.push(family);
      byStock.set(family.stock, batch);
    }
    for (batch in byStock) batches.push(batch);
    batches.sort((a, b) -> std.Comparison.compare(a.stock, b.stock));
    for (batch in batches) {
      batch.plan(limits);
      if (!batch.sheet) channelKg += batch.netKg;
      orderedKg += batch.purchasedKg();
      isolatedKg += batch.separateKg;
      trimKg += batch.kerfTrimKg;
      tailKg += batch.remnantKg;
      coilLossKg += batch.coilLossKg;
      stockHolds += batch.oversize.length;
      for (piece in batch.pieces) shipping.push(piece);
    }
    shipping.sort((a, b) -> a.span != b.span ? std.Comparison.compare(b.span, a.span)
      : a.kg != b.kg ? std.Comparison.compare(b.kg, a.kg) : std.Comparison.compare(a.key, b.key));
    for (piece in shipping) {
      if (piece.span > limits.deck || piece.kg > limits.payload) {
        piece.dispatch = piece.span > limits.deck
          ? (piece.kg > limits.payload ? "HOLD_BOTH" : "HOLD_LENGTH") : "HOLD_MASS";
        held.push(piece);
        continue;
      }
      var index = 0;
      while (index < loads.length && loads[index].kg + piece.kg > limits.payload) index++;
      if (index == loads.length) {
        loads.push(new DispatchLoad());
      }
      final load = loads[index];
      load.kg += piece.kg;
      load.span = Math.max(load.span, piece.span);
      load.pieces.push(piece);
      piece.dispatch = "D" + (index + 1);
    }
  }

  static function number(v:Float):Float return Math.fround(v * 1e6) / 1e6;

  public function schedule():String {
    final out = new StringBuilder();
    out.append("batch,profile,family,storey,host,member,mark,length_mm,kg,route,bar,stock_mm,start_mm,tail_mm,span_mm,dispatch\n");
    for (i in 0...batches.length) {
      final batch = batches[i];
      function row(p:ProductionPiece, route:String, stock:String):Void {
        final m = p.part.entry.member;
        final fields = [p.part.storey, p.part.host, m.component.id, m.mark()].map(SteelFraming.quote);
        out.append('B${i+1},${SteelFraming.quote(batch.profile)},${p.family.id},${fields.join(",")},${number(p.length)},${number(p.kg)},'
          + '$route,$stock,${number(p.span)},${p.dispatch}\n');
      }
      if (batch.sheet) for (piece in batch.pieces) row(piece, "SHEET_REVIEW", ",,,");
      for (piece in batch.oversize) row(piece, "HOLD_STOCK", ",,,");
      for (j in 0...batch.bars.length) {
        final bar = batch.bars[j];
        var start = limits.trim;
        for (piece in bar.pieces) {
          final tail = piece == bar.pieces[bar.pieces.length - 1] ? '${number(bar.length-bar.used)}' : "";
          row(piece, "BAR", 'B${i+1}-${j+1},${bar.length},${number(start)},$tail');
          start += piece.length + limits.kerf;
        }
      }
    }
    return out.toString();
  }
}
