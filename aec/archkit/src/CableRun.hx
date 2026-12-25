package archkit;

import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceLayout.ServiceSegment;
import framingkit.ShopPanels.ShopPanel;

/** One unbroken cable to a device, from the device it is joined at or from the board or cabinet. */
struct CableRun {
  /** Boards and boxes sit in front of the steel, and outside lights stand off the wall. */
  static inline final reach = 400.0;

  /** Null for a light or fan that hangs from the ceiling, and for equipment fed from behind a kitchen unit. */
  public final panel:Null<ShopPanel>;
  public final system:String;
  public final device:ServicePoint;
  public final from:ServicePoint;
  /** Along the route, without spare cable. */
  public final length:Float;

  public static function all(plan:Plan, panels:Array<ShopPanel>):Array<CableRun> {
    final feeds:Map<String, ServiceSegment> = [];
    final cables = ServiceLayout.segments(plan).filter(s -> s.system == "electrical" || s.system == "telecom");
    for (s in cables) feeds.set(s.b.id, s);
    final result:Array<CableRun> = [];
    for (s in cables) {
      final device = s.b;
      if (device.device == "" || device.device == "spare") continue;
      final up = path(feeds, device);
      if (device.joint == "") {
        result.push(new CableRun(host(panels, device), s.system, device, up[up.length - 1].a, metres(up)));
        continue;
      }
      final joint = cables.find(c -> c.b.id == device.joint)?.b
        ?? throw new Exception('Missing joint of #${device.id}');
      final other = path(feeds, joint);
      // Both routes lead to the board. The cable leaves out the part they share.
      while (up.length > 0 && other.length > 0 && up[up.length - 1].b.id == other[other.length - 1].b.id) {
        _ = up.pop();
        _ = other.pop();
      }
      result.push(new CableRun(host(panels, device), s.system, device, joint, metres(up) + metres(other)));
    }
    return result;
  }

  static function metres(path:Array<ServiceSegment>):Float {
    var sum = 0.0;
    for (s in path) sum += s.length() / 1000;
    return sum;
  }

  /** The segments from a point back to the board or cabinet. */
  static function path(feeds:Map<String, ServiceSegment>, from:ServicePoint):Array<ServiceSegment> {
    final result:Array<ServiceSegment> = [];
    var feed = feeds.get(from.id);
    while (feed != null) {
      result.push(feed);
      feed = feeds.get(feed.a.id);
    }
    return result;
  }

  static function host(panels:Array<ShopPanel>, device:ServicePoint):Null<ShopPanel> {
    var best:Null<ShopPanel> = null;
    var near = reach;
    for (p in panels) if (p.run.storey.id == device.level) {
      final d = p.distance(device.x, device.y);
      if (d < near) {
        near = d;
        best = p;
      }
    }
    return best;
  }

  public static function csv(cables:Array<CableRun>):String {
    final rows = ["panel,system,circuit,tag,device,name,x_mm,y_mm,z_mm,joined_at,cable_m"];
    for (c in cables) {
      final d = c.device;
      final fields = [for (v in [c.panel?.id ?? "", c.system, d.circuit, ElectricalLayout.tag(d), d.device, d.label])
        QuantityExport.field(v)];
      for (v in [d.x, d.y, d.z]) fields.push('${Math.round(v)}');
      fields.push(QuantityExport.field(c.from.label));
      fields.push('${Math.round(c.length * 10) / 10}');
      rows.push(fields.join(","));
    }
    rows.sort((a, b) -> a.startsWith("panel,") ? -1 : b.startsWith("panel,") ? 1 : std.Comparison.compare(a, b));
    return rows.join("\r\n") + "\r\n";
  }
}
