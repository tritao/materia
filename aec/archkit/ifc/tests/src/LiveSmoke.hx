import archkit.Plan;
import bimkit.geometry.LiveModel;

class LiveSmoke {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception(message);
  }
  public static function identities(data:String):Array<String> {
    final ids:Array<String>= [];
    for (line in data.split("\n")) for (kind in [
      "IFCPROJECT",
      "IFCSITE",
      "IFCBUILDING",
      "IFCBUILDINGSTOREY",
      "IFCSPACE",
      "IFCWALL",
      "IFCSLAB",
      "IFCDOOR",
      "IFCWINDOW",
      "IFCOPENINGELEMENT",
      "IFCRELVOIDSELEMENT",
      "IFCRELFILLSELEMENT"
    ]) {
      final pieces = line.split("=" + kind + "('");
      if (pieces.length == 2) ids.push(kind + pieces[1].split("'")[0]);
    }
    ids.sort((a, b) -> a < b ? -1 : a > b ? 1 : 0);
    return ids;
  }
  public static function run(p:Plan, live:LiveModel, before:String):Void {
    final model = live.model;
    check(!model.undo(), "Initial construction leaked into undo history");
    final front = live.element("c1");
    final door = live.element("d1");
    final original = front.shape().volume();
    final originalAlong = model.relationship(door.id).along;
    check(identities(before).length == 84, "Incomplete IFC identity check");
    check(before.contains("IFCPROJECT('1UJ4kuy3EzfZMdfXw4zG_t'") && before.contains("IFCSITE('0NhT$y0H2ZrC5YX0HCqhP0'"),
      "Riverside project or site GUID changed");
    final revised = p.setLength("a1", "width", 6500).unwrap().setLength("e02", "thickness", 100).unwrap()
      .setLength("d1", "along", 1000).unwrap().setLength("d2", "width", 1700).unwrap()
      .setLength("10", "height", 3500).unwrap().setLength("20", "slab", 250).unwrap();
    var fail = true;
    final hook = model.cad.addBeforeRecomputeHook(() -> {
      if (fail) {
        fail = false;
        throw new Exception("Injected failure");
      }
    });
    var rolledBack = false;
    try live.apply(revised.building) catch (error:Exception) rolledBack = error.message == "Injected failure";
    _ = model.cad.removeBeforeRecomputeHook(hook);
    check(rolledBack && !fail && live.building == p.building && model.exportIfc() == before
      && front.shape().volume() == original,
      "Failed recompute did not roll back");
    live.apply(revised.building);
    final after = model.exportIfc();
    final current = identities(after);
    final reopened = new LiveModel(Plan.load(revised.binding.document.source).unwrap().building);
    check(identities(reopened.model.exportIfc()).join("|") == current.join("|"), "Reopened IFC identities");
    reopened.close();
    for (id in identities(before)) check(current.contains(id), "IFC identity changed " + id);
    check(current.length == identities(before).length + 1, "Expected new partition");
    check(model.cad.element(front.id) == front, "Wall replaced");
    // A changed host thickness rebuilds its joinery definition. Resolve the new instance by source ID.
    final updatedDoor = live.element("d1");
    check(model.relationship(updatedDoor.id).along == 1160, "Incorrect door offset");
    check(model.wallRole(front.id).length == 6660 && front.shape().volume() != original, "Wall resize failed");
    check(model.undo() && live.building == p.building && model.exportIfc() == before, "Undo failed");
    check(live.element("d1") == door, "Undo did not restore original door");
    var cancelled = false;
    try live.apply(revised.building, _ -> {
      throw new Exception("Rejected projection");
    })
      catch (error:Exception) cancelled = error.message == "Rejected projection";
    check(cancelled && live.building == p.building && live.element("c1") == front && model.exportIfc() == before,
      "Rejected projection leaked a change");
    check(model.redo() && live.building == revised.building && model.exportIfc() == after, "Redo failed");
    live.apply(p.building);
    // Rebuilding joinery allocates fresh internal STEP numbers, unlike replaying the same undo entry.
    final restored = model.exportIfc();
    check(identities(restored).join("|") == identities(before).join("|"),
      "Removing generated partition changed IFC identities");
    check(front.shape().volume() == original && model.relationship(live.element("d1").id).along == originalAlong,
      "Removing generated partition did not restore wall and door geometry");
    check(model.undo() && model.exportIfc() == after, "Undo removal failed");
    live.apply(Plan.load(p.binding.document.source.replace("slab = 200mm", "slab = 0mm")).unwrap().building);
    check(!model.exportIfc().contains("=IFCSLAB(") && live.element("c1") == front, "Slab removal");
    check(model.undo() && model.exportIfc() == after, "Undo structural removal");
    println("Live edits, rollback, IFC identities, undo, redo and structural removal passed");
  }
}
