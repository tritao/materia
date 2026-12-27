package supplykit;

import std.text.StringBuilder;

/** Measurement basis of a quantity, so net, ordered and lot amounts are never mixed silently. */
enum QuantityBasis:String {
  /** Design geometry or count before cutting waste, laps or pack rounding. */
  Net = "net";
  /** Purchased or stock quantity that already includes waste, laps or pack rounding. */
  Ordered = "ordered";
  /** Fixed lump-sum or package allowance covering underlying items. */
  Lot = "lot";
}

/** Single supply disposition of one physical item or costed requirement within a chosen option. */
enum SupplyStatus implements Equatable {
  /** Purchased or fabricated under an explicit supply or cost line. */
  Supplied(line:String);
  /** Covered by another supplied line or parent lot that owns the purchase. */
  Included(owner:String);
  /** Intentionally excluded from the active option or supply scope. */
  NotSupplied;
  /** Present in the design without an assigned supply line or owner. */
  Unresolved;

  public function label():String return switch this {
    case Supplied(_): "supplied";
    case Included(_): "included";
    case NotSupplied: "not_supplied";
    case Unresolved: "unresolved";
  }

  public function target():String return switch this {
    case Supplied(line): line;
    case Included(owner): owner;
    case NotSupplied, Unresolved: "";
  }

  public function isResolved():Bool return switch this {
    case Unresolved: false;
    case Supplied(_), Included(_), NotSupplied: true;
  }
}

/** A nonnegative quantity carrying its explicit unit and measurement basis. */
struct MeasuredQuantity implements Equatable {
  public final amount:Float;
  public final unit:String;
  public final basis:QuantityBasis;

  public function valid():Bool return amount.isFinite() && amount >= 0 && unit.trim() != "";
}

/** One accounted physical item or cost line with unique path, measured quantity and single supply status. */
struct AccountedItem implements Equatable {
  public final path:String;
  public final item:String;
  public final quantity:MeasuredQuantity;
  public final status:SupplyStatus;
  /** True when this entry represents a percentage waste or stock-loss allowance on top of another quantity. */
  public final lossAllowance:Bool = false;
  /** Path, line ID or path prefix that a loss allowance applies to. */
  public final appliesTo:String = "";
}

/**
 * Reconciled quantity account for one revision and one chosen option.
 * Enforces that every physical item appears at most once with one supply status and explicit unit and basis,
 * that every `Included` owner exists, and that waste allowances never stack on `Ordered` or `Lot` quantities.
 */
class QuantityAccount {
  public final revision:String;
  public final option:String;
  public final items:Array<AccountedItem> = [];
  final index:Map<String, AccountedItem> = [];

  public function new(revision:String = "", option:String = "default") {
    this.revision = revision;
    this.option = option;
  }

  public function byPath(path:String):Null<AccountedItem> return index.get(path);

  public function add(entry:AccountedItem):Result<Void, String> {
    if (entry.path.trim() == "") return Err("Accounted item requires a non-empty path");
    if (index.exists(entry.path)) return Err('Duplicate physical item "${entry.path}"');
    if (!entry.quantity.valid())
      return Err('Invalid quantity or missing unit for "${entry.path}"');
    switch entry.status {
      case Supplied(line) if (line.trim() == ""):
        return Err('Supplied item "${entry.path}" requires a supply line');
      case Included(owner) if (owner.trim() == ""):
        return Err('Included item "${entry.path}" requires an owner');
      default:
    }
    index.set(entry.path, entry);
    items.push(entry);
    return Ok();
  }

  public function unresolved():Array<AccountedItem>
    return items.filter(entry -> !entry.status.isResolved());

  /** Validates owner integrity and ensures no loss allowance stacks on an `Ordered` or `Lot` quantity. */
  public function verify():Result<Void, String> {
    final suppliedLines:Map<String, Array<AccountedItem>> = [];
    final suppliedPaths:Map<String, AccountedItem> = [];
    for (entry in items) {
      if (entry.status is Supplied(line)) {
        suppliedPaths.set(entry.path, entry);
        final list = suppliedLines.get(line) ?? [];
        list.push(entry);
        suppliedLines.set(line, list);
      }
    }
    for (entry in items) {
      if (entry.status is Included(owner)) {
        if (owner == entry.path) return Err('Item "${entry.path}" cannot include itself');
        if (!suppliedLines.exists(owner) && !suppliedPaths.exists(owner))
          return Err('Item "${entry.path}" is included in unknown or unsupplied owner "$owner"');
      }
    }
    for (entry in items) {
      if (!entry.lossAllowance || entry.quantity.amount == 0) continue;
      if (!entry.status.match(Supplied(_))) continue;
      final target = entry.appliesTo.trim();
      if (target == "") return Err('Loss allowance "${entry.path}" must name its target');
      final matched = matchTargets(target, entry.path, suppliedLines, suppliedPaths);
      if (matched.length == 0)
        return Err('Loss allowance "${entry.path}" targets unknown or unsupplied "$target"');
      for (base in matched) {
        if (base.quantity.basis != QuantityBasis.Net)
          return Err('Loss allowance "${entry.path}" cannot apply to ${base.quantity.basis.rawValue} quantity "${base.path}"');
        if (base.quantity.unit != entry.quantity.unit)
          return Err('Loss allowance "${entry.path}" unit "${entry.quantity.unit}" does not match "${base.path}" unit "${base.quantity.unit}"');
      }
    }
    return Ok();
  }

  /** Runs `verify` and also rejects any item whose supply status is `Unresolved`. */
  public function verifyComplete():Result<Void, String> {
    try verify();
    final missing = unresolved();
    if (missing.length > 0)
      return Err('Unresolved supply status for ${missing.length} item(s): ' + missing.map(e -> e.path).join(", "));
    return Ok();
  }

  /** Sums quantities with one unit and one basis so incompatible totals cannot mix. */
  public function total(unit:String, basis:QuantityBasis, suppliedOnly:Bool = true):Float {
    var sum = 0.0;
    for (entry in items) {
      if (entry.quantity.unit != unit || entry.quantity.basis != basis) continue;
      if (suppliedOnly && !entry.status.match(Supplied(_))) continue;
      sum += entry.quantity.amount;
    }
    return sum;
  }

  /**
   * Merges every item from `other` into this account, optionally scoping physical paths under `prefix`
   * and supply line IDs under `linePrefix`, preserving uniqueness, owner links, and loss-allowance targets.
   */
  public function merge(other:QuantityAccount, prefix:String = "", linePrefix:String = ""):Result<Void, String> {
    final cleanPrefix = prefix.trim();
    final cleanLine = linePrefix.trim();
    for (entry in other.items) {
      final path = cleanPrefix == "" ? entry.path : cleanPrefix + "/" + entry.path;
      final status = switch entry.status {
        case Supplied(line):
          SupplyStatus.Supplied(cleanLine == "" ? line : cleanLine + line);
        case Included(owner):
          if (cleanPrefix != "" && other.byPath(owner) != null)
            SupplyStatus.Included(cleanPrefix + "/" + owner)
              else SupplyStatus.Included(cleanLine == "" ? owner : cleanLine + owner);
        case NotSupplied: SupplyStatus.NotSupplied;
        case Unresolved: SupplyStatus.Unresolved;
      };
      final appliesTo = if (entry.appliesTo == "") {
        "";
      } else if (cleanPrefix != ""
        && (other.byPath(entry.appliesTo) != null
        || other.items.exists(candidate -> candidate.path.startsWith(entry.appliesTo + "/")))) {
        cleanPrefix + "/" + entry.appliesTo;
      } else if (cleanLine != "") {
        cleanLine + entry.appliesTo;
      } else {
        entry.appliesTo;
      };
      try add(new AccountedItem(path, entry.item, entry.quantity, status, entry.lossAllowance, appliesTo));
    }
    try verify();
    return Ok();
  }

  static function matchTargets(target:String, selfPath:String, suppliedLines:Map<String, Array<AccountedItem>>,
      suppliedPaths:Map<String, AccountedItem>):Array<AccountedItem> {
    final result:Array<AccountedItem> = [];
    final exact = suppliedPaths.get(target);
    if (exact != null && exact.path != selfPath) result.push(exact);
    final byLine = suppliedLines.get(target);
    if (byLine != null) {
      for (entry in byLine) {
        if (entry.path != selfPath && !result.contains(entry)) result.push(entry);
      }
    }
    final prefix = target + "/";
    for (path => entry in suppliedPaths) {
      if (path != selfPath && path.startsWith(prefix) && !result.contains(entry)) result.push(entry);
    }
    return result;
  }

  static function quote(text:String):String
    return text.contains(",") || text.contains('"') || text.contains("\n")
      ? '"' + text.replace('"', '""') + '"' : text;

  public function csv():String {
    final out = new StringBuilder();
    out.append("revision,option,path,item,amount,unit,basis,status,target,loss_allowance\n");
    for (entry in items) {
      final rounded = entry.quantity.amount.roundTo(6);
      out.append('${quote(revision)},${quote(option)},${quote(entry.path)},${quote(entry.item)},$rounded,'
        + '${quote(entry.quantity.unit)},${entry.quantity.basis.rawValue},${entry.status.label()},'
        + '${quote(entry.status.target())},${entry.lossAllowance}\n');
    }
    return out.toString();
  }
}
