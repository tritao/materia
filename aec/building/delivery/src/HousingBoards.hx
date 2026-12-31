package materia.building.delivery;

import materia.arch.Plan;
import materia.framing.ResolvedFraming;
import materia.framing.WallBoardLayout;
import materia.framing.WallBoardLayout.WallBoardBlank;

/** Wall board cutting layout across all storeys. Compare cutting by wall and batching the same stock. */
class HousingBoards {
  public static function csv(plan:Plan):Result<String, String> {
    final frame = ResolvedFraming(plan.building);
    final rows =
      ["batch,product,material,thickness_mm,group_id,sheet,sheet_width_mm,sheet_length_mm,mark,x_mm,y_mm,width_mm,height_mm,net_m2"];
    for (batch in ["wall", "pooled"]) {
      final groups:Map<String, Array<WallBoardBlank>> = [];
      for (run in frame.walls) {
        for (p in run.sheathing) {
          final product = switch p.source?.id {
            case "cb2", "cb6": "sheathing";
            case "ca1", "ca2", "ca4", "cb1": "lining";
            case "cb3", "cb4", "cb5", "ca3": continue;
            default:
              final mat = p.material.toLowerCase();
              final isBoard = mat.contains("gypsum") || mat.contains("plaster") || mat.contains("board");
              if (!isBoard || p.face == "cavity") continue;
              p.face == "interior" || p.face == "opening" ? "lining" : "sheathing";
          }
          final wall = run.storey.id + "/" + run.wall.id;
          final key = product + ',"' + p.material.replace('"',
            '""') + '",' + p.thickness + "," + (batch == "wall" ? wall : "all");
          if (!groups.exists(key)) groups.set(key, []);
          final blanks = groups.get(key) ?? throw Exception("Missing stock group");
          blanks.push(WallBoardBlank.fromPiece(wall + "/" + p.component.id, p));
        }
      }
      final keys = [for (key in groups.keys()) key];
      keys.sort((a, b) -> std.Comparison.compare(a, b));
      for (key in keys) {
        final layout = try WallBoardLayout.mixed(groups.get(key) ?? [], 1200, 2400, 3000, 3);
        for (c in layout.cuts) {
          final p = c.blank;
          final length = layout.stockLength(c.sheet, 2400);
          rows.push('$batch,$key,${c.sheet+1},1200,$length,${p.mark},${c.x},${c.y},${p.width},${p.height},${p.net/1e6}');
        }
      }
    }
    if (rows.length == 1) return Err("No wall board pieces to cut");
    return Ok(rows.join("\n") + "\n");
  }
}
