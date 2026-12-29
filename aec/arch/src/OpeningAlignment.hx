package materia.arch;

import materia.arch.BuildingRoomInput.OpeningAlignmentInput;
import materia.arch.DrivingDimension.DimensionReference;
import materia.bim.core.Wall;
import std.json.Json;

private typedef Location = {level:String, wall:Wall, index:Int}

/** Directed feature offsets in building coordinates. Each target has one driver,
    independent of the order of the storeys and of the active underlay. */
class OpeningAlignment {
  internal static function active(input:BuildingInput):Bool
    return input.level.exists(l -> l.openingAlign.length > 0);

  public static function find(plan:Plan, target:String):Null<OpeningAlignmentInput> {
    for (level in plan.binding.value.level) {
      for (link in level.openingAlign) {
        if (link.target == target) return link;
      }
    }
    return null;
  }

  public static function driverSide(link:OpeningAlignmentInput):String
    return link.driverSide == "" ? link.header.labels[0] : link.driverSide;

  internal static function text(id:String, target:String, driver:String, side:String,
      driverSide:String = "", offset:Float = 0):String {
    final feature = driverSide == "" ? "" : ' driverSide = ${Json.print(Text(driverSide))}';
    return 'openingAlign ${Json.print(Text(side))} #$id { target = ${Json.print(Text(target))} driver = ${Json.print(Text(driver))}$feature offset = ${offset}mm }';
  }

  public static function captureGap(plan:Plan, target:String, driver:String):Result<Plan, String> {
    for (level in plan.levels) {
      for (wall in level.walls) {
        final a = wall.openings.find(cut -> cut.id == driver);
        final b = wall.openings.find(cut -> cut.id == target);
        if (a != null && b != null) return gap(plan, target, driver, b.along - a.along - a.width);
      }
    }
    return Err("Choose openings on one wall");
  }

  public static function gap(plan:Plan, target:String, driver:String, mm:Float):Result<Plan, String> {
    if (!Math.isFinite(mm) || mm < 0 || mm > 2147483647.0
      || mm != Math.fround(mm)) {
      return Err("Enter a whole millimetre gap");
    }
    if (!plan.levels.exists(l -> l.walls.exists(w -> w.openings.exists(o -> o.id == target)
      && w.openings.exists(o -> o.id == driver)))) {
      return Err("Choose openings on one wall");
    }
    final existing = find(plan, target);
    if (existing != null) {
      if (!isGap(existing, driver)) return Err('Release the existing driver of #$target first');
      return DrivingDimension.setOffset(plan, try Plan.identity(existing.header), mm);
    }
    return insert(plan, target, driver, "start", "end", mm);
  }

  public static function isGap(link:OpeningAlignmentInput, driver:String):Bool
    return link.driver == driver && link.header.labels[0] == "start" && driverSide(link) == "end";

  static function insert(plan:Plan, target:String, driver:String, side:String, feature:String,
      offset:Float):Result<Plan, String> {
    final level = plan.levels.find(l -> l.walls.exists(w -> w.openings.exists(o -> o.id == target)));
    if (level == null) return Err("Select a door or window");
    final parent = plan.binding.document.byId(level.id);
    if (parent == null) return Err("Missing follower storey");
    final source = text(Authoring.allocator(plan)(), target, driver, side, feature, offset);
    return plan.edited(try plan.binding.restructure([Insert(parent, source)]));
  }

  public static function link(plan:Plan, target:String, driver:String, side:String = "centre"):Result<Plan, String> {
    final existing = find(plan, target);
    var binding = plan.binding;
    if (existing != null) {
      if (existing.driverSide != "") return Err("Release the dimension before changing its references");
      final id = try Plan.identity(existing.header);
      if (existing.driver != driver) {
        final field = binding.document.byId(id)?.field("driver");
        if (field == null) return Err("Missing opening driver");
        binding = try binding.edit([{field: field, value: Text(driver)}]);
      }
      if (existing.header.labels[0] != side) {
        final block = binding.document.byId(id);
        if (block == null) return Err("Missing opening alignment");
        binding = try binding.restructure([Rename(block, 0, side)]);
      }
    } else {
      return insert(plan, target, driver, side, "", 0);
    }
    return binding == plan.binding ? Ok(plan) : plan.edited(binding);
  }

  public static function unlink(plan:Plan, target:String):Result<Plan, String> {
    final existing = find(plan, target);
    if (existing == null) return Ok(plan);
    return plan.constraints().release(try Plan.identity(existing.header));
  }

  public static function inset(feature:String, width:Int):Float
    return if (feature == "start") 0.0 else if (feature == "end") width else width / 2;

  static function origin(wall:Wall):Float return wall.vertical ? wall.y : wall.x;

  /** The solver is present only on edits, when all wall arrays are private
      to the proposal. Raw loads compare the exact positions without writing. */
  internal static function resolve(input:BuildingInput, hosts:Map<String, Array<Wall>>,
      solver:Null<OpeningConstraints>):Result<Void, String> {
    final locations = Map<String, Location>();
    for (level => walls in hosts) {
      for (wall in walls) {
        for (i in 0...wall.openings.length)
          locations.set(wall.openings[i].id, {level: level, wall: wall, index: i});
      }
    }
    final links:Array<DrivingDimension> = [];
    for (level in input.level) {
      for (link in level.openingAlign) {
        final id = try Plan.identity(link.header);
        final source = locations.get(link.driver);
        final target = locations.get(link.target);
        if (source == null || target == null || target.level != level.header.id)
          return Err('Check opening alignment #${link.target} to #${link.driver}. Unlink before deleting either opening');
        if (target.wall.vertical != source.wall.vertical) return Err("Choose parallel walls");
        if (target.level == source.level
          && (target.wall.id != source.wall.id || !isGap(link, link.driver) || link.offset.amount < 0)) {
          return Err("On one storey choose a non-negative gap between jambs on the same wall");
        }
        if (level.openingArray.exists(a -> a.members.contains(link.target))
          || level.lock.exists(l -> l.target == link.target && l.header.labels[0] != "opening")) {
          return Err('Release the position lock or array on #${link.target} first');
        }
        final features = ["start", "centre", "end"];
        final side = link.header.labels[0];
        if (!features.contains(side) || !features.contains(driverSide(link))) return Err("Choose start, centre or end");
        links.push(DrivingDimension(id, DimensionReference(link.driver, driverSide(link), link.driver),
          DimensionReference(link.target, side, link.target), link.offset.amount));
      }
    }
    for (step in try DrivingDimension.ordered(links)) {
      final source = locations.get(step.driver.objectId);
      final target = locations.get(step.target.objectId);
      if (source == null || target == null) return Err("Missing aligned opening");
      final driver = source.wall.openings[source.index];
      final follower = target.wall.openings[target.index];
      final station = origin(source.wall) + driver.along + inset(step.driver.feature, driver.width);
      final desired = step.desired(station) - origin(target.wall) - inset(step.target.feature, follower.width);
      if (!Math.isFinite(desired) || desired != Math.fround(desired))
        return Err('Dimension #${step.id} must place the jamb on a whole millimetre');
      if (desired < 0 || desired > target.wall.length - follower.width)
        return Err('Aligned opening #${follower.id} falls outside its wall');
      if (desired != follower.along) {
        if (solver == null) return Err('Opening #${follower.id} violates dimension #${step.id} from #${driver.id}');
        final offset = try solver.correct(follower.id, follower.width, follower.along, (desired).toInt());
        target.wall.openings[target.index] = follower.withAlong(offset);
      }
    }
    return Ok();
  }
}
