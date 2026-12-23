package framingkit.geometry;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;

private typedef PlacedSolid = {
  id:String,
  group:String,
  solid:Part,
  low:Array<Float>,
  high:Array<Float>
}

/** Check interfaces between groups of machined parts in one coordinate system.
    Owns the placed copies. A face or edge contact has no common solid volume. */
class SolidInterference {
  final placed:Array<PlacedSolid> = [];

  public function new() {}

  /** Shared by fabrication and the editor. Inputs must be in world coordinates. */
  public static function overlap(a:Part, b:Part):Float {
    final common = a.intersect(b);
    defer common.close();
    if (common.solidCount() == 0) return 0;
    final volume = Math.abs(common.volume());
    if (!Math.isFinite(volume)) throw new Exception("Invalid intersection volume");
    return volume > 0.000001 ? volume : 0;
  }

  public function close():Void {
    for (entry in placed) entry.solid.close();
    placed.truncate(0);
  }

  public function add(id:String, group:String, source:Part, plane:Plane):Void {
    final solid = source.placed(plane.location());
    final entry:PlacedSolid = {id: id, group: group, solid: solid, low: [], high: []};
    placed.push(entry);
    final box = solid.shape.bounds(), lo = box.get_min(), hi = box.get_max();
    entry.low = [lo.get_x(), lo.get_y(), lo.get_z()];
    entry.high = [hi.get_x(), hi.get_y(), hi.get_z()];
    for (other in placed) {
      if (group == other.group || separated(entry, other)) continue;
      final volume = overlap(solid, other.solid);
      if (volume > 0)
        throw new Exception('Solid interference between $id and ${other.id} ($volume mm3)');
    }
  }

  static function separated(a:PlacedSolid, b:PlacedSolid):Bool {
    for (i in 0...3) if (a.high[i] <= b.low[i] || b.high[i] <= a.low[i]) return true;
    return false;
  }
}
