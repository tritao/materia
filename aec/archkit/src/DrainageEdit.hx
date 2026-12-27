package archkit;

/** A drainage draft always resolves against the original plan. Only Apply enters history. */
class DrainageEdit {
  public final base:Plan;
  public final preview:Plan;
  public final index:Int;
  public final ids:Array<String>;
  public final existing:Bool;
  public final next:Array<String> = [];

  public static function channels(plan:Plan):Array<String>
    return [for (path in plan.binding.value.terrain[0].drainChannels.split(";")) if (path.trim() != "") path.trim()];

  static function points(path:String):Array<String>
    return [for (id in path.split(" ")) if (id != "") id];

  // -1 edits the assigned outlets. The index after the last channel starts a new one.
  public static function begin(plan:Plan, index:Int):Result<DrainageEdit, String> {
    if (plan.building.drainage == null) return Err("Turn on Show runoff first");
    final paths = channels(plan);
    if (index < -1 || index > paths.length) return Err("Choose a drainage path");
    final ids = index < 0 ? points(plan.binding.value.terrain[0].drainOutlets)
      : index < paths.length ? points(paths[index]) : [];
    return Ok(new DrainageEdit(plan, plan, index, ids));
  }

  function new(base:Plan, preview:Plan, index:Int, ids:Array<String>) {
    this.base = base;
    this.preview = preview;
    this.index = index;
    this.ids = ids;
    existing = index >= 0 && index < channels(base).length;
    final flow = preview.building.drainage;
    if (flow != null && index >= 0 && ids.length > 0) {
      final at = flow.nodes.findIndex(n -> n.surveyId == ids[ids.length - 1]);
      if (at >= 0 && !flow.nodes[at].channel && !flow.nodes[at].assigned) {
        for (i in 0...flow.nodes.length) {
          final n = flow.nodes[i];
          if (n.surveyId != "" && flow.nodes[at].point.z - n.point.z >= 0.0001 && flow.follow(at, i).length > 0)
            next.push(n.surveyId);
        }
      }
    }
  }

  public function pick(id:String):Result<DrainageEdit, String> {
    final selected = ids.copy();
    if (selected.contains(id)) {
      if (index >= 0) return Err("This point is already on the channel");
      selected.remove(id);
    } else {
      if (index >= 0 && ids.length == 0) {
        final flow = preview.building.drainage;
        final node = flow?.nodes?.find(n -> n.surveyId == id);
        if (node == null) return Err("Choose a point on the finished terrain");
        if (node.channel || node.assigned) return Err("Choose a start without an outlet or outgoing channel");
      }
      selected.push(id);
    }
    return change(selected);
  }

  public function back():Result<DrainageEdit, String> return change(ids.slice(0, -1));
  public function clear():Result<DrainageEdit, String> return change([]);

  function change(selected:Array<String>):Result<DrainageEdit, String> {
    final site = base.building.terrain;
    if (site == null) return Err("Missing survey");
    final paths = channels(base);
    if (index >= 0) {
      if (selected.length >= 2) {
        if (existing) paths[index] = selected.join(" ");
        else paths.push(selected.join(" "));
      }
      else if (existing) paths.splice(index, 1);
      else return Ok(new DrainageEdit(base, base, index, selected));
    }
    final plan = try Authoring.foundationOption(base, site.id, index < 0 ? "drainOutlets" : "drainChannels",
      Text(index < 0 ? selected.join(" ") : paths.join("; ")));
    return Ok(new DrainageEdit(base, plan, index, selected));
  }
}
