package materia.arch;

import materia.arch.BuildingRoomInput.LevelInput;
import materia.arch.BuildingRoomInput.SpaceInput;
import materia.bim.core.Assembly;
import materia.bim.core.Boundary;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.expression.Evaluator;
import std.schema.Quantity;

/** Scalar edits only. Any dependency outside space dimensions requires the normal decoder. */
internal class SpaceProjection {
  final base:Plan;
  public final assemblies = Map<String, Assembly>();
  public final edges = Map<String, Array<Boundary>>();
  public final walls = Map<String, Array<Wall>>();
  public final unchanged = Map<String, Storey>();
  public final spaces = Map<String, Space>();
  public private(set) var applied = false;

  public function new(base:Plan) this.base = base;

  /** Keep complete owner runs only when neither old nor new geometry can touch them.
      Include corner contact because generated exterior span IDs use adjacent part ends. */
  public function retain(id:String, rooms:Array<Space>):Void {
    final old = base.levels.find(l -> l.id == id);
    if (old == null) return;
    final changed = [for (room in rooms) if (!spaces.exists(room.id)) room];
    for (room in old.spaces) {
      if (!spaces.exists(room.id)) changed.push(room);
    }
    for (room in rooms) {
      if (!spaces.exists(room.id)) continue;
      if (changed.exists(s -> s.x <= room.east() && s.east() >= room.x
        && s.y <= room.north() && s.north() >= room.y)) {
        continue;
      }
      edges.set(room.id, []);
      walls.set(room.id, []);
    }
    for (edge in old.boundaries) {
      final kept = edges.get(edge.owner);
      kept?.push(edge);
    }
    for (wall in old.walls) {
      final kept = walls.get(wall.owner);
      kept?.push(wall);
    }
  }

  public function project(model:Evaluator):Null<BuildingInput> {
    if (base.building.stairs.length > 0) return null; // Rebuild uncut panels before subtracting openings.
    final dirty = Map<String, String>();
    for (key in model.evaluatedKeys()) {
      final owner = base.binding.owner(key);
      final id = owner?.id;
      if (id == null || owner == null || owner.kind != "space") return null;
      switch (key.splitOnceLast(".")?.after ?? key) {
        case "x", "y", "width", "depth": dirty.set(id, Plan.path(owner));
        default: return null;
      }
    }
    final input = base.binding.value;
    final levels:Array<LevelInput> = [];
    for (level in input.level) {
      final old = base.levels.find(l -> l.id == level.header.id);
      if (old == null) return null;
      for (panel in old.slabs) {
        if (panel.assembly != null) assemblies.set(panel.assembly.id, panel.assembly);
      }
      for (room in old.polygons) {
        final floor = room.parts[0];
        if (floor.assembly != null) assemblies.set(floor.assembly.id, floor.assembly);
      }
      for (deck in old.decks) {
        for (p in deck.parts) {
          if (p.assembly != null) assemblies.set(p.assembly.id, p.assembly);
        }
      }
      for (wall in old.walls) assemblies.set(wall.assembly.id, wall.assembly);
      var changed = false;
      for (room in old.spaces) {
        if (dirty.exists(room.id)) changed = true;
        else spaces.set(room.id, room);
      }
      if (!changed) {
        unchanged.set(old.id, old);
        levels.push(level);
        continue;
      }
      if (level.component.length > 0 || level.space.exists(s -> s.door.length > 0 || s.window.length > 0
        || s.servicePoint.length > 0 || s.serviceBox.length > 0 || s.component.length > 0
        || s.furniture.exists(f -> f.face != "" || f.after != null))) {
        return null;
      }
      final items:Array<SpaceInput> = [];
      for (s in level.space) {
        final id = s.header.id;
        if (id == null) return null;
        final prefix = dirty.get(id);
        if (prefix == null) {
          items.push(s);
          continue;
        }
        // The schema has already checked these four required or defaulted lengths.
        function length(name:String):Null<Quantity> {
          return switch model.resolve(prefix + "." + name) {
            case Ok(Number(n, d)): Quantity(n, d);
            default: null;
          };
        }
        final x = length("x");
        final y = length("y");
        final width = length("width");
        final depth = length("depth");
        if (x == null || y == null || width == null || depth == null) return null;
        items.push(SpaceInput(s.wallFinish, s.floorFinish, s.ceilingAssembly, s.ceilingHeight, s.skirtingAssembly,
          s.skirtingHeight, s.part, s.furniture, s.door, s.window, s.servicePoint, s.serviceBox, s.component, s.header,
          s.number, s.use, x, y, width, depth));
      }
      levels.push(LevelInput(level.component, level.mepCircuit, level.mepPipe, level.frameFixing,
        level.floorSupport, level.floorVoid,
        level.joistAxis, level.ceiling,
        level.polygonRoom, level.wallDistance, level.openingAlign, level.openingArray, level.align, level.note,
        level.dimension, level.lock,
        level.room, level.partition, level.header, level.elevation,
        level.height, level.slab, level.slabAssembly, level.floorProfile, level.joistSpacing, level.latticePattern,
        level.latticeDepth, level.braceSpacing,
        level.raftThickness, level.raftProjection, level.raftEdgeWidth, level.raftEdgeDrop, level.raftEdgeAssembly,
        level.raftExposure, level.padFootings,
        level.stripWidth, level.stripDepth,
        level.stripStepAxis, level.stripStepRun, level.stripStepRise, level.stripEmbedment, level.floorFoundation,
        items));
    }
    applied = true;
    return BuildingInput(input.northAngle, input.dimensionUnit, input.dimensionPrecision, input.dimensionMarker,
      input.dimensionTextHeight, input.use, input.component, input.servicePoint, input.serviceRun, input.mepCircuit,
      input.mepPipe, input.serviceFrame,
      input.serviceBox,
      input.circuit, input.ceilingHatch, input.terrain, input.doorType, input.windowType,
      input.header, input.exterior, input.partition, input.material, input.assembly, input.wall, levels, input.column,
      input.beam, input.section, input.elevation, input.sheet, input.schedule, input.roof, input.stair);
  }
}
