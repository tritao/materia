package materia.bim.ui;

import materia.arch.Plan;
import materia.bim.ui.RoomPresets.RoomPreset;
import std.document.Block;
import std.document.ImportResolver;

/** A service run, service point or cabinet run that goes by itself, and the scene key to select once it is gone. */
typedef RemovablePart = {
  final id:String;
  final kind:String;
  final next:String;
}

/** Internal document-loading, import-checking, edit-labeling, deletion, and selection helpers for `ArchitectureSession`. */
class ArchitectureDocumentOps {
  public static function fileImportResolver(path:Null<String>):Null<ImportResolver> {
    if (path == null || path.trim() == "") return null;
    return target -> std.fs.Files.readText(std.fs.Path.of(target)).mapErr(e -> '$e');
  }

  public static function loadPlan(source:String, sourcePath:Null<String>,
      extensions:Array<materia.arch.BuildingExtension>):Result<Plan, String> {
    final normalized = sourcePath == null || sourcePath.trim() == "" ? null : sourcePath.replace("\\", "/");
    final resolver = fileImportResolver(normalized);
    if (normalized == null || resolver == null) return Plan.load(source, extensions:);
    return Plan.loadWithImports(source, resolver, normalized, extensions:)
      .mapErr(error -> error.removePrefix(normalized + ": "));
  }

  public static function importedFilePaths(plan:Plan):Array<String> {
    final files = plan.binding.document.files;
    final result:Array<String> = [];
    for (i in 1...files.length) {
      final p = files[i].path;
      if (p != "" && !result.contains(p)) result.push(p);
    }
    return result;
  }

  public static function hasExternalImportChanges(plan:Plan):Bool {
    final files = plan.binding.document.files;
    for (i in 1...files.length) {
      final f = files[i];
      if (f.path == "") continue;
      switch std.fs.Files.readText(f.path) {
        case Ok(text) if (text != f.text): return true;
        default:
      }
    }
    return false;
  }

  /** Names a history entry after the one block it adds or deletes. */
  public static function editLabel(before:Plan, after:Plan):String {
    final added = firstMissing(after.binding.document.roots, before);
    final removed = firstMissing(before.binding.document.roots, after);
    if (added != null && removed == null) return "Add " + blockName(added);
    if (removed != null && added == null) return "Delete " + blockName(removed);
    return "Edit building";
  }

  static function firstMissing(blocks:Array<Block>, from:Plan):Null<Block> {
    for (block in blocks) {
      final id = block.id;
      if (id != null && from.binding.document.byId(id) == null) return block;
      final inner = firstMissing(block.children, from);
      if (inner != null) return inner;
    }
    return null;
  }

  static function blockName(block:Block):String return switch block.kind {
    case "space", "polygonRoom": "room";
    case "doorType": "door type";
    case "windowType": "window type";
    case "serviceRun": "service run";
    case "servicePoint": "service point";
    case "baseRun": "cabinets";
    default: block.kind;
  };

  /**
   * The service run, service point or cabinet run behind a scene key, or null for any other element. A wall stands for
   * the cabinets that it carries, and is then the `next` selection itself.
   */
  public static function removablePart(plan:Plan, key:String):Null<RemovablePart> {
    if (!key.startsWith("hxon:")) return null;
    final id = ArchitectureGeometry.sourceId(key);
    // Circuits and pipes derive routes of their own, which have no block to remove.
    final kind = plan.binding.document.byId(id)?.kind ?? "";
    if (kind == "serviceRun" || kind == "servicePoint") return {id: id, kind: kind, next: "scene"};
    for (level in plan.levels) {
      for (wall in level.walls) {
        for (run in wall.allCabinetRuns()) {
          if (run.id == id || key.startsWith("hxon:" + wall.id + ":derived:" + run.id + "/")) {
            return {id: run.id, kind: run.isWallRun() ? "wallRun" : "baseRun", next: "hxon:" + wall.id};
          }
        }
      }
      final wall = PlanHandles.cabinetHost(level, key);
      final run = wall?.cabinetRun;
      if (wall != null && run != null) return {id: run.id, kind: "baseRun", next: "hxon:" + wall.id};
    }
    return null;
  }

  /** Removes the part as one undoable edit and selects what is left of it. A refusal is reported in the plan. */
  public static function removePart(session:ArchitectureSession, part:RemovablePart):Bool {
    final plan = session.plan;
    if (!session.create(switch part.kind {
      case "serviceRun": materia.arch.ServiceEdit.removeRun(plan, part.id);
      case "servicePoint": materia.arch.ServiceEdit.removePointOrWaypoint(plan, part.id);
      default: materia.arch.CabinetEdit.remove(plan, part.id);
    })) {
      return false;
    }
    session.localRoom = "";
    _ = session.currentScene().select(part.next);
    return true;
  }

  /**
   * The authored element behind a selection that is no `removablePart` of its own, or why that selection cannot be
   * deleted by itself.
   */
  public static function deletable(plan:Plan, key:String, localRoom:String, simpleMode:Bool):Result<String, String> {
    if (key.startsWith("arch:space:")) return Ok(key.splitOnceLast(":")?.after ?? key);
    if (key.startsWith("arch:storey:"))
      return Err("Use " + (simpleMode ? "Structure" : "Modify") + ", Remove, Remove level to delete a level");
    if (key == "scene" && localRoom != "") return Ok(localRoom);
    if (!key.startsWith("hxon:")) return Err("Select an element to delete");
    final id = ArchitectureGeometry.sourceId(key);
    final part = key.removePrefix("hxon:").removePrefix(id);
    if (part != "" && (switch part {
      case ":derived:frame" | ":derived:trim" | ":derived:casing" | ":derived:threshold": false;
      default: true;
    })) {
      return Err("This part is generated. Select the element it belongs to, or change it in the Inspector");
    }
    for (level in plan.levels) {
      final panel = level.slabs.find(p -> p.id == id);
      if (panel != null) return Ok(panel.space.id);
      final wall = level.walls.find(w -> w.id == id);
      if (wall != null && !wall.independent()) {
        final room = level.spaces.find(s -> s.id == wall.owner);
        return Err("This wall belongs to " + (room == null ? "a room" : room.label)
          + ". Delete the room, or use Modify, Merge to join two rooms");
      }
    }
    return Ok(id);
  }

  /** Find which floor ID (or index) owns a newly selected scene key. */
  public static function floorForSelection(session:ArchitectureSession, selected:String):Null<String> {
    final plan = session.plan;
    if (selected.startsWith("arch:storey:")) return selected.removePrefix("arch:storey:");
    if (selected.startsWith("arch:space:")) {
      final split = selected.removePrefix("arch:space:").splitOnce(":");
      return split != null && split.before != "" ? split.before : null;
    }
    if (!selected.startsWith("hxon:")) return null;
    final id = ArchitectureGeometry.sourceId(selected);
    for (s in plan.building.stairs) {
      if (s.spec.id == id) return s.visible(plan.levels[session.floorIndex].id) ? null : s.spec.base;
    }
    final services = session.shownServices();
    if (services != null) {
      for (p in services.points) {
        if (p.id == id) return p.level;
      }
      for (s in services.segments) {
        if (s.id == id) return s.a.level;
      }
    }
    for (r in plan.building.roofs) {
      if (r.spec.id == selected.removePrefix("hxon:")) return r.spec.level;
    }
    for (b in plan.building.beams) {
      if (b.spec.id == id) return b.spec.level;
    }
    for (c in plan.building.columns) {
      if (c.id == id) return c.crosses(plan.levels[session.floorIndex]) ? null : c.base;
    }
    for (level in plan.levels) {
      if (materia.arch.PlanDrawing.contains(level, id)) return level.id;
    }
    return null;
  }

  /** Whether a stroke's extent is only the shake of a click: a few pixels, or one step of the snapping grid. */
  static function isClick(extent:Float, scale:Float):Bool
    return Math.abs(extent) <= 100 || Math.abs(extent) * scale < 6;

  /** The room that `stroke` draws with the active preset, or places where it was a click. */
  public static function presetRoom(plan:Plan, floorIndex:Int, roomPreset:RoomPreset, roomWidth:String,
      roomDepth:String, stroke:PlanCreation):Result<Plan, String> {
    final freeWidth = roomWidth == "";
    final freeDepth = roomDepth == "";
    final scale = stroke.frame.view.scale;
    final clicked = (!freeWidth || isClick(stroke.x - stroke.startX, scale))
      && (!freeDepth || isClick(stroke.y - stroke.startY, scale));
    final x = clicked && freeWidth ? stroke.startX + roomPreset.width : stroke.x;
    final y = clicked && freeDepth ? stroke.startY + roomPreset.depth : stroke.y;
    // The stroke itself explains a size that is mistyped or has no area.
    if (PlanCreation.dimension(roomWidth) < 0 || PlanCreation.dimension(roomDepth) < 0 || x == stroke.startX
      || y == stroke.startY) {
      return stroke.result();
    }
    final left = x.min(stroke.startX);
    final bottom = y.min(stroke.startY);
    final level = plan.levels[floorIndex];
    return materia.arch.Authoring.room(plan, level.id, left, bottom, x.max(stroke.startX) - left,
      y.max(stroke.startY) - bottom, {label: roomPreset.nameOn(level), use: roomPreset.use});
  }

  public static function needsFitScene(before:Plan, after:Plan):Bool {
    if (after.building.terrain?.id != before.building.terrain?.id
      || after.building.roofs.length != before.building.roofs.length
      || after.building.columns.length != before.building.columns.length
      || after.levels.length != before.levels.length) {
      return true;
    }
    return after.levels.exists(l -> {
      final old = before.levels.find(previous -> previous.id == l.id);
      return old == null || old.polygons.length != l.polygons.length || old.spaces.length != l.spaces.length
        || old.slabs.length != l.slabs.length || old.walls.length != l.walls.length;
    });
  }

  public static function applyFieldEdits(plan:Plan,
      changes:Array<{id:String, name:String, scalar:std.expression.Value}>):Result<Plan, String> {
    final edits:Array<{field:std.document.Field, value:std.expression.Value}> = [];
    for (change in changes) {
      final field = plan.binding.document.byId(change.id)?.field(change.name);
      if (field == null) return Err('Unknown field ${change.name} on #${change.id}.');
      edits.push({field: field, value: change.scalar});
    }
    return switch plan.binding.edit(edits) {
      case Err(error): Err(error);
      case Ok(binding): plan.edited(binding);
    };
  }
}
