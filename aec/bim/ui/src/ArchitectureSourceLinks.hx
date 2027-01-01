package materia.bim.ui;

import app.core.project.DocumentSessionSurface;
import std.schema.HxonSourceLinks;
import std.schema.HxonSourceLinks.HxonSourceLocation;

/** Internal bidirectional HXON `#id` / scene-record / source-line resolver for `ArchitectureSession`. */
class ArchitectureSourceLinks {
  public static function resolveBlockId(session:ArchitectureSession, rawId:String):Null<String> {
    final plan = session.plan;
    final clean = rawId.trim().removePrefix("#");
    if (clean == "") return null;
    final doc = plan.binding.document;
    if (doc.byId(clean) != null) return clean;
    final overrideId = plan.wallBlock(clean)?.id;
    if (overrideId != null) return overrideId;
    for (level in plan.levels) {
      for (panel in level.slabs) {
        if (panel.id == clean) {
          if (doc.byId(panel.part.id) != null) return panel.part.id;
          if (doc.byId(panel.space.id) != null) return panel.space.id;
        }
      }
      for (panel in level.ceilings) {
        if (panel.id == clean) {
          final src = panel.ceiling?.source;
          if (src != null && doc.byId(src) != null) return src;
        }
      }
      for (wall in level.walls) {
        if (wall.id == clean) {
          final blockId = plan.wallBlock(wall.id)?.id;
          if (blockId != null) return blockId;
          if (wall.owner != "" && doc.byId(wall.owner) != null) return wall.owner;
        }
      }
      for (polygon in level.polygons) {
        if (polygon.id == clean || polygon.parts.exists(p -> p.id == clean)) {
          if (doc.byId(polygon.id) != null) return polygon.id;
        }
      }
      for (space in level.spaces) {
        for (item in space.furniture) {
          if (item.bounds.id == clean) {
            if (doc.byId(space.id) != null) return space.id;
          }
        }
      }
    }
    final raft = plan.building.raft;
    if (raft != null && raft.id == clean && doc.byId(raft.spec.level) != null) return raft.spec.level;
    final strip = plan.building.foundation;
    if (strip != null && strip.id == clean && doc.byId(strip.spec.level) != null) return strip.spec.level;
    for (pad in plan.building.pads) {
      if (pad.id == clean && doc.byId(pad.column.id) != null) return pad.column.id;
    }
    final slash = clean.splitOnce("/");
    if (slash != null && slash.before != "" && slash.before != clean) {
      final head = resolveBlockId(session, slash.before);
      if (head != null) return head;
    }
    final colon = clean.splitOnce(":");
    if (colon != null && colon.before != "" && colon.before != clean) {
      final prefix = resolveBlockId(session, colon.before);
      if (prefix != null) return prefix;
    }
    final input = plan.binding.value;
    function matchMepId(blockId:Null<String>):Bool
      return blockId != null && blockId != "" && (clean == blockId || clean.startsWith(blockId + "_"));
    for (c in input.mepCircuit) {
      if (matchMepId(c.header.id)) return c.header.id;
    }
    for (p in input.mepPipe) {
      if (matchMepId(p.header.id)) return p.header.id;
    }
    for (lvl in input.level) {
      for (c in lvl.mepCircuit) {
        if (matchMepId(c.header.id)) return c.header.id;
      }
      for (p in lvl.mepPipe) {
        if (matchMepId(p.header.id)) return p.header.id;
      }
    }
    return null;
  }

  public static function resolveSceneRecordId(session:ArchitectureSession, recordId:String):Null<String> {
    final trimmed = recordId.trim();
    if (trimmed == "") return null;
    if (trimmed == "scene") {
      return session.localRoom == "" ? null : resolveBlockId(session, session.localRoom);
    }
    if (trimmed.startsWith("arch:storey:")) return resolveBlockId(session, trimmed.removePrefix("arch:storey:"));
    if (trimmed.startsWith("arch:space:")) {
      final id = trimmed.splitOnceLast(":")?.after ?? "";
      return resolveBlockId(session, id);
    }
    if (trimmed.startsWith("arch:cabinet:")) {
      final rest = trimmed.removePrefix("arch:cabinet:");
      return resolveBlockId(session, rest.splitOnce(":")?.before ?? rest);
    }
    if (trimmed.startsWith("arch:service-frame:"))
      return resolveBlockId(session, trimmed.removePrefix("arch:service-frame:"));
    if (trimmed.startsWith("arch:service:")) return resolveBlockId(session, trimmed.removePrefix("arch:service:"));
    if (trimmed.startsWith("arch:guard:")) return resolveBlockId(session, trimmed.removePrefix("arch:guard:"));
    if (trimmed.startsWith("arch:finish:")) return resolveBlockId(session, trimmed.removePrefix("arch:finish:"));
    if (trimmed.startsWith("arch:skirting:")) return resolveBlockId(session, trimmed.removePrefix("arch:skirting:"));
    if (trimmed.startsWith("arch:ceiling:")) return resolveBlockId(session, trimmed.removePrefix("arch:ceiling:"));
    if (trimmed.startsWith("arch:cassette:")) {
      final rest = trimmed.removePrefix("arch:cassette:");
      return resolveBlockId(session, rest.splitOnce(":")?.before ?? rest);
    }
    if (trimmed.startsWith("hxon:")) {
      final rest = trimmed.removePrefix("hxon:");
      final derived = rest.splitOnce(":derived:");
      if (derived != null) {
        final hostId = derived.before;
        final suffix = derived.after;
        for (level in session.plan.levels) {
          for (wall in level.walls) {
            if (wall.id == hostId) {
              for (run in wall.allCabinetRuns()) {
                if (suffix.startsWith(run.id + "/")) {
                  final resolvedRun = resolveBlockId(session, run.id);
                  if (resolvedRun != null) return resolvedRun;
                }
              }
            }
          }
        }
        return resolveBlockId(session, hostId);
      }
      return resolveBlockId(session, rest);
    }
    return resolveBlockId(session, trimmed);
  }

  public static function sourceLocation(session:ArchitectureSession, id:String):Null<HxonSourceLocation> {
    final resolved = resolveSceneRecordId(session, id);
    if (resolved == null) return null;
    return HxonSourceLinks.sourceLocation(session.plan.binding.document, resolved, session.sourcePath);
  }

  public static function selectElementForBlock(session:ArchitectureSession, docSession:DocumentSessionSurface,
      id:String):Bool {
    final plan = session.plan;
    final clean = id.trim().removePrefix("#");
    if (clean == "") return false;
    final directKey = "hxon:" + clean;
    if (docSession.sceneSurface.sceneObject(directKey) != null) {
      session.localRoom = "";
      final selected = docSession.sceneSurface.selectedId;
      if (!selected.startsWith("hxon:") || ArchitectureGeometry.sourceId(selected) != clean)
        _ = docSession.sceneSurface.select(directKey);
      return true;
    }
    final block = plan.binding.document.byId(clean);
    for (i in 0...plan.levels.length) {
      final level = plan.levels[i];
      if ((block == null || block.kind == "level") && level.id == clean) {
        session.showFloor(i);
        session.localRoom = "";
        _ = docSession.sceneSurface.select("scene");
        return true;
      }
      for (wall in level.walls) {
        if (wall.id == clean || plan.wallBlock(wall.id)?.id == clean) {
          session.showFloor(i);
          session.localRoom = "";
          final wallKey = "hxon:" + wall.id;
          if (docSession.sceneSurface.sceneObject(wallKey) != null) {
            _ = docSession.sceneSurface.select(wallKey);
            return true;
          }
          final derived = docSession.sceneSurface.records().find(r -> r.id.startsWith(wallKey + ":derived:"));
          if (derived != null) {
            _ = docSession.sceneSurface.select(derived.id);
            return true;
          }
        }
        for (run in wall.allCabinetRuns()) {
          if (run.id == clean || run.slots.exists(s -> s.id == clean)) {
            session.showFloor(i);
            session.localRoom = "";
            final cabPrefix = "hxon:" + wall.id + ":derived:" + run.id + "/";
            final cabRec = docSession.sceneSurface.records().find(r -> r.id.startsWith(cabPrefix));
            if (cabRec != null) {
              _ = docSession.sceneSurface.select(cabRec.id);
              return true;
            }
            if (docSession.sceneSurface.sceneObject("hxon:" + wall.id) != null) {
              _ = docSession.sceneSurface.select("hxon:" + wall.id);
              return true;
            }
          }
        }
      }
      final panel = level.slabs.find(p -> p.part.id == clean || p.space.id == clean);
      if (panel != null) {
        session.showFloor(i);
        session.localRoom = "";
        _ = docSession.sceneSurface.select("hxon:" + panel.id);
        return true;
      }
      for (ceiling in level.ceilings) {
        if (ceiling.ceiling?.source == clean) {
          session.showFloor(i);
          session.localRoom = "";
          if (docSession.sceneSurface.sceneObject("hxon:" + ceiling.id) != null) {
            _ = docSession.sceneSurface.select("hxon:" + ceiling.id);
            return true;
          }
        }
      }
      for (space in level.spaces) {
        if (space.id == clean || space.furniture.exists(f -> f.bounds.id == clean)) {
          session.showFloor(i);
          final spaceSlab = level.slabs.find(p -> p.space.id == space.id);
          if (spaceSlab != null && docSession.sceneSurface.sceneObject("hxon:" + spaceSlab.id) != null) {
            session.localRoom = "";
            _ = docSession.sceneSurface.select("hxon:" + spaceSlab.id);
          } else {
            session.localRoom = space.id;
            _ = docSession.sceneSurface.select("scene");
          }
          return true;
        }
      }
    }
    final services = session.shownServices();
    if (services != null) {
      for (seg in services.segments) {
        if (seg.id == clean || seg.id.startsWith(clean + "_")) {
          final segKey = ServiceRouteGeometry.segmentId(seg);
          if (docSession.sceneSurface.sceneObject(segKey) != null) {
            session.selectFloor(seg.a.level);
            session.localRoom = "";
            _ = docSession.sceneSurface.select(segKey);
            return true;
          }
        }
      }
    }
    for (frame in plan.building.serviceFrames) {
      if (frame.id == clean) {
        final prefix = "hxon:" + frame.id + ":derived:";
        final rec = docSession.sceneSurface.records().find(r -> r.id.startsWith(prefix));
        if (rec != null) {
          session.selectFloor(frame.level);
          session.localRoom = "";
          _ = docSession.sceneSurface.select(rec.id);
          return true;
        }
      }
    }
    final derivedRec = docSession.sceneSurface.records().find(r -> r.id.startsWith("hxon:" + clean + ":derived:"));
    if (derivedRec != null) {
      session.localRoom = "";
      _ = docSession.sceneSurface.select(derivedRec.id);
      return true;
    }
    return false;
  }

  public static function focusBlock(session:ArchitectureSession, id:String, revealCode:Bool = true):Bool {
    final loc = sourceLocation(session, id);
    if (loc == null) return false;
    _ = session.selectElementForBlock(loc.blockId);
    final notice = loc.imported
      ? '#${loc.blockId} (${loc.kind}) is defined in imported kit file ${loc.fileName()}:${loc.line}:${loc.column}'
      : "";
    final focused = session.code.focusLocation(session.draft, loc, notice);
    if (!focused) return false;
    if (loc.imported) session.setStatus(notice);
    else if (session.draft == session.accepted) session.setStatus("");
    final open = session.openCodePanel;
    if (revealCode && open != null) open();
    return true;
  }

  public static function blockIdAtLine(session:ArchitectureSession, line:Int):Null<String>
    return session.draft == session.accepted ? HxonSourceLinks.blockIdAtLine(session.plan.binding.document, line)
      : HxonSourceLinks.blockIdAtLineInText(session.draft, line);
}
