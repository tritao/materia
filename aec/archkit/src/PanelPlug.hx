package archkit;

import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceLayout.ServiceSegment;
import framingkit.ShopPanels.ShopPanel;

/** One cable drop to a device. It leaves the wall at the top of its rise, then runs unbroken to a hatch. */
struct PanelPlug {
  /** Boards and boxes sit in front of the steel, and outside lights stand off the wall. */
  static inline final reach = 400.0;

  /** Null for a light or fan that hangs from the ceiling. */
  public final panel:Null<ShopPanel>;
  public final system:String;
  public final device:ServicePoint;
  /** Hatch where the cable joins the main run, or null while the plan has none on this storey. */
  public final hatch:Null<CeilingHatch>;
  public final plug:ServicePoint;
  /** Cable above the ceiling to the hatch, measured square to the walls. No joint may hide along it. */
  public function tail():Float {
    final h = hatch;
    return h == null ? 0 : Math.abs(plug.x - h.x - h.width / 2) + Math.abs(plug.y - h.y - h.depth / 2);
  }

  /** Route length inside the panel, without spare cable. */
  public final length:Float;

  public static function all(plan:Plan, panels:Array<ShopPanel>):Array<PanelPlug> {
    final feeds:Map<String, ServiceSegment> = [];
    final cables = ServiceLayout.segments(plan).filter(s -> s.system == "electrical" || s.system == "telecom");
    for (s in cables) feeds.set(s.b.id, s);
    final hatches = CeilingHatch.of(plan);
    final result:Array<PanelPlug> = [];
    for (s in cables) {
      final device = s.b;
      if (device.device == "") continue;
      var length = 0.0;
      var feed = feeds.get(device.id);
      while (feed != null) {
        length += feed.length();
        if (feed.vertical() && feed.a.z > feed.b.z) {
          result.push(new PanelPlug(host(panels, device), s.system, device, nearest(hatches, feed.a), feed.a, length));
          break;
        }
        feed = feeds.get(feed.a.id);
      }
    }
    return result;
  }

  static function nearest(hatches:Array<CeilingHatch>, p:ServicePoint):Null<CeilingHatch> {
    var best:Null<CeilingHatch> = null;
    var near = Math.POSITIVE_INFINITY;
    for (h in hatches) if (h.level == p.level) {
      final d = Math.abs(p.x - h.x - h.width / 2) + Math.abs(p.y - h.y - h.depth / 2);
      if (d < near) {
        near = d;
        best = h;
      }
    }
    return best;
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

  public static function csv(plugs:Array<PanelPlug>):String {
    final rows = ["panel,system,circuit,tag,device,name,x_mm,y_mm,device_z_mm,plug_z_mm,route_mm,hatch,tail_mm"];
    for (p in plugs) {
      final d = p.device;
      final fields = [for (v in [p.panel?.id ?? "", p.system, d.circuit, ElectricalLayout.tag(d), d.device,
        d.label]) QuantityExport.field(v)];
      for (v in [p.plug.x, p.plug.y, d.z, p.plug.z, p.length]) fields.push('${Math.round(v)}');
      fields.push(QuantityExport.field(p.hatch?.label ?? ""));
      fields.push('${Math.round(p.tail())}');
      rows.push(fields.join(","));
    }
    rows.sort((a, b) -> a.startsWith("panel,") ? -1 : b.startsWith("panel,") ? 1 : std.Comparison.compare(a, b));
    return rows.join("\r\n") + "\r\n";
  }
}
