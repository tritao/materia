package materia.framing.authoring;

import materia.arch.ElectricalLayout;
import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.arch.ServiceLayout.ServicePoint;
import materia.framing.ShopPanels.ShopPanel;

/** One unbroken cable to a device, attributed to its closest shop wall panel when applicable. */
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
    return [for (c in ElectricalLayout.cables(plan))
      CableRun(host(panels, c.device), c.system, c.device, c.from, c.length)];
  }

  static function host(panels:Array<ShopPanel>, device:ServicePoint):Null<ShopPanel> {
    var best:Null<ShopPanel> = null;
    var near = reach;
    for (p in panels) {
      if (p.run.storey.id == device.level) {
        final d = p.distance(device.x, device.y);
        if (d < near) {
          near = d;
          best = p;
        }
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
      fields.push('${c.length.roundTo(1)}');
      rows.push(fields.join(","));
    }
    rows.sort((a, b) -> if (a.startsWith("panel,")) -1 else if (b.startsWith("panel,")) 1 else std.Comparison.compare(a,
      b));
    return rows.join("\r\n") + "\r\n";
  }
}
