package bimkit.ui;

import app.core.hxon.HxonCodeState;
import app.core.hxon.HxonSourceLinks;
import app.core.hxon.HxonSourceLinks.HxonSourceLocation;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchFactories;
import app.core.workbench.WorkbenchRegistry;
import archkit.Plan;
import bimkit.geometry.LiveModel;
import bimkit.ui.RoomPresets.RoomPreset;
import buildingkit.AecDeliveryState;
import buildingkit.BuildingWarnings.BuildingWarning;
import cadkit.parametric.CompiledBlueprintCache;
import haxeon.ui.editing.EditHistory.EditOperation;
import std.Observable;
import std.document.Block;
import std.document.Document;
import std.document.ImportResolver;

/** The session owns the BIM document. Its scene is a projection of the last accepted source. */
class ArchitectureSession implements WorkbenchDocumentOwner implements Observable implements std.Disposable {
  /** Document session extension slot key storing the active BIM architecture session. */
  public static final DOC_KEY = ExtensionKey<ArchitectureSession>("bim.architecture-session",
    raw -> raw as? ArchitectureSession);

  public final live:LiveModel;
  @:unobservable public final blueprintCache:CompiledBlueprintCache;
  @:unobservable final ownsBlueprintCache:Bool;
  public private(set) var sourcePath:Null<String>;
  public var frameSelection:Null<() -> Void>;
  public var frameRegion:Null<(Float, Float, Float, Float) -> Void>;
  /** Optional UI hook to reveal/activate the HXON Code dock tab when focusing a block. */
  public var openCodePanel:Null<() -> Void> = null;
  public private(set) var plan:Plan;

  public function revision():Int return session.document.revision;

  /** Changes whenever the project loads another document, whose revisions start again. */
  public function generation():Int return session.generation;

  public private(set) var draft:String;

  /** The installed plan owns the accepted text, including during history replay. */
  public var accepted:String {
    get return plan.binding.document.source;
  }

  /** Why the unapplied Code text cannot be used. Only a change of that text clears it. */
  public private(set) var draftError:String = "";

  /** Whether Undo or Redo brought back Code text that is valid and only waits for Apply. */
  public var restoredDraft:Bool {
    get return restored && !pending && draftError == "" && draft != accepted;
  }

  /** The last report of a tool, a panel or a refused edit. */
  public private(set) var status:String = "";

  internal function setStatus(value:String):Void status = value;

  /** Non-blocking notice when an external disk edit conflicted with unsaved local changes or draft. */
  public var externalChangeNotice:Null<String> {
    get return session.externalChangeNotice;
  }

  /** Whether the Code tab holds unapplied text that differs from the accepted plan. */
  public function hasUnappliedDraft():Bool return draft != accepted;

  /** Resolved disk paths of any `import "..."` kit files loaded with this building. */
  public function importedFilePaths():Array<String> {
    final files = plan.binding.document.files;
    final result:Array<String> = [];
    for (i in 1...files.length) {
      final p = files[i].path;
      if (p != "" && !result.contains(p)) result.push(p);
    }
    return result;
  }

  /** Whether any imported kit file currently differs on disk from the loaded snapshot. */
  public function hasExternalImportChanges():Bool {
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

  /**
   * Resolve an authored HXON block `#id` from any building element ID, `#id` token, generated wall/slab ID,
   * steel framing host (`host/member`), or derived MEP run ID.
   */
  public function resolveBlockId(rawId:String):Null<String> {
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
      final head = resolveBlockId(slash.before);
      if (head != null) return head;
    }
    final colon = clean.splitOnce(":");
    if (colon != null && colon.before != "" && colon.before != clean) {
      final prefix = resolveBlockId(colon.before);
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

  /** Map a 3D scene record ID or semantic hierarchy tree key back to its authored HXON block `#id`. */
  public function resolveSceneRecordId(recordId:String):Null<String> {
    final trimmed = recordId.trim();
    if (trimmed == "") return null;
    if (trimmed == "scene") return code.localRoom == "" ? null : resolveBlockId(code.localRoom);
    if (trimmed.startsWith("arch:storey:")) return resolveBlockId(trimmed.removePrefix("arch:storey:"));
    if (trimmed.startsWith("arch:space:")) {
      final id = trimmed.splitOnceLast(":")?.after ?? "";
      return resolveBlockId(id);
    }
    if (trimmed.startsWith("arch:cabinet:")) {
      final rest = trimmed.removePrefix("arch:cabinet:");
      return resolveBlockId(rest.splitOnce(":")?.before ?? rest);
    }
    if (trimmed.startsWith("arch:service-frame:")) return resolveBlockId(trimmed.removePrefix("arch:service-frame:"));
    if (trimmed.startsWith("arch:service:")) return resolveBlockId(trimmed.removePrefix("arch:service:"));
    if (trimmed.startsWith("arch:guard:")) return resolveBlockId(trimmed.removePrefix("arch:guard:"));
    if (trimmed.startsWith("arch:finish:")) return resolveBlockId(trimmed.removePrefix("arch:finish:"));
    if (trimmed.startsWith("arch:skirting:")) return resolveBlockId(trimmed.removePrefix("arch:skirting:"));
    if (trimmed.startsWith("arch:ceiling:")) return resolveBlockId(trimmed.removePrefix("arch:ceiling:"));
    if (trimmed.startsWith("arch:cassette:")) {
      final rest = trimmed.removePrefix("arch:cassette:");
      return resolveBlockId(rest.splitOnce(":")?.before ?? rest);
    }
    if (trimmed.startsWith("hxon:")) {
      final rest = trimmed.removePrefix("hxon:");
      final derived = rest.splitOnce(":derived:");
      if (derived != null) {
        final hostId = derived.before;
        final suffix = derived.after;
        for (level in plan.levels) {
          for (wall in level.walls) {
            if (wall.id == hostId) {
              final run = wall.cabinetRun;
              if (run != null && suffix.startsWith(run.id + "/")) {
                final resolvedRun = resolveBlockId(run.id);
                if (resolvedRun != null) return resolvedRun;
              }
            }
          }
        }
        return resolveBlockId(hostId);
      }
      return resolveBlockId(rest);
    }
    return resolveBlockId(trimmed);
  }

  /**
   * Resolve exact HXON source location (`file`, `line`, `column`, `blockId`) for any block `#id` or 3D scene record ID
   * using `plan.binding.document` (covering both the main document and imported kit files).
   */
  public function sourceLocation(id:String):Null<HxonSourceLocation> {
    final resolved = resolveSceneRecordId(id);
    if (resolved == null) return null;
    return HxonSourceLinks.sourceLocation(plan.binding.document, resolved, sourcePath);
  }

  /** Select the 3D scene record or plan room/level corresponding to authored HXON block `#id`. */
  public function selectElementForBlock(id:String):Bool {
    final clean = id.trim().removePrefix("#");
    if (clean == "") return false;
    final directKey = "hxon:" + clean;
    if (session.sceneSurface.sceneObject(directKey) != null) {
      code.localRoom = "";
      final selected = session.sceneSurface.selectedId;
      if (!selected.startsWith("hxon:") || ArchitectureGeometry.sourceId(selected) != clean)
        _ = session.sceneSurface.select(directKey);
      return true;
    }
    final block = plan.binding.document.byId(clean);
    for (i in 0...plan.levels.length) {
      final level = plan.levels[i];
      if ((block == null || block.kind == "level") && level.id == clean) {
        showFloor(i);
        code.localRoom = "";
        _ = session.sceneSurface.select("scene");
        return true;
      }
      for (wall in level.walls) {
        if (wall.id == clean || plan.wallBlock(wall.id)?.id == clean) {
          showFloor(i);
          code.localRoom = "";
          final wallKey = "hxon:" + wall.id;
          if (session.sceneSurface.sceneObject(wallKey) != null) {
            _ = session.sceneSurface.select(wallKey);
            return true;
          }
          final derived = session.sceneSurface.records().find(r -> r.id.startsWith(wallKey + ":derived:"));
          if (derived != null) {
            _ = session.sceneSurface.select(derived.id);
            return true;
          }
        }
        final run = wall.cabinetRun;
        if (run != null && run.id == clean) {
          showFloor(i);
          code.localRoom = "";
          final cabPrefix = "hxon:" + wall.id + ":derived:" + run.id + "/";
          final cabRec = session.sceneSurface.records().find(r -> r.id.startsWith(cabPrefix));
          if (cabRec != null) {
            _ = session.sceneSurface.select(cabRec.id);
            return true;
          }
          if (session.sceneSurface.sceneObject("hxon:" + wall.id) != null) {
            _ = session.sceneSurface.select("hxon:" + wall.id);
            return true;
          }
        }
      }
      final panel = level.slabs.find(p -> p.part.id == clean || p.space.id == clean);
      if (panel != null) {
        showFloor(i);
        code.localRoom = "";
        _ = session.sceneSurface.select("hxon:" + panel.id);
        return true;
      }
      for (ceiling in level.ceilings) {
        if (ceiling.ceiling?.source == clean) {
          showFloor(i);
          code.localRoom = "";
          if (session.sceneSurface.sceneObject("hxon:" + ceiling.id) != null) {
            _ = session.sceneSurface.select("hxon:" + ceiling.id);
            return true;
          }
        }
      }
      for (space in level.spaces) {
        if (space.id == clean || space.furniture.exists(f -> f.bounds.id == clean)) {
          showFloor(i);
          final spaceSlab = level.slabs.find(p -> p.space.id == space.id);
          if (spaceSlab != null && session.sceneSurface.sceneObject("hxon:" + spaceSlab.id) != null) {
            code.localRoom = "";
            _ = session.sceneSurface.select("hxon:" + spaceSlab.id);
          } else {
            code.localRoom = space.id;
            _ = session.sceneSurface.select("scene");
          }
          return true;
        }
      }
    }
    final services = shownServices();
    if (services != null) {
      for (seg in services.segments) {
        if (seg.id == clean || seg.id.startsWith(clean + "_")) {
          final segKey = ServiceRouteGeometry.segmentId(seg);
          if (session.sceneSurface.sceneObject(segKey) != null) {
            selectFloor(seg.a.level);
            code.localRoom = "";
            _ = session.sceneSurface.select(segKey);
            return true;
          }
        }
      }
    }
    for (frame in plan.building.serviceFrames) {
      if (frame.id == clean) {
        final prefix = "hxon:" + frame.id + ":derived:";
        final rec = session.sceneSurface.records().find(r -> r.id.startsWith(prefix));
        if (rec != null) {
          selectFloor(frame.level);
          code.localRoom = "";
          _ = session.sceneSurface.select(rec.id);
          return true;
        }
      }
    }
    final derivedRec = session.sceneSurface.records().find(r -> r.id.startsWith("hxon:" + clean + ":derived:"));
    if (derivedRec != null) {
      code.localRoom = "";
      _ = session.sceneSurface.select(derivedRec.id);
      return true;
    }
    return false;
  }

  /**
   * Focus an authored HXON block `#id` (or scene record ID): selects its building element in the plan/3D scene,
   * positions/highlights the matching block line in `HxonCodeState` (without clobbering any unsaved draft),
   * cleanly reports imported kit locations, and optionally reveals the Code tab.
   */
  public function focusBlock(id:String, revealCode:Bool = true):Bool {
    final loc = sourceLocation(id);
    if (loc == null) return false;
    _ = selectElementForBlock(loc.blockId);
    final notice = loc.imported
      ? '#${loc.blockId} (${loc.kind}) is defined in imported kit file ${loc.fileName()}:${loc.line}:${loc.column}'
      : "";
    final focused = HxonSourceLinks.focusLocation(code, draft, loc, notice);
    if (!focused) return false;
    if (loc.imported) status = notice;
    else if (draft == accepted) status = "";
    final open = openCodePanel;
    if (revealCode && open != null) open();
    return true;
  }

  /** Focus the HXON block backing a 3D scene record ID or hierarchy key. */
  public function focusSceneRecord(recordId:String, revealCode:Bool = true):Bool {
    final blockId = resolveSceneRecordId(recordId);
    if (blockId == null) return false;
    return focusBlock(blockId, revealCode);
  }

  /** Reverse lookup: block `#id` (without `#`) covering 1-based `line` in the main HXON document, or null. */
  public function blockIdAtLine(line:Int):Null<String>
    return draft == accepted ? HxonSourceLinks.blockIdAtLine(plan.binding.document, line)
      : code.blockIdAtLine(draft, line);

  /** Reverse navigation: identify the block at 1-based `line` in HXON and select its element in the plan/3D scene. */
  public function selectAtLine(line:Int):Null<String> {
    final id = blockIdAtLine(line);
    if (id != null) _ = selectElementForBlock(id);
    return id;
  }

  /** What Code shows and a refused save reports: the draft's own problem before any tool status. */
  public var message:String {
    get return draftError == "" ? status
      : 'Not applied: $draftError  ·  Fix it in Code, or choose Revert there (Redo brings the text back)';
  }

  public final code = HxonCodeState(HxonCodePanel.buildingSchema());
  public final section = SectionSettings();
  public final elevation = ElevationSettings();
  public final quantities = QuantityPanel();
  public final delivery = AecDeliveryState();
  public final sheets = SheetSettings();
  public final sheetCamera = projectkit.drawing.DrawingCamera();
  public final camera = projectkit.drawing.DrawingCamera();

  /** Whether the plan pane has room for labels on its level buttons. The toolbar's layout sets it. */
  public var widePlan:Bool = false;

  public private(set) var floorIndex:Int = 0;
  public var bearingMode:String = "no";
  public private(set) var tool:String = "Select";
  public var controlData:Null<archkit.SurveyImport>;
  public var controlIndex = -1;

  public function showControls(data:Null<archkit.SurveyImport>):Void {
    if (data != null && (data.before != plan || data.check == null)) return;
    beginSurveyPath(-2);
    surveyReview = null;
    controlData = data;
    controlIndex = -1;
    showFloor(0);
    fit();
  }

  public function locateControl(index:Int):Void {
    final report = controlData?.check;
    if (report == null || index < 0 || index >= report.samples.length) return;
    controlIndex = index;
    final p = report.samples[index];
    camera.locate(p.x, p.y);
  }

  public var surveyReview:Null<archkit.SurveyImport>;
  public var surveyPoint = "";
  public var compareTerrain = false;
  public private(set) var drainageIssue = -1;

  internal function setDrainageIssue(value:Int):Void drainageIssue = value;

  public function showChannelSection():Void checks.showChannelSection();

  public function locateDrainage(index:Int):Void checks.locateDrainage(index);

  // -2 selects points, -1 edits the closed boundary, 0..n edits an open path.
  public var lineIndex = -2;
  public var editingExclusion = false;
  public var lineDraft:Array<Int> = [];

  public var platformId = "";
  public var addingPlatform = false;
  public var platformName = "";
  public var platformLevel = "";

  public function activePlatform():Null<terrainkit.Grading.Platform> {
    final work = plan.building.earthworks;
    return platformId == "" || work == null ? null : work.platforms.find(p -> p.id == platformId);
  }

  public function activeOutline():Null<terrainkit.GradeFootprint>
    return activePlatform()?.shape ?? plan.building.earthworks?.footprint;

  public function activeEdge():String {
    final pad = activePlatform();
    return pad == null ? plan.binding.value.terrain[0].platformEdge : pad.spec.edge;
  }

  public function beginPlatform():Void {
    beginSurveyPath(-2);
    final site = plan.binding.value.terrain[0];
    platformName = "Platform " + (site.platform.length + 2);
    platformLevel = '${site.gradeLevel.amount}';
    addingPlatform = true;
    ringIndex = 0;
  }

  public var editingParcel = false;

  public function beginParcel():Void {
    beginSurveyPath(-2);
    editingParcel = true;
    ringIndex = 0;
    final plot = plan.building.terrain?.parcel;
    if (plot != null) ringDraft = plot.boundary.rings[0].copy();
  }

  public var editingEdges = false;
  public var pickedEdge = -1;
  public var wholeRing = false;
  public var ringIndex = -1;
  public var ringDraft:Array<terrainkit.Terrain.Vertex> = [];

  public function beginRing(index:Int):Void {
    beginSurveyPath(-2);
    final shape = activeOutline();
    ringIndex = index;
    if (shape != null && index < shape.rings.length) ringDraft = shape.rings[index].copy();
  }

  public private(set) var drainEdit:Null<archkit.DrainageEdit>;

  public function beginDrainage(index:Int):Void {
    if (draft != accepted) {
      status = "Resolve or revert the text in Code first.";
      return;
    }
    beginSurveyPath(-2);
    platformId = "";
    showFloor(0);
    previewDrainage(archkit.DrainageEdit.begin(plan, index));
  }

  public function previewDrainage(result:Result<archkit.DrainageEdit, String>):Void {
    switch result {
      case Err(problem): status = problem;
      case Ok(edit):
        if (edit.base != plan) return;
        drainEdit = edit;
        status = "";
    }
  }

  public function applyDrainage(remove:Bool = false):Void {
    final edit = drainEdit;
    if (edit == null || edit.base != plan) return;
    if (remove) {
      switch edit.clear() {
        case Err(problem): status = problem;
        case Ok(empty): create(Ok(empty.preview));
      }
    } else if (edit.index >= 0 && edit.ids.length < 2) status = "Choose at least two channel points";
    else if (edit.preview.binding.document.source == accepted) beginSurveyPath(-2);
    else create(Ok(edit.preview));
  }

  public function beginSurveyPath(index:Int, exclusion:Bool = false):Void {
    drainEdit = null;
    if (drainageIssue >= 0) fit();
    final site = plan.building.terrain;
    addingPlatform = false;
    editingEdges = false;
    pickedEdge = -1;
    wholeRing = false;
    ringIndex = -1;
    ringDraft = [];
    editingParcel = false;
    editingExclusion = exclusion;
    lineIndex = index;
    lineDraft = if (site == null) [] else if (index == -1) site.boundary.copy() else if (exclusion)
      (if (index >= 0 && index < site.exclusions.length) site.exclusions[index].copy() else [])
      else if (index >= 0 && index < site.breaklines.length) site.breaklines[index].copy() else [];
    surveyPoint = "";
    status = "";
  }

  public function saveSurveyPath(remove:Bool = false):Void {
    final site = plan.building.terrain;
    if (ringIndex >= 0) {
      if (!remove && ringDraft.length < 3) status = "Choose at least three corners";
      else if (editingParcel) create(archkit.Survey.setParcel(plan, remove ? [] : ringDraft));
      else if (addingPlatform) {
        final z = (switch Int.parse(platformLevel.trim()) {
          case Ok(n): n;
          case Err(_): null;
        });
        if (z == null || '${z}' != platformLevel.trim()) status = "Use a whole number of millimetres for grade Z";
        else if (create(archkit.Survey.addPlatform(plan, platformName, z, ringDraft))) {
          final pads = plan.binding.value.terrain[0].platform;
          platformId = pads[pads.length - 1].header.id ?? "";
        }
      } else {
        create(archkit.Survey.setPlatformRing(plan, ringIndex, remove ? [] : ringDraft, platformId));
      }
      return;
    }
    if (site == null || lineIndex < -1) return;
    if (!remove && lineDraft.length < (editingExclusion || lineIndex == -1 ? 3 : 2)) {
      status = if (editingExclusion) "Choose at least three exclusion points" else if (lineIndex == -1)
        "Choose at least three boundary points" else "Choose at least two breakline points";
      return;
    }
    create(archkit.Survey.setPath(plan, lineIndex, remove ? [] : [for (i in lineDraft) site.points[i].id],
      editingExclusion));
  }

  public var roofPlacement:String = "";
  public var showConstraints:Bool = false;
  public var showTags:Bool = true;
  public var showNorthArrow:Bool = true;
  public var showScaleBar:Bool = true;
  public var showElevationMarkers:Bool = true;
  public var showPinnedDimensions:Bool = true;
  public var showPlanNotes:Bool = true;
  public var clearFaces:Bool = false;
  public var displayMenuOpen:Bool = false;

  /** Whether the list of the building's warnings is open. It and the display options never show together. */
  public private(set) var checksOpen:Bool = false;

  public function toggleDisplayMenu():Void {
    checksOpen = false;
    displayMenuOpen = !displayMenuOpen;
  }

  public function toggleChecks():Void {
    displayMenuOpen = false;
    checksOpen = !checksOpen;
  }

  public function closePopovers():Void {
    displayMenuOpen = false;
    checksOpen = false;
  }

  final checks:BuildingChecks;

  public function warningCount():Int return checks.count();

  /** The warnings of every level, from the lowest level up, then those of the site and of the steel frame. */
  public function allWarnings():Array<BuildingWarning> return checks.all();

  /** Goes to what a warning is about, with the tools that deal with it. */
  public function showWarning(warning:BuildingWarning):Void checks.show(warning);

  /** Goes to a room that needs a door, ready to place one. */
  public function addDoorFor(warning:BuildingWarning):Void checks.addDoorFor(warning);

  /** Whether the plan's ribbon shows only `SIMPLE_TOOLS`. A new building starts so; one from a file has every tool. */
  public var simpleMode:Bool = false;

  static final SIMPLE_TOOLS = [
    "Select",
    "Room",
    "Partition",
    "Merge",
    "Wall",
    "Door",
    "Window",
    "Roof",
    "Stair",
    "Remove",
    "Section",
    "Elevation",
    "Sheet",
    "Quantities"
  ];

  public function toggleSimpleMode():Void {
    simpleMode = !simpleMode;
    if (simpleMode && !SIMPLE_TOOLS.contains(tool)) setTool("Select");
  }

  public final ribbon = app.core.editor.chrome.RibbonBar.RibbonModel();
  public var fitScene:Bool = false;
  public final guides = ConstructionGuides();
  public final wallTools = WallTools();
  public final wallLengthInput = SizeInput("");
  public var wallLength:String {
    get return wallLengthInput.digits();
  }
  public var wallAssembly:String = "";
  public var groupEdit = TransformSelection();
  public var planClipboard:Null<{level:String, ids:Array<String>}>;
  public var polygonDraft:Array<{x:Int, y:Int}> = [];

  public function closePolygon():Void {
    if (create(archkit.Authoring.polygonRoom(plan, plan.levels[floorIndex].id, polygonDraft))) {
      setTool("Select");
      fit();
    }
  }

  public private(set) var wallStart:Null<{x:Int, y:Int}>;
  public var roomName:String = "";
  public var stairInset:Bool = true;
  public var stairSides:String = "both";
  public var stairFinish:String = "steel";
  public var stairInfill:String = "balusters";
  public var stairGuard:Bool = true;
  public var stairStyle:String = "solid";
  public var stairLayout:String = "straight";
  public final stairWidthInput = SizeInput("1000");
  public var stairWidth:String {
    get return stairWidthInput.digits();
  }
  public var stairRisers:String = "";
  public final stairHeadroomInput = SizeInput("2000");
  public var stairHeadroom:String {
    get return stairHeadroomInput.digits();
  }
  public final roomWidthInput = SizeInput("");
  public var roomWidth:String {
    get return isPresetSize(roomWidthInput, roomPreset.width) ? "" : roomWidthInput.digits();
  }
  public final roomDepthInput = SizeInput("");
  public var roomDepth:String {
    get return isPresetSize(roomDepthInput, roomPreset.depth) ? "" : roomDepthInput.digits();
  }
  public private(set) var roomPreset:RoomPreset = RoomPresets.CUSTOM;

  /** The preset's own size is for a click only, so the plan reads it as blank and a drag can have any size. */
  static function isPresetSize(input:SizeInput, size:Int):Bool return size > 0 && input.text == '${size}';

  public function chooseRoomPreset(preset:RoomPreset):Void {
    roomPreset = preset;
    resetRoomSize();
    if (draft == accepted) status = "";
  }

  /** Whether a stroke's extent is only the shake of a click: a few pixels, or one step of the snapping grid. */
  static function isClick(extent:Float, scale:Float):Bool
    return Math.abs(extent) <= 100 || Math.abs(extent) * scale < 6;

  /** The room that `stroke` draws with the active preset, or places where it was a click. */
  function presetRoom(stroke:PlanCreation):Result<Plan, String> {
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
    return archkit.Authoring.room(plan, level.id, left, bottom, x.max(stroke.startX) - left,
      y.max(stroke.startY) - bottom, {label: roomPreset.nameOn(level), use: roomPreset.use});
  }
  public final beamWidthInput = SizeInput("250");
  public var beamWidth:String {
    get return beamWidthInput.digits();
  }
  public final beamDepthInput = SizeInput("450");
  public var beamDepth:String {
    get return beamDepthInput.digits();
  }
  public private(set) var beamStart:Null<String>;
  public final columnWidthInput = SizeInput("300");
  public var columnWidth:String {
    get return columnWidthInput.digits();
  }
  public final columnDepthInput = SizeInput("300");
  public var columnDepth:String {
    get return columnDepthInput.digits();
  }
  public var columnTop:String = "";

  public function reportSheetStatus(text:String):Void {
    status = text;
  }

  public function pickSupport(id:Null<String>):Void {
    if (tool != "Beam" || draft != accepted) return;
    final level = plan.levels[floorIndex];
    if (id == null || !plan.building.columns.exists(c -> c.id == id && c.crosses(level))) {
      status = "Click a column on this storey";
      return;
    }
    status = "";
    final start = beamStart;
    if (start == null || start == id) {
      beamStart = start == null ? id : null;
      return;
    }
    final width = PlanCreation.dimension(beamWidth);
    final depth = PlanCreation.dimension(beamDepth);
    if (width <= 0 || depth <= 0) {
      status = "Enter a positive beam width and depth in mm";
      return;
    }
    create(archkit.Authoring.beam(plan, level.id, start, id, width, depth));
  }

  public function topStorey():String {
    final active = plan.levels[floorIndex];
    return plan.levels.exists(l -> l.id == columnTop && l.elevation >= active.elevation) ? columnTop : active.id;
  }
  public private(set) var basis:Null<bimkit.core.Storey>;

  public function setTool(name:String):Void {
    drainEdit = null;
    if (drainageIssue >= 0) fit();
    if (tool == "Quantities") quantities.close(session.sceneSurface);
    if (name != tool) {
      openingQuantity = "1";
      checksOpen = false;
      roomPreset = RoomPresets.CUSTOM;
      resetRoomSize();
    }
    surveyReview = null;
    if (controlData != null) fit();
    controlData = null;
    platformId = "";
    editingParcel = false;
    addingPlatform = false;
    editingEdges = false;
    pickedEdge = -1;
    wholeRing = false;
    ringIndex = -1;
    ringDraft = [];
    editingExclusion = false;
    lineIndex = -2;
    lineDraft = [];
    surveyPoint = "";
    roofPlacement = "";
    groupEdit = TransformSelection();
    wallTools.clear();
    tool = name;
    if (name == "Quantities") quantities.refresh(plan, session.sceneSurface);
    if (name == "Delivery") delivery.refreshFromPlan(plan, session.path);
    if (name == "Section") section.picking = true;
    if (name == "Sheet") sheets.open(plan, sheets.active);
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    basis = drawing() ? plan.levels[floorIndex] : null;
    if (draft == accepted) status = "";
  }

  /** A typed room size is for one room. Kept, it would silently force the next drag to the old size. */
  function resetRoomSize():Void {
    roomWidthInput.text = roomPreset.custom() ? "" : '${roomPreset.width}';
    roomDepthInput.text = roomPreset.custom() ? "" : '${roomPreset.depth}';
  }

  function drawing():Bool return tool == "Room" || tool == "Extend" || tool == "Wall";

  public function fit():Void {
    drainageIssue = -1;
    basis = drawing() ? plan.levels[floorIndex] : null;
    camera.fit();
  }

  public function create(result:Result<Plan, String>):Bool {
    if (draft != accepted) {
      status = "Resolve or revert the text in Code first.";
      return false;
    }
    switch result {
      case Err(problem): status = problem;
      case Ok(candidate):
        commit(candidate);
        return plan == candidate;
    }
    return false;
  }

  /** The authored element behind the selection, or why that selection cannot be deleted by itself. */
  function deletable():Result<String, String> {
    final key = session.sceneSurface.treeSelectionKey();
    if (key.startsWith("arch:space:")) return Ok(key.splitOnceLast(":")?.after ?? key);
    if (key.startsWith("arch:storey:"))
      return Err("Use " + (simpleMode ? "Structure" : "Modify") + ", Remove, Remove level to delete a level");
    if (key == "scene" && code.localRoom != "") return Ok(code.localRoom);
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

  /** Deletes the selected element as one undoable edit. A refusal is reported in the plan and Inspector. */
  public function deleteSelected():Void {
    if (tool != "Select") {
      status = "Choose Select to delete the selected element";
      return;
    }
    switch deletable() {
      case Err(problem): status = problem;
      case Ok(id):
        final roof = plan.binding.document.byId(id)?.kind == "roof";
        if (!create(roof ? archkit.RoofEdit.remove(plan, id) : archkit.Authoring.remove(plan, id))) return;
        // The rebuilt scene selects nothing in place of the deleted element, so the plan stays on its level and a second
        // Delete removes nothing.
        code.localRoom = "";
        _ = session.sceneSurface.select("scene");
    }
  }

  /** The plan dimension with a changed value that is not applied yet. */
  public var typedDimension:Null<DimensionEdit>;

  /** Applies the typed dimension before the plan leaves it. Returns false while its value is invalid. */
  public function settleDimension():Bool {
    final entry = typedDimension;
    if (entry == null) return true;
    if (!entry.pendingIn(this)) {
      typedDimension = null;
      return true;
    }
    if (entry.problem != "") {
      status = entry.problem + "  ·  Correct the value or press Escape";
      return false;
    }
    typedDimension = null;
    if (entry.preview.binding.document.source != accepted) _ = create(Ok(entry.preview));
    return true;
  }

  /** Adds a level on top of the building and shows it over an underlay of the level below. */
  public function addStorey(duplicate:Bool):Void {
    if (!create(archkit.Authoring.storey(plan, plan.levels[floorIndex].id, duplicate))) return;
    final top = plan.levels.length - 1;
    showFloor(top);
    if (top > 0) setReference(plan.levels[top - 1].id);
  }

  /**
   * Adds a level on top of the building and stays on the current one. A stair needs the slab that a duplicate brings.
   * The new level gets its underlay when it is first shown.
   */
  public function addLevelAbove(duplicate:Bool = true):Void {
    if (create(archkit.Authoring.storey(plan, plan.levels[floorIndex].id, duplicate)))
      unseenLevel = plan.levels[plan.levels.length - 1].id;
  }

  /** The level that `addLevelAbove` added, until it is shown. */
  var unseenLevel:String = "";

  var lastSelection:String = "";

  // Session-only. Resolve the ID against each accepted plan, including undo/redo.
  public private(set) var referenceId:String = "";

  public function referenceFloor():Null<bimkit.core.Storey>
    return referenceId == "" ? null : plan.levels.find(l -> l.id == referenceId && l.id != plan.levels[floorIndex].id);

  public function setReference(id:String):Void {
    if (id == referenceId) return;
    if (id != "" && (id == plan.levels[floorIndex].id || !plan.levels.exists(l -> l.id == id))) return;
    referenceId = id;
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    fit();
  }

  public function selectFloor(id:String):Void {
    for (i in 0...plan.levels.length) {
      if (plan.levels[i].id == id) {
        showFloor(i);
        return;
      }
    }
  }

  public function showFloor(index:Int):Void {
    if (index == floorIndex) return;
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    groupEdit = TransformSelection();
    wallTools.clear();
    floorIndex = index;
    if (plan.levels[index].id == referenceId) referenceId = "";
    if (plan.levels[index].id == unseenLevel) {
      unseenLevel = "";
      if (index > 0) referenceId = plan.levels[index - 1].id;
    }
    fit();
  }

  /** A new selection brings its properties back, unless a library form is still being filled in. */
  function closeIdleLibraries():Void {
    if (openingLibrary.base != plan) openingLibrary.open = false;
    if (assemblies.base != plan && !assemblies.library.open) assemblies.open = false;
  }

  public function followSelection(selected:String):Void {
    if (lastSelection == selected) return;
    lastSelection = selected;
    typedDimension = null;
    if (selected != "scene") {
      code.localRoom = "";
      closeIdleLibraries();
    }
    if (selected.startsWith("arch:storey:")) {
      selectFloor(selected.removePrefix("arch:storey:"));
      return;
    }
    if (selected.startsWith("arch:space:")) {
      final split = selected.removePrefix("arch:space:").splitOnce(":");
      if (split != null && split.before != "") selectFloor(split.before);
      return;
    }
    if (!selected.startsWith("hxon:")) return;
    final id = ArchitectureGeometry.sourceId(selected);
    for (s in plan.building.stairs) {
      if (s.spec.id == id) {
        if (!s.visible(plan.levels[floorIndex].id)) selectFloor(s.spec.base);
        return;
      }
    }
    final services = shownServices();
    if (services != null) {
      for (p in services.points) {
        if (p.id == id) {
          selectFloor(p.level);
          return;
        }
      }
      for (s in services.segments) {
        if (s.id == id) {
          selectFloor(s.a.level);
          return;
        }
      }
    }
    for (r in plan.building.roofs) {
      if (r.spec.id == selected.removePrefix("hxon:")) {
        selectFloor(r.spec.level);
        return;
      }
    }
    for (b in plan.building.beams) {
      if (b.spec.id == id) {
        selectFloor(b.spec.level);
        return;
      }
    }
    for (c in plan.building.columns) {
      if (c.id == id) {
        if (!c.crosses(plan.levels[floorIndex])) selectFloor(c.base);
        return;
      }
    }
    for (i in 0...plan.levels.length) {
      if (archkit.PlanDrawing.contains(plan.levels[i], id)) {
        showFloor(i);
        return;
      }
    }
  }

  public final openingLibrary = OpeningLibrary();
  public private(set) var doorType = "";
  public private(set) var windowType = "";

  public var openingQuantity = "1";

  public function openingCount():Int {
    final value = openingQuantity.trim();
    final count = (switch Int.parse(value) {
      case Ok(n): n;
      case Err(_): null;
    });
    return count != null && count > 0 && '${count}' == value ? count : 0;
  }

  public function chooseOpening(door:Bool, id:String):Void {
    if (door) doorType = id;
    else windowType = id;
    if (draft == accepted) status = "";
  }

  public function openingSpec():Result<archkit.OpeningSpec, String> {
    final door = tool == "Door";
    return archkit.OpeningSpec.resolve(plan, door, door ? doorType : windowType);
  }
  public final assemblies = AssemblyPanel();
  public private(set) var pending:Bool = false;
  var deadline:Float = 0;
  static inline final CODE_EDIT = "architecture-code";
  /** The history state in which the current draft was typed. */
  var draftToken:Int = -1;
  /** The draft came back through undo or redo, so it is checked but not applied by itself. */
  public private(set) var restored:Bool = false;
  public final workbenches:WorkbenchRegistry = WorkbenchFactories.createStandard();
  public final geometry:ArchitectureGeometry;

  public function registerWorkbench(plugin:Workbench):Void {
    workbenches.register(plugin);
    WorkbenchFactories.notifyRegistered(plugin);
  }

  public function currentScene():SceneSurface return session.sceneSurface;

  public function workbenchContext(?files:SceneFileDialogs):WorkbenchContext
    return WorkbenchContext(Architecture, session.sceneSurface, this, files);

  public function refreshView():Bool {
    try geometry.prepare(live, plan.building, session.sceneSurface, shownServices()) catch (error:Exception) {
      status = error.message;
      return false;
    }
    status = "";
    return true;
  }

  /** Whether the 3D view shows the service routes. The plan and the sheets do not depend on it. */
  public private(set) var servicesVisible:Bool = true;

  public function hasServices():Bool
    return plan.binding.value.servicePoint.length > 0;

  public function toggleServices():Void {
    servicesVisible = !servicesVisible;
    if (!refreshView()) servicesVisible = !servicesVisible;
  }

  /** The service routes of the building as the 3D view shows them, or null when it shows none. */
  public function shownServices(?of:Plan):Null<archkit.ServiceLayout.ServiceRoutes> {
    if (!servicesVisible) return null;
    return switch archkit.ServiceLayout.routes(of ?? plan) {
      case Ok(routes): routes.points.length == 0 ? null : routes;
      case Err(reason): throw Exception(reason);
    };
  }

  public private(set) var detailedFramingWall:Null<String>;

  public function showFramingDetail(wallId:Null<String>):Void {
    final previous = geometry.detailedWall;
    geometry.detailedWall = wallId;
    try {
      geometry.prepare(live, plan.building, session.sceneSurface, shownServices());
      detailedFramingWall = wallId;
      status = "";
    } catch (error:Exception) {
      geometry.detailedWall = previous;
      status = error.message;
    }
  }

  public function reportFramingStatus(text:String):Void {
    status = text;
  }

  static function fileImportResolver(path:Null<String>):Null<ImportResolver> {
    if (path == null || path.trim() == "") return null;
    return target -> std.fs.Files.readText(std.fs.Path.of(target)).mapErr(e -> '$e');
  }

  function syncCodeContext():Void {
    final path = sourcePath;
    final normalized = path == null || path.trim() == "" ? null : path.replace("\\", "/");
    code.configure(null, fileImportResolver(normalized), normalized);
  }

  static function loadPlan(source:String, sourcePath:Null<String>,
      framing:Null<archkit.FramingExtension>):Result<Plan, String> {
    final normalized = sourcePath == null || sourcePath.trim() == "" ? null : sourcePath.replace("\\", "/");
    final resolver = fileImportResolver(normalized);
    if (normalized == null || resolver == null) return Plan.load(source, framing);
    return Plan.loadWithImports(source, resolver, normalized, framing)
      .mapErr(error -> error.removePrefix(normalized + ": "));
  }

  public function new(internal final session:DocumentSessionSurface, source:String, ?sourcePath:String,
      ?blueprintCache:CompiledBlueprintCache) {
    this.sourcePath = sourcePath;
    final owns = blueprintCache == null;
    final cache = blueprintCache ?? CompiledBlueprintCache();
    geometry = ArchitectureGeometry(workbenches);
    plan = switch loadPlan(source, sourcePath, framingkit.authoring.FramingAuthoring.extension()) {
      case Ok(loaded): loaded;
      case Err(reason):
        if (owns) cache.dispose();
        throw Exception('Could not load the building: $reason');
    };
    live = try LiveModel(plan.building, cache) catch (error:Exception) {
      if (owns) cache.dispose();
      throw error;
    };
    this.ownsBlueprintCache = owns;
    this.blueprintCache = cache;
    draft = source;
    checks = BuildingChecks(this);
    syncCodeContext();
    for (plugin in WorkbenchFactories.createForOwner(this)) registerWorkbench(plugin);
    chooseAssembly();
    if (plan.levels[0].spaces.length == 0 && plan.levels[0].walls.length == 0
      && plan.levels[0].polygons.length == 0) {
      setTool("Room");
    }
  }

  /**
   * Reload an externally edited building (or imported kit / variant layer) in-place, rebuilding
   * `plan`, `LiveModel`, `SceneSurface`, and `AecDeliveryState`. Leaves existing state untouched on error.
   */
  public function reloadExternal(diskSource:String, ?diskPath:String):Result<Plan, String> {
    final resolvedPath = diskPath ?? sourcePath;
    final candidate = switch loadPlan(diskSource, resolvedPath, plan.framing) {
      case Ok(loaded): loaded;
      case Err(reason):
        status = 'External reload failed: $reason';
        return Err(reason);
    };
    try install(candidate) catch (error:Exception) {
      status = 'External reload failed: ${error.message}';
      return Err(error.message);
    }
    sourcePath = resolvedPath;
    syncCodeContext();
    draft = accepted;
    draftError = "";
    pending = false;
    restored = false;
    deadline = 0;
    if (tool != "Delivery") delivery.refreshFromPlan(plan, session.path);
    return Ok(plan);
  }

  public function dispose():Void {
    geometry.clearFastPreviewCache();
    live.close();
    if (ownsBlueprintCache) blueprintCache.dispose();
  }

  function chooseAssembly():Void {
    final input = plan.binding.value;
    if (input.assembly.exists(a -> a.header.id == wallAssembly)) return;
    wallAssembly = input.exterior ?? input.assembly[0]?.header?.id ?? "";
  }

  public function finishCreation(stroke:PlanCreation):Void {
    if (stroke.base != plan || stroke.tool != tool || draft != accepted
      || stroke.frame.reference?.id != referenceFloor()?.id
      || stroke.frame.level.id != plan.levels[floorIndex].id) {
      return;
    }
    if (tool == "Wall" && stroke.x == stroke.startX && stroke.y == stroke.startY) {
      wallStart = {x: stroke.x, y: stroke.y};
      status = "";
      return;
    }
    if (!create(tool == "Room" && !roomPreset.custom() ? presetRoom(stroke) : stroke.result())) return;
    if (tool == "Wall") {
      wallStart = {x: stroke.x, y: stroke.y};
      wallLengthInput.text = "";
    } else if (tool == "Room" || tool == "Extend") resetRoomSize();
  }

  /** Unapplied text is one project history entry, so any undo reverts it alone and redo brings it back. */
  public function input(text:String):Void {
    if (text == draft) return;
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    status = "";
    if (text == accepted) {
      _ = revertDraft();
      return;
    }
    if (transact(plan, text, true)) {
      draftToken = session.document.history.stateToken;
    }
    else {
      draft = text;
      draftError = "";
    }
    restored = false;
    pending = true;
    deadline = std.time.Clock.unixTime() + 0.4;
  }

  /** Writes the text in Code in HXON's canonical layout. As with typed text, Apply takes it over and Undo brings the old one back. */
  public function formatDraft():Void {
    final formatted = Document.parse(draft).andThen(document -> document.format());
    switch formatted {
      case Err(problem):
        pending = false;
        draftError = problem.describe(draft);
      case Ok(document):
        if (document.source == draft) status = "The text is already formatted.";
        else input(document.source);
    }
  }

  /** Returns true when the draft can come back with Redo, false when with Undo. */
  public function revertDraft():Bool {
    if (session.document.history.stateToken == draftToken && session.document.undo()) return true;
    _ = transact(plan, accepted, false);
    return false;
  }

  /** Writes the accepted building to its file and keeps the unapplied text open in Code. */
  public function saveLastValid():Void {
    if (draft == accepted) return;
    final undone = revertDraft();
    var result = "Saved the last valid version. The text in Code is still not applied.";
    try session.save() catch (error:Exception) result = "Could not save: " + error.message;
    _ = undone ? session.document.redo() : session.document.undo();
    status = result;
  }

  public function tick():Void {
    _ = session.pollFileWatch();
    if (!pending || std.time.Clock.unixTime() < deadline) return;
    if (!restored) {
      submit();
      return;
    }
    // Applying text that undo or redo brought back would add an edit and drop the rest of the history.
    pending = false;
    draftError = switch resolveDraft() {
      case Err(problem): problem;
      case Ok(_): "";
    };
  }

  public function resolveDraft():Result<Plan, String>
    return archkit.OpeningMarks.preserve(plan, try loadPlan(draft, sourcePath, plan.framing));

  public function submit():Void {
    pending = false;
    restored = false;
    if (draft == accepted) return;
    switch resolveDraft() {
      case Err(problem): draftError = problem;
      case Ok(candidate): commit(candidate, true);
    }
  }

  function projectGeometry(candidate:Plan):Void {
    try {
      live.apply(candidate.building, _ -> {
        geometry.prepare(live, candidate.building, session.sceneSurface, shownServices(candidate));
      });
    } catch (error:Exception) {
      if (ownsBlueprintCache) _ = blueprintCache.retainHashList(live.activeBlueprintHashes());
      throw error;
    }
    live.cad.clearHistory();
  }

  public function reportPreviewError(problem:String):Void status = problem;

  /** Update the live preview meshes via Manifold fast-preview. Source, accepted plan, OCCT live model and history remain unchanged. */
  public function previewGeometry(candidate:Plan, preserveError:Bool = false):Bool {
    try geometry.prepareFastPreview(candidate.building, session.sceneSurface, shownServices(candidate), live, 0,
      blueprintCache)
    catch (error:Exception) {
      status = error.message;
      return false;
    }
    if (!preserveError) status = "";
    return true;
  }

  // The project owns undo and redo. Both replay validated snapshots through the same transaction.
  function install(candidate:Plan):Void {
    projectGeometry(candidate);
    if (ownsBlueprintCache) _ = blueprintCache.retainHashList(live.activeBlueprintHashes());
    final storey = plan.levels[floorIndex].id;
    if (candidate.building.terrain?.id != plan.building.terrain?.id || candidate.building.roofs.length
      != plan.building.roofs.length || candidate.building.columns.length != plan.building.columns.length
      || candidate.levels.length != plan.levels.length || candidate.levels.exists(l -> {
        final old = plan.levels.find(previous -> previous.id == l.id);
        return old == null || old.polygons.length != l.polygons.length || old.spaces.length != l.spaces.length
          || old.slabs.length != l.slabs.length || old.walls.length != l.walls.length;
      })) {
      fitScene = true;
    }
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    sheets.reconcile(plan, candidate);
    section.reconcile(plan, candidate);
    elevation.reconcile(plan, candidate);
    groupEdit = TransformSelection();
    wallTools.clear();
    planClipboard = null;
    plan = candidate;
    // The list would otherwise open by itself with the next warning.
    if (checksOpen && warningCount() == 0) checksOpen = false;
    if (controlData != null) fit();
    controlData = null;
    if (drainageIssue >= 0) fit();
    if (platformId != "" && activePlatform() == null) {
      platformId = "";
      beginSurveyPath(-2);
    }
    if (editingEdges) {
      final shape = activeOutline();
      if (shape == null) beginSurveyPath(-2);
      else if (pickedEdge >= shape.edges.length) pickedEdge = -1;
    }
    if (drainEdit != null || lineIndex != -2 || ringIndex >= 0) beginSurveyPath(-2);
    if (tool == "Quantities") quantities.refresh(plan, session.sceneSurface);
    if (tool == "Delivery") delivery.refreshFromPlan(plan, session.path);
    chooseAssembly();
    floorIndex = 0;
    for (i in 0...plan.levels.length) {
      if (plan.levels[i].id == storey) floorIndex = i;
    }
    if (referenceId != "" && referenceFloor() == null) setReference("");
    else if (plan.levels[floorIndex].id != storey) fit();
    status = "";
  }

  /** Every history entry restores the building and the Code text together. */
  function restore(target:Plan, text:String):Void {
    if (target != plan) install(target);
    draft = text;
    draftError = "";
    pending = draft != accepted;
    restored = pending;
    deadline = 0;
  }

  /** Names a history entry after the one block it adds or deletes. */
  static function editLabel(before:Plan, after:Plan):String {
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
    default: block.kind;
  };

  /** Consecutive Code changes merge until they are applied. Returns false when the history cannot hold the edit. */
  function transact(target:Plan, text:String, code:Bool):Bool {
    final prior = plan;
    final before = draft;
    function undo():Void restore(prior, before);
    var edit:Null<EditOperation> = null;
    final operation = EditOperation(code ? "Edit code" : editLabel(plan, target), () -> restore(target, text), undo,
      code ? CODE_EDIT : null,
      later -> {
        edit?.replaceActions(() -> later.apply(), undo);
        return edit != null;
      }, null, before.byteLength() + text.byteLength());
    edit = operation;
    return session.document.apply(operation);
  }

  function commit(candidate:Plan, code:Bool = false):Void {
    // An edit the variant's own file cannot hold is refused now, not when the building is saved.
    var problem = session.variantProblem(candidate.binding.document.source) ?? "";
    if (problem == "") {
      try {
        if (!transact(candidate, candidate.binding.document.source, code))
          problem = "This edit exceeds the project history budget.";
        else if (code) session.document.history.breakCoalescing();
      } catch (error:Exception) problem = error.message;
    }
    if (problem == "") return;
    if (code) draftError = problem;
    else status = problem;
  }

  public function current(edit:FloorPlanEdit):Bool
    return plan == edit.base && draft == accepted && plan.levels[floorIndex].id == edit.frame.level.id
      && edit.frame.reference?.id == referenceFloor()?.id;

  public function finishPlanEdit(edit:FloorPlanEdit):Void {
    if (!current(edit)) return;
    status = edit.problem;
    if (status == "" && edit.preview != plan) commit(edit.preview);
  }

  public function write(id:String, name:String, scalar:std.expression.Value):Void {
    final kind = plan.binding.document.byId(id)?.kind;
    if (kind == "corner" || kind == "polygonRoom") {
      if (scalar is Number(mm, "length")) {
        create(plan.setLength(id, name, mm));
        return;
      }
    }
    applyFields(plan, [{id: id, name: name, scalar: scalar}]);
  }

  /** Validates and commits an extension's proposed field edits together. */
  public function applyFields(base:Plan, changes:Array<{id:String, name:String, scalar:std.expression.Value}>):Void {
    if (draft != accepted) {
      status = "Resolve or revert the text in Code first.";
      return;
    }
    if (base != plan) {
      status = "The building changed before the proposed edit was applied.";
      return;
    }
    if (changes.length == 0) return;
    final edits:Array<{field:std.document.Field, value:std.expression.Value}> = [];
    for (change in changes) {
      final field = plan.binding.document.byId(change.id)?.field(change.name);
      if (field == null) {
        status = 'Unknown field ${change.name} on #${change.id}.';
        return;
      }
      edits.push({field: field, value: change.scalar});
    }
    switch plan.binding.edit(edits) {
      case Err(error): status = error;
      case Ok(binding): switch plan.edited(binding) {
          case Err(error): status = error;
          case Ok(next): commit(next);
        }
    }
  }
}
