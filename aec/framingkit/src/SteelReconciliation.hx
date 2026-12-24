package framingkit;

import std.text.StringBuilder;

/** How a member reaches the site. The shop cuts and machines its own channel and sheet. Roof sections are bought in. */
enum abstract SupplyRoute(String) to String {
  var ShopChannel = "SHOP_CHANNEL";
  var ShopSheet = "SHOP_SHEET";
  var BoughtZed = "BOUGHT_Z";
  var BoughtRolled = "BOUGHT_ROLLED";
  var BoughtChannel = "BOUGHT_CHANNEL";
}

/** Members that share a supply route, stock section and use. Mass is net, before stock loss. */
class SteelLine {
  public final scope:String;
  public final route:SupplyRoute;
  public final profile:String;
  public final role:String;
  public private(set) var pieces = 0;
  public private(set) var mm = 0.0;
  public private(set) var kg = 0.0;

  public function new(scope:String, route:SupplyRoute, profile:String, role:String) {
    this.scope = scope;
    this.route = route;
    this.profile = profile;
    this.role = role;
  }

  public function add(length:Float, mass:Float):Void {
    pieces++;
    mm += length;
    kg += mass;
  }
}

/** Counts every modelled steel member once, in the shop audit or in the roof schedule. */
class SteelReconciliation {
  public static inline final SHOP = "SHOP";
  public static inline final ROOF = "ROOF";

  public final lines:Array<SteelLine> = [];
  final seen:Map<String, Bool> = [];

  public function new(audit:ManufacturingAudit) {
    final groups:Map<String, SteelLine> = [];
    function count(key:String, stock:String, scope:String, route:SupplyRoute, profile:String, role:String,
        length:Float, kg:Float):Void {
      if (seen.exists(key)) throw new Exception('Steel member $key is counted twice');
      seen.set(key, true);
      final group = '$scope/$route/$stock/$role';
      var line = groups.get(group);
      if (line == null) {
        line = new SteelLine(scope, route, profile, role);
        groups.set(group, line);
        lines.push(line);
      }
      line.add(length, kg);
    }
    for (f in audit.families) for (p in f.parts) {
      final m = p.entry.member;
      count('${p.storey}/${p.host}/${m.component.id}', f.stock, SHOP, m.sheetPiece == null ? ShopChannel : ShopSheet,
        m.profile, "framing", m.length, m.length * f.kgPerMetre / 1000);
    }
    for (roof in audit.roofs) for (p in roof.parts)
      count('${roof.roof.spec.level}/${roof.roof.spec.id}/${p.id}', p.section.profile, ROOF, p.section.route,
      p.section.profile, p.role, p.length, p.kg());
    lines.sort((a, b) -> a.scope != b.scope ? (a.scope == SHOP ? -1 : 1)
      : a.route != b.route ? std.Comparison.compare((a.route:String), (b.route:String))
      : a.profile != b.profile ? std.Comparison.compare(a.profile, b.profile) : std.Comparison.compare(a.role, b.role));
  }

  /** Pieces in one scope, or in both. */
  public function pieces(?scope:String):Int {
    var n = 0;
    for (l in lines) if (scope == null || l.scope == scope) n += l.pieces;
    return n;
  }

  /** Net mass in one scope, or in both. */
  public function kg(?scope:String):Float {
    var mass = 0.0;
    for (l in lines) if (scope == null || l.scope == scope) mass += l.kg;
    return mass;
  }

  static function round(v:Float, unit:Float):Float return Math.fround(v * unit) / unit;

  /** One row per line and no total rows, so a column can be summed. */
  public function csv():String {
    final out = new StringBuilder();
    out.append("scope,route,profile,role,pieces,length_m,net_kg\n");
    for (l in lines)
      out.append('${l.scope},${l.route},${SteelFraming.quote(l.profile)},${l.role},${l.pieces},'
        + '${round(l.mm / 1000, 1e6)},${round(l.kg, 1e6)}\n');
    return out.toString();
  }

  /** Scope section for a shop report. Empty when the shop makes all the steel. */
  public static function section(audit:ManufacturingAudit):String {
    final all = new SteelReconciliation(audit), roof = all.pieces(ROOF);
    if (roof == 0) return "";
    final out = new StringBuilder();
    out.append('## Scope · shop-cut steel only\n\n');
    out.append('**This report leaves out $roof bought-in roof members weighing ${round(all.kg(ROOF), 100)} kg.** '
      + 'They have no machining schedule. The roof steel schedule lists each one. '
      + 'The table counts every steel member once. Mass is net and excludes fixings and anchors.\n\n');
    out.append('| Scope | Supply route | Profile | Use | Pieces | Length m | Net kg |\n|---|---|---|---|---:|---:|---:|\n');
    for (l in all.lines)
      out.append('| ${l.scope} | ${l.route} | ${l.profile} | ${l.role} | ${l.pieces} | ${round(l.mm / 1000, 100)} | ${round(l.kg, 100)} |\n');
    out.append('| **Shop total** | | | | ${all.pieces(SHOP)} | | ${round(all.kg(SHOP), 100)} |\n');
    out.append('| **Roof total** | | | | $roof | | ${round(all.kg(ROOF), 100)} |\n');
    out.append('| **All steel** | | | | ${all.pieces()} | | ${round(all.kg(), 100)} |\n\n');
    return out.toString();
  }
}
