package materia.bim.ui;

import app.core.editor.SceneHierarchyProvider;
import app.core.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.core.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.bim.core.Building;
import materia.bim.core.Wall;
import haxeon.ui.icons.IconName;

/**
 * Semantic tree grouping provider for architecture (HXON) scenes:
 * Storeys -> Spaces -> Slabs & Walls -> Openings & derived parts,
 * plus building-level Roofs, Stairs, Structure and Services groups.
 */
class ArchitectureHierarchy implements SceneHierarchyProvider {

  public function new(final buildingProvider:() -> Null<Building>, final servicesProvider:() -> Null<ServiceRoutes>) {}

  public function build(objectIds:Array<String>, labelOf:(String) -> String):Null<SceneHierarchySnapshot> {
    final building = buildingProvider();
    if (building == null) return null;

    final groups:Map<String, SceneHierarchyGroup> = [];
    final children:Map<String, Array<String>> = [];
    final parents:Map<String, String> = [];
    final shortLabels:Map<String, String> = [];
    final rootOrder:Array<String> = [];

    final available:Map<String, Bool> = [];
    for (id in objectIds) available.set(id, true);

    // Index derived objects by their base host ID (the part between "hxon:" and ":derived:").
    final derivedByHost:Map<String, Array<String>> = [];
    for (id in objectIds) {
      if (!id.startsWith("hxon:")) continue;
      final pair = id.removePrefix("hxon:").splitOnce(":derived:");
      if (pair == null) continue;
      final hostId = pair.before;
      var list = derivedByHost.get(hostId);
      if (list == null) {
        list = [];
        derivedByHost.set(hostId, list);
      }
      list.push(id);
    }

    function ensureGroup(key:String, label:String, path:String, parent:String, kind:String, icon:IconName,
        expanded:Bool = false):Void {
      if (groups.exists(key)) return;
      groups.set(key, {
        label: label,
        path: path,
        kind: kind,
        icon: icon,
        defaultExpanded: expanded,
        unitLabel: "elements"
      });
      children.set(key, []);
      if (parent == "scene") {
        rootOrder.push(key);
      } else {
        parents.set(key, parent);
        var list = children.get(parent);
        if (list == null) {
          list = [];
          children.set(parent, list);
        }
        list.push(key);
      }
    }

    function attach(objectId:String, parent:String, ?shortLabel:String):Bool {
      if (!available.exists(objectId) || parents.exists(objectId)) return false;
      if (parent == "scene") {
        rootOrder.push(objectId);
      } else {
        parents.set(objectId, parent);
        var list = children.get(parent);
        if (list == null) {
          list = [];
          children.set(parent, list);
        }
        list.push(objectId);
      }
      if (shortLabel != null && shortLabel != "") shortLabels.set(objectId, shortLabel);
      return true;
    }

    function derivedLeafLabel(objectId:String):String {
      final full = labelOf(objectId);
      return full.splitOnceLast(" / ")?.after ?? full;
    }

    function attachDerived(hostRawId:String, parent:String, ?labelFn:(String) -> Null<String>):Void {
      final list = derivedByHost.get(hostRawId);
      if (list == null) return;
      for (id in list) {
        final suffix = id.removePrefix("hxon:" + hostRawId + ":derived:");
        final explicit = labelFn != null ? labelFn(suffix) : null;
        attach(id, parent, explicit ?? derivedLeafLabel(id));
      }
    }

    /** Groups the panels of a wall's cabinet runs by cabinet; `attachDerived` then leaves them where they are. */
    function cabinetParts(wall:Wall, parent:String, path:String):Void {
      final ids = derivedByHost.get(wall.id);
      if (ids == null) return;
      for (run in wall.allCabinetRuns()) {
        final prefix = "hxon:" + wall.id + ":derived:" + run.id + "/cabinet/";
        for (id in ids) {
          if (!id.startsWith(prefix)) continue;
          final pair = id.removePrefix(prefix).splitOnce("/");
          if (pair == null || pair.before == "") continue;
          final number = pair.before;
          final idx = Int.parse(number).unwrapOr(0);
          final slotLabel = if (idx >= 1 && idx <= run.slots.length && run.slots[idx - 1].label != "") {
            run.slots[idx - 1].label;
          } else {
            (run.isWallRun() ? "Wall cabinet " : "Cabinet ") + number;
          };
          final group = "arch:cabinet:" + run.id + ":" + number;
          ensureGroup(group, slotLabel, path + "/" + slotLabel, parent, "Cabinet", IconName.Hierarchy);
          attach(id, group, derivedLeafLabel(id));
        }
      }
    }

    function roomParts(room:String, parent:String, path:String):Void {
      final ids = derivedByHost.get(room);
      if (ids == null) return;
      for (kind in ["finish", "skirting", "ceiling"]) {
        final pieces = ids.filter(id -> id.contains(":derived:" + kind + "-"));
        if (pieces.length == 0) continue;
        final name = if (kind == "finish") "Floor finish" else if (kind == "ceiling") "Ceiling" else "Skirting";
        if (pieces.length == 1) {
          attach(pieces[0], parent, name);
        }
        else {
          final group = "arch:" + kind + ":" + room;
          ensureGroup(group, name, path + "/" + name, parent, name, IconName.Grid);
          for (i in 0...pieces.length) attach(pieces[i], group, name + " " + (i + 1));
        }
      }
    }

    final site = building.terrain;
    if (site != null) {
      attach("hxon:" + site.id, "scene", building.earthworks?.label() ?? "Existing terrain");
      final work = building.earthworks;
      if (work != null && work.wallFaces.length > 0)
        attach("hxon:" + site.id + ":derived:retaining", "hxon:" + site.id, "Retaining walls");
    }

    // 1. Storeys -> Spaces -> Slabs & Walls (+ openings & derived)
    for (storey in building.storeys) {
      final storeyKey = "arch:storey:" + storey.id;
      final spaceNames:Map<String, String> = [];
      final roomNames = materia.arch.RoomNames(storey);
      for (space in storey.spaces) spaceNames.set(space.id, roomNames.label(space));

      var hasStoreyItems = false;
      function ensureStorey():Void {
        if (!hasStoreyItems) {
          hasStoreyItems = true;
          ensureGroup(storeyKey, storey.label, storey.label, "scene", "Storey", IconName.Building, true);
        }
      }

      for (deck in storey.decks) {
        ensureStorey();
        attach("hxon:" + deck.id, storeyKey, deck.label);
        if (deck.framed()) {
          final group = "arch:guard:" + deck.id;
          ensureGroup(group, "Railing", storey.label + "/" + deck.label + "/Railing", "hxon:" + deck.id, "Railing",
            IconName.Grid);
          for (p in deck.parts) {
            if (p.id.contains(":derived:guard-"))
              attach("hxon:" + p.id, group, derivedLeafLabel("hxon:" + p.id));
          }
        }
        attachDerived(deck.id, "hxon:" + deck.id);
      }
      for (room in storey.polygons) {
        ensureStorey();
        attach("hxon:" + room.id, storeyKey, room.label);
        roomParts(room.id, "hxon:" + room.id, storey.label + "/" + room.label);
        for (part in room.parts) {
          if (!part.floor) {
            attach("hxon:" + part.id, "hxon:" + room.id, part.label);
            for (o in part.openings) {
              attach("hxon:" + o.id, "hxon:" + part.id, o.label);
              attachDerived(o.id, "hxon:" + o.id);
            }
          }
        }
      }
      final raft = building.raft;
      if (raft != null && raft.spec.level == storey.id && available.exists("hxon:" + raft.id)) {
        ensureStorey();
        attach("hxon:" + raft.id, storeyKey, "Raft foundation");
        for (part in building.raftEdge) attach("hxon:" + part.id, "hxon:" + raft.id, part.label);
      }
      final strip = building.foundation;
      if (strip != null && strip.spec.level == storey.id && available.exists("hxon:" + strip.id)) {
        ensureStorey();
        attach("hxon:" + strip.id, storeyKey, "Strip foundation");
      }
      for (space in storey.spaces) {
        final spaceLabel = spaceNames.get(space.id) ?? space.label;
        final spaceKey = "arch:space:" + storey.id + ":" + space.id;
        final spacePath = storey.label + "/" + spaceLabel;
        var spaceCreated = false;
        function ensureSpace():Void {
          ensureStorey();
          if (!spaceCreated) {
            spaceCreated = true;
            ensureGroup(spaceKey, spaceLabel, spacePath, storeyKey, "Space", IconName.Grid, false);
          }
        }

        for (panel in storey.slabs) {
          if (panel.space.id != space.id) continue;
          final slabId = "hxon:" + panel.id;
          final derived = derivedByHost.get(panel.id);
          final hasMain = available.exists(slabId);
          final hasDerived = derived != null && derived.length > 0;
          if (!hasMain && !hasDerived) continue;
          ensureSpace();
          final suffix = panel.space.parts.length > 1 ? " #" + panel.part.id : "";
          final slabLabel = "Floor" + suffix;
          if (hasMain) {
            attach(slabId, spaceKey, slabLabel);
            attachDerived(panel.id, slabId, suffixId -> suffixId == "foundation" ? "Drilled slab" : null);
          } else {
            attachDerived(panel.id, spaceKey, suffixId -> suffixId == "foundation" ? "Drilled slab" : null);
          }
        }

        if (derivedByHost.exists(space.id)) {
          ensureSpace();
          roomParts(space.id, spaceKey, spacePath);
        }
        for (wall in storey.walls) {
          if (wall.owner != space.id) continue;
          final wallId = "hxon:" + wall.id;
          final derived = derivedByHost.get(wall.id);
          var hasOpenings = false;
          for (opening in wall.openings) {
            if (available.exists("hxon:" + opening.id)) {
              hasOpenings = true;
              break;
            }
          }
          if (!available.exists(wallId) && !hasOpenings && (derived == null || derived.length == 0)) continue;
          ensureSpace();
          final wallLabel = formatWallLabel(wall, spaceNames);
          var wallParent = spaceKey;
          if (available.exists(wallId)) {
            attach(wallId, spaceKey, wallLabel);
            wallParent = wallId;
          }
          for (opening in wall.openings) {
            final openingId = "hxon:" + opening.id;
            final openingLabel = opening.label + " " + opening.kind;
            var openingParent = wallParent;
            if (available.exists(openingId)) {
              attach(openingId, wallParent, openingLabel);
              openingParent = openingId;
            }
            attachDerived(opening.id, openingParent, suffixId -> switch suffixId {
              case "frame": "Frame";
              case "trim":
                if (opening.lintelHeight == 0)
                  "Sill" else if (opening.sillThickness == 0) "Lintel" else "Sill & lintel";
              default: null;
            });
          }
          cabinetParts(wall, wallParent, spacePath + "/" + wallLabel);
          attachDerived(wall.id, wallParent, null);
        }
      }

      // Standalone walls not owned by a space.
      for (wall in storey.walls) {
        if (wall.owner != "") continue;
        final wallId = "hxon:" + wall.id;
        final derived = derivedByHost.get(wall.id);
        var hasOpenings = false;
        for (opening in wall.openings) {
          if (available.exists("hxon:" + opening.id)) {
            hasOpenings = true;
            break;
          }
        }
        if (!available.exists(wallId) && !hasOpenings && (derived == null || derived.length == 0)) continue;
        ensureStorey();
        var wallParent = storeyKey;
        if (available.exists(wallId)) {
          attach(wallId, storeyKey, wall.label);
          wallParent = wallId;
        }
        for (opening in wall.openings) {
          final openingId = "hxon:" + opening.id;
          final openingLabel = opening.label + " " + opening.kind;
          var openingParent = wallParent;
          if (available.exists(openingId)) {
            attach(openingId, wallParent, openingLabel);
            openingParent = openingId;
          }
          attachDerived(opening.id, openingParent, suffixId -> switch suffixId {
            case "frame": "Frame";
            case "trim":
              if (opening.lintelHeight == 0) "Sill" else if (opening.sillThickness == 0) "Lintel" else "Sill & lintel";
            default: null;
          });
        }
        cabinetParts(wall, wallParent, storey.label + "/" + wall.label);
        attachDerived(wall.id, wallParent, null);
      }
      for (frame in building.serviceFrames) {
        if (frame.level == storey.id && derivedByHost.exists(frame.id)) {
          ensureStorey();
          final key = "arch:service-frame:" + frame.id;
          ensureGroup(key, frame.label, storey.label + "/" + frame.label, storeyKey, "Group", IconName.Hierarchy,
            false);
          attachDerived(frame.id, key, null);
        }
      }
      for (box in building.serviceBoxes) {
        if (box.level == storey.id) {
          ensureStorey();
          attach("hxon:" + box.id, storeyKey, box.label);
        }
      }
    }

    // 2. Roofs (+ cassettes)
    if (building.roofs.length > 0) {
      final roofsKey = "arch:roofs";
      var roofsCreated = false;
      for (roof in building.roofs) {
        final roofId = "hxon:" + roof.spec.id;
        final derived = derivedByHost.get(roof.spec.id);
        if (!available.exists(roofId) && (derived == null || derived.length == 0)) continue;
        if (!roofsCreated) {
          roofsCreated = true;
          ensureGroup(roofsKey, "Roofs", "Roofs", "scene", "Group", IconName.Hierarchy, false);
        }
        var roofParent = roofsKey;
        if (available.exists(roofId)) {
          attach(roofId, roofsKey, roof.spec.label);
          roofParent = roofId;
        }
        if (derived != null) {
          for (id in derived) {
            final suffix = id.removePrefix("hxon:" + roof.spec.id + ":derived:");
            if (suffix.startsWith("cassette/")) {
              final pair = suffix.removePrefix("cassette/").splitOnce("/");
              if (pair != null && pair.before != "") {
                final idx = pair.before;
                final cassetteKey = "arch:cassette:" + roof.spec.id + ":" + idx;
                ensureGroup(cassetteKey, "Cassette " + idx, "Roofs/" + roof.spec.label + "/Cassette " + idx,
                  roofParent, "Group", IconName.Hierarchy, false);
                attach(id, cassetteKey, derivedLeafLabel(id));
                continue;
              }
            }
            attach(id, roofParent, derivedLeafLabel(id));
          }
        }
      }
    }

    // 3. Stairs (+ railings/glass/timber)
    if (building.stairs.length > 0) {
      final stairsKey = "arch:stairs";
      var stairsCreated = false;
      for (stair in building.stairs) {
        final stairId = "hxon:" + stair.spec.id;
        final derived = derivedByHost.get(stair.spec.id);
        if (!available.exists(stairId) && (derived == null || derived.length == 0)) continue;
        if (!stairsCreated) {
          stairsCreated = true;
          ensureGroup(stairsKey, "Stairs", "Stairs", "scene", "Group", IconName.Hierarchy, false);
        }
        var stairParent = stairsKey;
        if (available.exists(stairId)) {
          attach(stairId, stairsKey, stair.spec.label);
          stairParent = stairId;
        }
        attachDerived(stair.spec.id, stairParent, suffixId -> switch suffixId {
          case "glass": "Glass panels";
          case "timber": "Timber balusters";
          case "rail": stair.spec.railing.railMaterial + " railing";
          default: null;
        });
      }
    }

    // 4. Structure (beams & columns)
    if (building.beams.length > 0 || building.columns.length > 0) {
      final structureKey = "arch:structure";
      var structureCreated = false;
      function ensureStructure():Void {
        if (!structureCreated) {
          structureCreated = true;
          ensureGroup(structureKey, "Structure", "Structure", "scene", "Group", IconName.Hierarchy, false);
        }
      }
      for (beam in building.beams) {
        final id = "hxon:" + beam.spec.id;
        if (!available.exists(id)) continue;
        ensureStructure();
        attach(id, structureKey, beam.spec.label + " beam");
      }
      for (col in building.columns) {
        final id = "hxon:" + col.id;
        if (!available.exists(id)) continue;
        ensureStructure();
        attach(id, structureKey, col.label + " column");
        attachDerived(col.id, id, suffix -> suffix == "pad" ? "Pad footing" : null);
      }
    }

    // 5. Services: each run with its points. A point that several runs share is in the first one.
    final services = servicesProvider();
    if (services != null) {
      final all = "arch:services";
      ensureGroup(all, "Services", "Services", "scene", "Group", IconName.Hierarchy);
      for (s in services.segments) {
        final run = "arch:service:" + s.id;
        ensureGroup(run, s.label, "Services/" + s.label, all, "Service run", IconName.Hierarchy);
        attach(ServiceRouteGeometry.pointId(s.a), run, s.a.label);
        attach(ServiceRouteGeometry.segmentId(s), run, s.system + " " + s.diameter + " mm");
        attach(ServiceRouteGeometry.pointId(s.b), run, s.b.label);
      }
      for (p in services.points) attach(ServiceRouteGeometry.pointId(p), all, p.label);
    }

    return {
      groups: groups,
      children: children,
      parents: parents,
      shortLabels: shortLabels,
      rootOrder: rootOrder
    };
  }

  static function formatWallLabel(wall:Wall, spaceNames:Map<String, String>):String {
    if (wall.face == "") return wall.label;
    final next = wall.face.indexAfter(wall.face.startIndex());
    final face = wall.face.slice(wall.face.startIndex(), next).toUpperCase() + wall.face.slice(next) + " wall";
    if (wall.neighbor != "") {
      final neighborLabel = spaceNames.get(wall.neighbor);
      if (neighborLabel != null && neighborLabel != "") return face + " · " + neighborLabel;
    }
    return face;
  }
}
