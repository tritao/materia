package materia.bim.ui;

import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.hxon.HxonCodeState;
import materia.arch.Plan;
import materia.bim.geometry.LiveModel;
import materia.bim.ui.RoomPresets.RoomPreset;
import materia.building.BuildingState;
import materia.building.BuildingWarnings.BuildingWarning;
import materia.cad.parametric.CompiledBlueprintCache;
import std.Observable;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.schema.HxonSourceLinks.HxonSourceLocation;

/** The session owns the BIM document. Its scene is a projection of the last accepted source. */
class ArchitectureSession implements WorkbenchDocumentOwner implements Observable implements std.Disposable {
  /** Document session extension slot key storing the active BIM architecture session. */
  public static final DOC_KEY = ExtensionKey<ArchitectureSession>("bim.architecture-session",
    raw -> raw as? ArchitectureSession);

  static inline final CODE_EDIT = "architecture-code";
  static final SIMPLE_TOOLS:ReadonlyArray<String> = [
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
  public function importedFilePaths():Array<String>
    return ArchitectureDocumentOps.importedFilePaths(plan);

  /** Whether any imported kit file currently differs on disk from the loaded snapshot. */
  public function hasExternalImportChanges():Bool
    return ArchitectureDocumentOps.hasExternalImportChanges(plan);

  /** Resolve an authored HXON block `#id` from any building element ID, wall/slab ID, framing host, or MEP run ID. */
  public function resolveBlockId(rawId:String):Null<String>
    return ArchitectureSourceLinks.resolveBlockId(this, rawId);

  /** Map a 3D scene record ID or semantic hierarchy tree key back to its authored HXON block `#id`. */
  public function resolveSceneRecordId(recordId:String):Null<String>
    return ArchitectureSourceLinks.resolveSceneRecordId(this, recordId);

  /** Resolve exact HXON source location (`file`, `line`, `column`, `blockId`) for any block `#id` or scene record. */
  public function sourceLocation(id:String):Null<HxonSourceLocation>
    return ArchitectureSourceLinks.sourceLocation(this, id);

  /** Select the 3D scene record or plan room/level corresponding to authored HXON block `#id`. */
  public function selectElementForBlock(id:String):Bool
    return ArchitectureSourceLinks.selectElementForBlock(this, session, id);

  /** Focus an authored HXON block `#id` (or scene record ID) without clobbering any unsaved draft. */
  public function focusBlock(id:String, revealCode:Bool = true):Bool
    return ArchitectureSourceLinks.focusBlock(this, id, revealCode);

  /** Focus the HXON block backing a 3D scene record ID or hierarchy key. */
  public function focusSceneRecord(recordId:String, revealCode:Bool = true):Bool {
    final blockId = resolveSceneRecordId(recordId);
    return blockId == null ? false : focusBlock(blockId, revealCode);
  }

  /** Reverse lookup: block `#id` (without `#`) covering 1-based `line` in the main HXON document, or null. */
  public function blockIdAtLine(line:Int):Null<String>
    return ArchitectureSourceLinks.blockIdAtLine(this, line);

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
  /** The ID of the room picked in the plan while the scene itself is selected, or `""`. */
  public var localRoom:String = "";
  public final section = SectionSettings();
  public final elevation = ElevationSettings();
  public final quantities = QuantityPanel();
  public final buildingState = BuildingState();
  public final sheets = SheetSettings();
  public final sheetCamera = materia.project.drawing.DrawingCamera();
  public final camera = materia.project.drawing.DrawingCamera();

  /** Whether the plan pane has room for labels on its level buttons. The toolbar's layout sets it. */
  public var widePlan:Bool = false;

  public private(set) var floorIndex:Int = 0;
  public var bearingMode:String = "no";
  public private(set) var tool:String = "Select";
  public var controlData:Null<materia.arch.SurveyImport>;
  public var controlIndex = -1;

  public function showControls(data:Null<materia.arch.SurveyImport>):Void ArchitectureSurveyOps.showControls(this,
    data);

  public function locateControl(index:Int):Void ArchitectureSurveyOps.locateControl(this, index);

  public var surveyReview:Null<materia.arch.SurveyImport>;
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

  public function activePlatform():Null<materia.terrain.Grading.Platform> {
    final work = plan.building.earthworks;
    return platformId == "" || work == null ? null : work.platforms.find(p -> p.id == platformId);
  }

  public function activeOutline():Null<materia.terrain.GradeFootprint>
    return activePlatform()?.shape ?? plan.building.earthworks?.footprint;

  public function activeEdge():String {
    final pad = activePlatform();
    return pad == null ? plan.binding.value.terrain[0].platformEdge : pad.spec.edge;
  }

  public function beginPlatform():Void ArchitectureSurveyOps.beginPlatform(this);

  public var editingParcel = false;

  public function beginParcel():Void ArchitectureSurveyOps.beginParcel(this);

  public var editingEdges = false;
  public var pickedEdge = -1;
  public var wholeRing = false;
  public var ringIndex = -1;
  public var ringDraft:Array<materia.terrain.Terrain.Vertex> = [];

  public function beginRing(index:Int):Void ArchitectureSurveyOps.beginRing(this, index);

  public private(set) var drainEdit:Null<materia.arch.DrainageEdit>;

  internal function setDrainEdit(value:Null<materia.arch.DrainageEdit>):Void drainEdit = value;

  public function beginDrainage(index:Int):Void ArchitectureSurveyOps.beginDrainage(this, index);

  public function previewDrainage(result:Result<materia.arch.DrainageEdit, String>):Void {
    switch result {
      case Err(problem): status = problem;
      case Ok(edit):
        if (edit.base != plan) return;
        drainEdit = edit;
        status = "";
    }
  }

  public function applyDrainage(remove:Bool = false):Void ArchitectureSurveyOps.applyDrainage(this, remove);

  public function beginSurveyPath(index:Int, exclusion:Bool = false):Void
    ArchitectureSurveyOps.beginSurveyPath(this, index, exclusion);

  public function saveSurveyPath(remove:Bool = false):Void ArchitectureSurveyOps.saveSurveyPath(this, remove);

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

  public function toggleSimpleMode():Void {
    simpleMode = !simpleMode;
    if (simpleMode && !SIMPLE_TOOLS.contains(tool)) setTool("Select");
  }

  public final ribbon = app.core.editor.chrome.RibbonBar.RibbonModel();
  public var fitScene:Bool = false;
  public final guides = ConstructionGuides();
  public final wallTools = WallTools();
  /** Tool state that kits keep for this building, under keys of their own. */
  public final extensions = ExtensionMap();
  public final serviceTool = ServiceToolState();
  public final wallLengthInput = SizeInput("");
  public var wallLength:String {
    get return wallLengthInput.digits();
  }
  public var wallAssembly:String = "";
  public var groupEdit = TransformSelection();
  public var planClipboard:Null<{level:String, ids:Array<String>}>;
  public var polygonDraft:Array<{x:Int, y:Int}> = [];

  public function closePolygon():Void {
    if (create(materia.arch.Authoring.polygonRoom(plan, plan.levels[floorIndex].id, polygonDraft))) {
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

  static function isPresetSize(input:SizeInput, size:Int):Bool return size > 0 && input.text == '${size}';

  public function chooseRoomPreset(preset:RoomPreset):Void {
    roomPreset = preset;
    resetRoomSize();
    if (draft == accepted) status = "";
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

  public function reportSheetStatus(text:String):Void status = text;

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
    create(materia.arch.Authoring.beam(plan, level.id, start, id, width, depth));
  }

  public function topStorey():String {
    final active = plan.levels[floorIndex];
    return plan.levels.exists(l -> l.id == columnTop && l.elevation >= active.elevation) ? columnTop : active.id;
  }
  public private(set) var basis:Null<materia.bim.core.Storey>;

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
    serviceTool.clear();
    tool = name;
    if (name == "Quantities") quantities.refresh(plan, session.sceneSurface);
    if (name == "Verify") refreshBuildingState(session.path);
    if (name == "Section") section.picking = true;
    if (name == "Sheet") sheets.open(plan, sheets.active);
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    basis = drawing() ? plan.levels[floorIndex] : null;
    if (draft == accepted) status = "";
  }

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

  /** Deletes the selection of the Select tool. A selection that cannot go by itself is reported instead. */
  public function deleteSelected():Void {
    if (tool != "Select") {
      status = "Choose Select to delete the selected element";
      return;
    }
    final key = session.sceneSurface.treeSelectionKey();
    final part = ArchitectureDocumentOps.removablePart(plan, key);
    // A selected wall is deleted itself, with its cabinets.
    if (part != null && part.next != key) {
      _ = deleteById(part.id);
      return;
    }
    switch ArchitectureDocumentOps.deletable(plan, key, localRoom, simpleMode) {
      case Err(problem): status = problem;
      case Ok(id): _ = deleteById(id);
    }
  }

  /**
   * Deletes the element with this ID as one undoable edit, whatever tool is active. A refusal is reported in the plan
   * and Inspector. Every way of deleting an element comes here, so they all behave alike.
   */
  public function deleteById(id:String):Bool {
    final key = "hxon:" + id;
    final part = ArchitectureDocumentOps.removablePart(plan, key);
    // The ID of a wall names the wall, not the cabinets that it carries.
    if (part != null && part.next != key) return ArchitectureDocumentOps.removePart(this, part);
    switch ArchitectureDocumentOps.deletable(plan, key, localRoom, simpleMode) {
      case Err(problem): status = problem;
      case Ok(target):
        final roof = plan.binding.document.byId(target)?.kind == "roof";
        if (!create(roof ? materia.arch.RoofEdit.remove(plan, target) : materia.arch.Authoring.remove(plan, target)))
          return false;
        localRoom = "";
        _ = session.sceneSurface.select("scene");
        return true;
    }
    return false;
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
    if (!create(materia.arch.Authoring.storey(plan, plan.levels[floorIndex].id, duplicate))) return;
    final top = plan.levels.length - 1;
    showFloor(top);
    if (top > 0) setReference(plan.levels[top - 1].id);
  }

  /** Adds a level on top of the building and stays on the current one. */
  public function addLevelAbove(duplicate:Bool = true):Void {
    if (create(materia.arch.Authoring.storey(plan, plan.levels[floorIndex].id, duplicate)))
      unseenLevel = plan.levels[plan.levels.length - 1].id;
  }

  var unseenLevel:String = "";
  var lastSelection:String = "";

  // Session-only. Resolve the ID against each accepted plan, including undo/redo.
  public private(set) var referenceId:String = "";

  public function referenceFloor():Null<materia.bim.core.Storey>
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
    serviceTool.clear();
    floorIndex = index;
    if (plan.levels[index].id == referenceId) referenceId = "";
    if (plan.levels[index].id == unseenLevel) {
      unseenLevel = "";
      if (index > 0) referenceId = plan.levels[index - 1].id;
    }
    fit();
  }

  function closeIdleLibraries():Void {
    if (openingLibrary.base != plan) openingLibrary.open = false;
    if (assemblies.base != plan && !assemblies.library.open) assemblies.open = false;
  }

  public function followSelection(selected:String):Void {
    if (lastSelection == selected) return;
    lastSelection = selected;
    typedDimension = null;
    if (selected != "scene") {
      localRoom = "";
      closeIdleLibraries();
    }
    final targetFloor = ArchitectureDocumentOps.floorForSelection(this, selected);
    if (targetFloor != null) selectFloor(targetFloor);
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

  public function openingSpec():Result<materia.arch.OpeningSpec, String> {
    final door = tool == "Door";
    return materia.arch.OpeningSpec.resolve(plan, door, door ? doorType : windowType);
  }
  public final assemblies = AssemblyPanel();
  public private(set) var pending:Bool = false;
  var deadline:Float = 0;
  var draftToken:Int = -1;
  public private(set) var restored:Bool = false;
  public final workbenches:WorkbenchRegistry;
  public final geometry:ArchitectureGeometry;

  public function registerWorkbench(plugin:Workbench):Void {
    workbenches.register(plugin);
    if (plugin is ObjectKindContributor) session.objectKinds.contribute(plugin.objectKindProviders());
    session.plugins.notifyWorkbenchRegistered(plugin);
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

  public function hasServices():Bool return plan.binding.value.servicePoint.length > 0;

  public function toggleServices():Void {
    servicesVisible = !servicesVisible;
    if (!refreshView()) servicesVisible = !servicesVisible;
  }

  /** The service routes of the building as the 3D view shows them, or null when it shows none. */
  public function shownServices(?of:Plan):Null<materia.arch.ServiceLayout.ServiceRoutes> {
    if (!servicesVisible) return null;
    return switch materia.arch.ServiceLayout.routes(of ?? plan) {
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

  public function reportFramingStatus(text:String):Void status = text;

  /** Checks the building again with what the workbenches know about it now. */
  public function refreshBuildingState(?path:String):Void {
    buildingState.domains = BimCapabilities.domains(workbenches);
    buildingState.refreshFromPlan(plan, path);
  }

  function syncCodeContext():Void {
    final path = sourcePath;
    final normalized = path == null || path.trim() == "" ? null : path.replace("\\", "/");
    code.configure(null, ArchitectureDocumentOps.fileImportResolver(normalized), normalized);
  }

  public function new(internal final session:DocumentSessionSurface, source:String, ?sourcePath:String,
      ?blueprintCache:CompiledBlueprintCache) {
    this.sourcePath = sourcePath;
    this.workbenches = session.plugins.createWorkbenches();
    final owns = blueprintCache == null;
    final cache = blueprintCache ?? CompiledBlueprintCache();
    geometry = ArchitectureGeometry(workbenches);
    plan = switch ArchitectureDocumentOps.loadPlan(source, sourcePath,
      BimCapabilities.buildingExtensions(workbenches)) {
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
    for (plugin in session.plugins.createWorkbenchesFor(this)) registerWorkbench(plugin);
    chooseAssembly();
    if (plan.levels[0].spaces.length == 0 && plan.levels[0].walls.length == 0
      && plan.levels[0].polygons.length == 0) {
      setTool("Room");
    }
  }

  /** Reload an externally edited building (or imported kit / variant layer) in-place. */
  public function reloadExternal(diskSource:String, ?diskPath:String):Result<Plan, String> {
    final resolvedPath = diskPath ?? sourcePath;
    final candidate = switch ArchitectureDocumentOps.loadPlan(diskSource, resolvedPath, plan.extensions) {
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
    if (tool != "Verify") refreshBuildingState(session.path);
    return Ok(plan);
  }

  public function dispose():Void {
    extensions.dispose();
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
    final result = tool == "Room" && !roomPreset.custom()
      ? ArchitectureDocumentOps.presetRoom(plan, floorIndex, roomPreset, roomWidth, roomDepth, stroke)
      : stroke.result();
    if (!create(result)) return;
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
    } else {
      draft = text;
      draftError = "";
    }
    restored = false;
    pending = true;
    deadline = std.time.Clock.unixTime() + 0.4;
  }

  /** Writes the text in Code in HXON's canonical layout. */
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
    pending = false;
    draftError = switch resolveDraft() {
      case Err(problem): problem;
      case Ok(_): "";
    };
  }

  public function resolveDraft():Result<Plan, String>
    return materia.arch.OpeningMarks.preserve(plan,
      try ArchitectureDocumentOps.loadPlan(draft, sourcePath, plan.extensions));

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

  /** Update the live preview meshes via Manifold fast-preview. */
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

  function install(candidate:Plan):Void {
    projectGeometry(candidate);
    if (ownsBlueprintCache) _ = blueprintCache.retainHashList(live.activeBlueprintHashes());
    final storey = plan.levels[floorIndex].id;
    if (ArchitectureDocumentOps.needsFitScene(plan, candidate)) fitScene = true;
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    sheets.reconcile(plan, candidate);
    section.reconcile(plan, candidate);
    elevation.reconcile(plan, candidate);
    groupEdit = TransformSelection();
    wallTools.clear();
    serviceTool.clear();
    planClipboard = null;
    plan = candidate;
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
    if (tool == "Verify") refreshBuildingState(session.path);
    chooseAssembly();
    floorIndex = 0;
    for (i in 0...plan.levels.length) {
      if (plan.levels[i].id == storey) floorIndex = i;
    }
    if (referenceId != "" && referenceFloor() == null) setReference("");
    else if (plan.levels[floorIndex].id != storey) fit();
    status = "";
  }

  function restore(target:Plan, text:String):Void {
    if (target != plan) install(target);
    draft = text;
    draftError = "";
    pending = draft != accepted;
    restored = pending;
    deadline = 0;
  }

  function transact(target:Plan, text:String, code:Bool):Bool {
    final prior = plan;
    final before = draft;
    function undo():Void restore(prior, before);
    var edit:Null<EditOperation> = null;
    final operation = EditOperation(code ? "Edit code" : ArchitectureDocumentOps.editLabel(plan, target),
      () -> restore(target, text), undo, code ? CODE_EDIT : null,
      later -> {
        edit?.replaceActions(() -> later.apply(), undo);
        return edit != null;
      }, null, before.byteLength() + text.byteLength());
    edit = operation;
    return session.document.apply(operation);
  }

  function commit(candidate:Plan, code:Bool = false):Void {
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
    switch ArchitectureDocumentOps.applyFieldEdits(plan, changes) {
      case Err(error): status = error;
      case Ok(next): commit(next);
    }
  }
}
