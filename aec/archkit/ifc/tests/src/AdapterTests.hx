import archkit.Plan;
import bimkit.geometry.LiveModel;
import std.text.StringBuilder;

@:test function riverside():Void {
  final plan = Plan.load(Embed.text("../../../examples/house.hxon")).unwrap();
  final live = new LiveModel(plan.building);
  final data = live.model.exportIfc();
  LiveSmoke.run(plan, live, data);
  live.close();
  final expected = [
    "IFCWALL" => 37,
    "IFCSLAB" => 13,
    "IFCWINDOW" => 2,
    "IFCDOOR" => 2,
    "IFCRELVOIDSELEMENT" => 4,
    "IFCRELFILLSELEMENT" => 4,
    "IFCSPACE" => 13
  ];
  for (item => count in expected) if (data.split("=" + item + "(").length - 1 != count)
    throw new Exception("Unexpected IFC count for " + item);
}

/** One isolated room grows. Its west wall and the other 996 walls retain their inputs. */
@:test function thousandWallEdit():Void {
  final source = new StringBuilder();
  source.append('Building "Campus" #1 { exterior="a" assembly "Wall" #a { layer "Core" #b { thickness=200mm } }');
  source.append('level "Ground" #2 { elevation=0m height=3m ');
  for (i in 0...250)
    source.append('space "Room $i" #c$i { use="office" x=${i*6}m width=4m depth=4m }\n');
  source.append("}}");
  final initial = Plan.load(source.toString()).unwrap();
  final edited = initial.setLength("c0", "width", 4500).unwrap();
  final before = new bimkit.geometry.GeometryIndex(initial.building);
  final after = new bimkit.geometry.GeometryIndex(edited.building);
  final walls = edited.building.storeys[0].walls;
  var changed = 0;
  for (wall in walls) if (!after.same(before, wall.id)) changed++;
  if (walls.length != 1000
    || changed != 3) throw new Exception('Expected 3/1000 changed walls, got $changed/${walls.length}');
}

@:test function structuralTransactions():Void {
  final blank = archkit.Authoring.template("Empty").unwrap();
  final live = new LiveModel(blank.building);
  final model = live.model;
  final ground = live.element("10");
  final first = archkit.Authoring.room(blank, "10", 0, 0, 6000, 4000).unwrap();
  live.apply(first.building);
  final panel = live.element("slab-a1");
  final room = live.element("a1");
  final original = model.exportIfc();
  final split = archkit.Authoring.partition(first, "a1", true, 3000).unwrap();
  live.apply(split.building);
  final wall = split.levels[0].walls.filter(w -> w.neighbor != "")[0];
  final partition = live.element(wall.id);
  final door = archkit.Authoring.opening(split, wall.id, "door", 400, 900, 2000).unwrap();
  final host = door.levels[0].walls.filter(w -> w.openings.length > 0)[0];
  final both = archkit.Authoring.opening(door, host.id, "window", 1800, 1300, 1000, 800).unwrap();
  final prior = model.exportIfc();
  var rejected = false;
  try live.apply(both.building, _ -> {
    throw new Exception("rollback");
  })
    catch (e:Exception) rejected = e.message == "rollback";
  if (!rejected || model.exportIfc() != prior || live.building != split.building)
    throw new Exception("Structural projection leaked");
  live.apply(both.building);
  final lower = model.exportIfc();
  if (host.id != wall.id || live.element(wall.id) != partition)
    throw new Exception("Placing openings replaced the partition");
  final reopened = new LiveModel(archkit.Plan.load(both.binding.document.source).unwrap().building);
  final restored = LiveSmoke.identities(reopened.model.exportIfc());
  reopened.close();
  for (id in LiveSmoke.identities(prior)) if (!restored.contains(id))
    throw new Exception("Lost product identity after reopening " + id);
  final instance = live.element(host.openings[0].id);
  final upper = archkit.Authoring.storey(both, "10", true).unwrap();
  live.apply(upper.building);
  final upperIfc = model.exportIfc();
  if (live.element("a1") != room || live.element("10") != ground || live.element("slab-a1") != panel
    || live.element(host.openings[0].id) != instance) throw new Exception("Existing identity changed");
  if (!model.undo() || model.exportIfc() != lower || !model.redo() || model.exportIfc() != upperIfc)
    throw new Exception("Storey history mismatch");
  rejected = false;
  try live.apply(blank.building, _ -> {
    throw new Exception("rollback");
  })
    catch (e:Exception) rejected = e.message == "rollback";
  if (!rejected || model.exportIfc() != upperIfc || live.building != upper.building)
    throw new Exception("Structural deletion leaked");
  live.apply(both.building);
  live.apply(door.building);
  final oneDoor = model.exportIfc();
  live.apply(split.building);
  final noDoor = model.exportIfc();
  if (live.element(wall.id) != partition || noDoor != prior) throw new Exception("Host changed on removal");
  if (!model.undo() || model.exportIfc() != oneDoor || !model.redo() || model.exportIfc() != noDoor)
    throw new Exception("Opening history mismatch");
  live.apply(first.building);
  if (LiveSmoke.identities(model.exportIfc()).join(",") != LiveSmoke.identities(original).join(",")
    || model.cad.allDefinitions().length != 0 || live.element("slab-a1") != panel)
    throw new Exception("Recreated products mismatch");
  live.apply(blank.building);
  if (live.element("10") != ground || model.exportIfc().contains("=IFCSPACE(")) throw new Exception("Room not removed");
  live.close();
}

@:test function compoundFootprint():Void {
  final blank = archkit.Authoring.template("Empty").unwrap();
  final base = archkit.Authoring.room(blank, "10", 0, 0, 6000, 3000).unwrap();
  final live = new LiveModel(base.building);
  final room = live.element("a1"), floor = live.element("slab-a1");
  final original = live.model.exportIfc();
  final extended = archkit.Authoring.extend(base, "a1", 0, 3000, 2000, 2000).unwrap();
  live.apply(extended.building);
  final data = live.model.exportIfc();
  if (data.split("=IFCSPACE(").length != 2 || data.split("=IFCSLAB(").length != 3
    || data.split("=IFCWALL(").length != 7 || live.element("a1") != room || live.element("slab-a1") != floor)
    throw new Exception("Compound room identity or quantities");
  if (!live.model.undo() || live.model.exportIfc() != original || !live.model.redo() || live.model.exportIfc() != data)
    throw new Exception("Extension history");
  final reopened = new LiveModel(Plan.load(extended.binding.document.source).unwrap().building);
  if (LiveSmoke.identities(data).join(",") != LiveSmoke.identities(reopened.model.exportIfc()).join(","))
    throw new Exception("Reopened room identities");
  reopened.close();
  live.close();
}
