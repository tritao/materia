package materia.building;

import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.bim.core.Opening;

/** Pataias supplier lots. Keep handing, accessories and operation explicit.
    Window glass is the sum of modelled pane faces, not a daylight rating. */
class HousingOpenings {
  public static function glassM2(o:Opening):Float {
    if (o.kind != "window") return 0;
    final rail = o.hinged() || o.sliding() ? o.frame() / 2 : o.frame();
    final span = if (o.hinged()) o.sashWidth() else if (o.sliding()) o.clearWidth() / 2 else o.width;
    final height = if (o.hinged()) o.sashHeight() else if (o.sliding()) o.height - 2 * o.frame() else o.height;
    return (span - (o.mullions + 2) * rail) * (height - (o.transoms + 2) * rail) * (o.sliding() ? 2 : 1) / 1e6;
  }

  public static function csv(plan:Plan):String {
    final lots:Map<String, Array<String>> = [];
    function add(spec:Array<String>, tag:String):Void {
      final key = spec.join(",");
      final tags = lots.get(key) ?? [];
      tags.push(tag);
      lots.set(key, tags);
    }
    final text = QuantityExport.field;
    for (level in plan.levels) {
      for (w in level.walls) {
        for (o in w.openings) {
          final tag = plan.openingTag(o.id);
          final depth = o.depthIn(w.assembly.thickness);
          final win = o.kind == "window";
          final door = plan.door(o.id);
          final price = if (win) "PT22" else if (w.neighbor == "") "PT23" else "PT38";
          final fields = [
            price,
            o.kind,
            '${o.width}',
            '${o.height}',
            text(o.operation),
            text(o.hinged() || o.operation == "single" ? o.hinge : ""),
            text(door == null || o.sliding() ? "" : door.swing),
            text(o.handleStyle()),
            text(o.materials?.frame?.name ?? o.frameFinish),
            '${o.frame()}',
            '${depth}',
            text(o.materials?.panel?.name ?? ""),
            '${o.panelDepth(depth)}',
            '${o.paneCount()}',
            '${o.mullions}',
            '${o.transoms}',
            '${o.sillThickness}',
            '${o.sillProjection}',
            text(o.trim?.threshold ?? "none"),
            '${(o.trim?.threshold ?? "none") == "none" ? 0 : (o.trim?.thickness ?? 0)}',
            '${glassM2(o).roundTo(6)}'
          ];
          add(fields, tag);
          if (o.shadeProjection > 0) {
            final hood = ["PT24", "hood", '${o.width}', '${o.shadeProjection}'];
            while (hood.length < fields.length) hood.push("");
            hood[12] = '${o.shadeHeight()}';
            add(hood, tag);
          }
        }
      }
    }
    final rows =
      ["price_id,kind,width_mm,height_or_projection_mm,operation,hinge,swing,handle,frame,frame_width_mm,frame_depth_mm,panel,panel_mm,panels,mullions,transoms,sill_mm,sill_projection_mm,threshold,threshold_mm,window_glass_each_m2,units,marks"];
    final keys = [for (key in lots.keys()) key];
    keys.sort((cu, cv) -> std.Comparison.compare(cu, cv));
    for (key in keys) {
      final tags = lots.get(key) ?? [];
      tags.sort((cu, cv) -> std.Comparison.compare(cu, cv));
      rows.push(key + "," + tags.length + "," + text(tags.join(" ")));
    }
    return rows.join("\r\n") + "\r\n";
  }
}
