package app;

import app.DraftInput.SizeInput;
import app.editor.ObjectKindRegistry;
import app.editor.RoomPresets;
import app.editor.RoomPresets.RoomPreset;
import app.plugins.LgsWorkbench;
import app.workbench.ArchitectureWorkbenchAdapter;
import app.workbench.BuiltinWorkbenches;
import app.workbench.Workbench.WorkbenchContext;
import app.workbench.WorkbenchRegistry;
import archkit.Plan;
import bimkit.core.Building;
import bimkit.geometry.LiveModel;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import haxeon.ui.editing.EditHistory.EditOperation;
import std.Observable;
import std.document.Block;
import std.document.Document;

/** Where a warning leads. */
enum WarningTarget {
  /** A room or an opening on the plan. */
  PlanElement;
  /** An entry of the building's drainage issues. */
  DrainageIssue(index:Int);
  /** An entry of the connection audit's errors and reviews. */
  FramingIssue(index:Int);
}

/** A check of the whole building that did not pass, and the element it is about. The site and the frame are levels. */
typedef BuildingWarning = {
  final target:WarningTarget;
  final levelId:String;
  final levelLabel:String;
  final elementId:String;
  final elementLabel:String;
  final reason:String;
}

/** Panels ask for the warnings while they build, so the audit of an accepted building is kept outside observed state. */
@:access(app.FramingInspector) private class FramingChecks {
  var building:Null<Building>;
  var warnings:Array<BuildingWarning> = [];

  public function new() {}

  public function of(state:ArchitectureSession):Array<BuildingWarning> {
    final current = state.plan.building;
    if (building != current) {
      warnings = ResolvedFraming.connected(current) ? list(current, FramingInspector.audit(state)) : [];
      building = current;
    }
    return warnings;
  }

  /** One warning for each kind of issue on a wall, floor or roof, however many of its members have it. */
  static function list(building:Building, audit:ConnectionAudit):Array<BuildingWarning> {
    final issues = audit.findings.filter(f -> f.severity != "info");
    final groups = new Map<String, {first:Int, count:Int}>();
    for (i => issue in issues) {
      final key = host(issue) + "/" + issue.code;
      final group = groups.get(key);
      if (group == null) groups.set(key, {first: i, count: 1});
      else group.count++;
    }
    return [for (key => group in groups) {
      final issue = issues[group.first];
      {
        target: FramingIssue(group.first),
        levelId: "framing",
        levelLabel: "Steel framing",
        elementId: key,
        elementLabel: hostLabel(building, host(issue)),
        reason: FramingInspector.words(issue.code) + (group.count > 1 ? " (" + group.count + ")" : "")
          + ": " + issue.detail
      }
    }];
  }

  static function host(issue:AuditFinding):String return issue.host.split("/")[0];

  static function hostLabel(building:Building, id:String):String {
    for (level in building.storeys) {
      final wall = level.walls.find(w -> w.id == id);
      if (wall != null) return level.label + " / " + wall.label;
      final panel = level.horizontalPanels().find(p -> p.id == id);
      if (panel != null) return level.label + " / " + panel.space.label + " floor";
    }
    return building.roofs.find(r -> r.spec.id == id)?.spec?.label ?? "Steel frame";
  }
}

/** The session owns the BIM document. Its scene is a projection of the last accepted source. */
@:access(app.AssemblyPanel) @:access(app.OpeningLibrary) @:access(app.ArchitectureInspector)
class ArchitectureSession implements Observable {
  public final live:LiveModel;
  public var frameSelection:Null<Void->Void>;
  public var frameRegion:Null<(Float, Float, Float, Float) -> Void>;
  public private(set) var plan:Plan;
  final session:ProjectDocumentSession;

  public function revision():Int return session.document.revision;

  public private(set) var draft:String;
  public private(set) var accepted:String;

  /** Why the unapplied Code text cannot be used. Only a change of that text clears it. */
  public private(set) var draftError:String = "";

  /** Whether Undo or Redo brought back Code text that is valid and only waits for Apply. */
  public var restoredDraft:Bool {
    get return restored && !pending && draftError == "" && draft != accepted;
  }

  /** The last report of a tool, a panel or a refused edit. */
  public private(set) var status:String = "";

  /** What Code shows and a refused save reports: the draft's own problem before any tool status. */
  public var message:String {
    get return draftError == "" ? status
      : 'Not applied: $draftError  ·  Fix it in Code, or choose Revert there (Redo brings the text back)';
  }

  public final code = new HxonCodePanel.HxonCodeState();
  public final section = new SectionSettings();
  public final elevation = new ElevationSettings();
  public final quantities = new QuantityPanel();
  public final sheets = new SheetSettings();
  public final sheetCamera = new app.drawing.DrawingCamera();
  public final camera = new app.drawing.DrawingCamera();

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

  public function showChannelSection():Void {
    if (drainageIssue < 0 || drainageIssue >= plan.building.drainageIssues.length) return;
    final hit = plan.building.drainageIssues[drainageIssue];
    if (hit.volumes.length == 0) return;
    var west = hit.x, east = west, south = hit.y, north = south;
    for (piece in hit.volumes) for (p in piece.poly) {
      west = Math.min(west, p.x);
      east = Math.max(east, p.x);
      south = Math.min(south, p.y);
      north = Math.max(north, p.y);
    }
    // Slice across the shorter dimension. Leave saved sections untouched.
    final alongX = east - west < north - south;
    setTool("Section");
    section.detach();
    if (section.alongX != alongX) section.turn();
    section.show(Math.round(alongX ? hit.y : hit.x));
    section.camera.locate(alongX ? hit.x : hit.y, hit.from.z);
    section.camera.zoomAt(0, 0, 3);
  }

  public function locateDrainage(index:Int):Void {
    final issues = plan.building.drainageIssues;
    if (tool != "Terrain" || index >= issues.length) return;
    if (index < 0) {
      fit();
      return;
    }
    beginSurveyPath(-2);
    showFloor(0);
    platformId = "";
    drainageIssue = index;
    camera.locate(issues[index].x, issues[index].y);
  }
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
    lineDraft = site == null ? [] : index == -1 ? site.boundary.copy()
      : exclusion ? (index >= 0 && index < site.exclusions.length ? site.exclusions[index].copy() : [])
      : index >= 0 && index < site.breaklines.length ? site.breaklines[index].copy() : [];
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
      } else create(archkit.Survey.setPlatformRing(plan, ringIndex, remove ? [] : ringDraft, platformId));
      return;
    }
    if (site == null || lineIndex < -1) return;
    if (!remove && lineDraft.length < (editingExclusion || lineIndex == -1 ? 3 : 2)) {
      status = editingExclusion ? "Choose at least three exclusion points" : lineIndex == -1
        ? "Choose at least three boundary points" : "Choose at least two breakline points";
      return;
    }
    create(archkit.Survey.setPath(plan, lineIndex, remove ? [] : [for (i in lineDraft) site.points[i].id],
      editingExclusion));
  }

  public var roofPlacement:String = "";
  public var showConstraints:Bool = false;
  public var showTags:Bool = true;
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

  public function warningCount():Int {
    var total = plan.building.drainageIssues.length + framingChecks.of(this).length;
    for (level in plan.levels) total += plan.warnings(level).count;
    return total;
  }

  final framingChecks = new FramingChecks();

  /** The warnings of every level, from the lowest level up, then those of the site and of the steel frame. */
  public function allWarnings():Array<BuildingWarning>
    return planWarnings().concat(drainageWarnings()).concat(framingChecks.of(this));

  function drainageWarnings():Array<BuildingWarning>
    return [for (i => issue in plan.building.drainageIssues) {
      target: DrainageIssue(i),
      levelId: "site",
      levelLabel: "Site & Drainage",
      elementId: "" + (i + 1),
      elementLabel: ArchitectureInspector.drainageSummary(issue.kind),
      reason: issue.message
    }];

  function planWarnings():Array<BuildingWarning>
    return [for (level in plan.levels) for (entry in plan.warnings(level).entries()) {
      target: PlanElement,
      levelId: level.id,
      levelLabel: level.label,
      elementId: entry.id,
      elementLabel: warnedLabel(level, entry.id),
      reason: entry.reason
    }];

  function warnedLabel(level:bimkit.core.Storey, id:String):String {
    final room = level.spaces.find(s -> s.id == id);
    if (room != null) return plan.roomLabel(level, room);
    final tag = plan.openingTag(id);
    for (wall in level.walls) for (cut in wall.openings) if (cut.id == id)
      return tag == "" ? cut.label : cut.label + " " + tag;
    for (polygon in level.polygons) for (part in polygon.parts) for (cut in part.openings) if (cut.id == id)
      return tag == "" ? cut.label : cut.label + " " + tag;
    return "#" + id;
  }

  /** Shows the warned element's level and centres the plan on the element. Returns what to select, or null. */
  function locateWarned(warning:BuildingWarning):Null<String> {
    selectFloor(warning.levelId);
    final level = plan.levels[floorIndex], id = warning.elementId;
    if (level.id != warning.levelId) return null;
    final room = level.spaces.find(s -> s.id == id);
    if (room != null) {
      camera.locateRegion(room.x, room.y, room.x + room.width, room.y + room.depth);
      return level.slabs.find(panel -> panel.space.id == id)?.id;
    }
    for (wall in level.walls) for (cut in wall.openings) if (cut.id == id) {
      final centre = cut.along + cut.width / 2;
      final x = wall.x + (wall.vertical ? 0.0 : centre), y = wall.y + (wall.vertical ? centre : 0.0);
      final dx = wall.vertical ? 0.5 : 0.0, dy = wall.vertical ? 0.0 : 0.5;
      // The rooms on both sides show what is in the way and where else the opening could go.
      final rooms = [for (adjacent in [
        archkit.PlanDrawing.room(level, x - dx, y - dy),
        archkit.PlanDrawing.room(level, x + dx, y + dy)
      ]) if (adjacent != null) adjacent];
      var left = x, right = x, bottom = y, top = y;
      for (adjacent in rooms) {
        left = Math.min(left, adjacent.x);
        bottom = Math.min(bottom, adjacent.y);
        right = Math.max(right, adjacent.x + adjacent.width);
        top = Math.max(top, adjacent.y + adjacent.depth);
      }
      camera.locateRegion(left, bottom, right, top);
      return id;
    }
    for (polygon in level.polygons) for (part in polygon.parts) for (cut in part.openings) if (cut.id == id) {
      final dx = part.end.x - part.start.x, dy = part.end.y - part.start.y;
      final share = (cut.along + cut.width / 2) / Math.max(1, Math.sqrt(dx * dx + dy * dy));
      camera.locate(part.start.x + dx * share, part.start.y + dy * share);
      return id;
    }
    return null;
  }

  /** Goes to what a warning is about, with the tools that deal with it. */
  public function showWarning(warning:BuildingWarning):Void {
    closePopovers();
    switch warning.target {
      case PlanElement: showElement(warning);
      case DrainageIssue(index): showDrainage(index);
      case FramingIssue(index): showFraming(index);
    }
  }

  function showDrainage(index:Int):Void {
    // The simple toolbar has no Terrain tool to show as the one in use.
    simpleMode = false;
    setTool("Terrain");
    locateDrainage(index);
  }

  /** Turns the framing controls on and marks the issue in the 3D view. */
  function showFraming(index:Int):Void {
    if (draft != accepted) {
      status = "Resolve or revert the text in Code first.";
      return;
    }
    simpleMode = false;
    if (tool != "Select") setTool("Select");
    for (bench in workbenches.all()) if (bench is ArchitectureWorkbenchAdapter) {
      final lgs = bench.workbench;
      if (!(lgs is LgsWorkbench)) continue;
      if (!lgs.active()) lgs.toggle(this, session.scene);
      if (lgs.automatic) lgs.cancelLayout();
      lgs.inspectFinding(this, session.scene, index);
    }
  }

  /** Selects the element of a warning on the plan. */
  function showElement(warning:BuildingWarning):Void {
    if (tool != "Select") setTool("Select");
    final element = locateWarned(warning);
    // A room without a floor of its own is selected in the plan alone.
    code.localRoom = element == null ? warning.elementId : "";
    _ = session.scene.select(element == null ? "scene" : "hxon:" + element);
  }

  /** Goes to a room that needs a door, ready to place one. */
  public function addDoorFor(warning:BuildingWarning):Void {
    closePopovers();
    setTool("Door");
    _ = locateWarned(warning);
  }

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

  public final ribbon = new app.editor.RibbonBar.RibbonModel();
  public var fitScene:Bool = false;
  public final guides = new ConstructionGuides();
  public final wallTools = new WallTools();
  public final wallLengthInput = new SizeInput("");
  public var wallLength:String {
    get return wallLengthInput.digits();
  }
  public var wallAssembly:String = "";
  public var groupEdit = new TransformSelection();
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
  public final stairWidthInput = new SizeInput("1000");
  public var stairWidth:String {
    get return stairWidthInput.digits();
  }
  public var stairRisers:String = "";
  public final stairHeadroomInput = new SizeInput("2000");
  public var stairHeadroom:String {
    get return stairHeadroomInput.digits();
  }
  public final roomWidthInput = new SizeInput("");
  public var roomWidth:String {
    get return isPresetSize(roomWidthInput, roomPreset.width) ? "" : roomWidthInput.digits();
  }
  public final roomDepthInput = new SizeInput("");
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
    final freeWidth = roomWidth == "", freeDepth = roomDepth == "";
    final scale = stroke.frame.view.scale;
    final clicked = (!freeWidth || isClick(stroke.x - stroke.startX, scale))
      && (!freeDepth || isClick(stroke.y - stroke.startY, scale));
    final x = clicked && freeWidth ? stroke.startX + roomPreset.width : stroke.x;
    final y = clicked && freeDepth ? stroke.startY + roomPreset.depth : stroke.y;
    // The stroke itself explains a size that is mistyped or has no area.
    if (PlanCreation.dimension(roomWidth) < 0 || PlanCreation.dimension(roomDepth) < 0 || x == stroke.startX
      || y == stroke.startY) return stroke.result();
    final left = x.min(stroke.startX), bottom = y.min(stroke.startY);
    final level = plan.levels[floorIndex];
    return archkit.Authoring.room(plan, level.id, left, bottom, x.max(stroke.startX) - left,
      y.max(stroke.startY) - bottom, roomPreset.nameOn(level), roomPreset.use);
  }
  public final beamWidthInput = new SizeInput("250");
  public var beamWidth:String {
    get return beamWidthInput.digits();
  }
  public final beamDepthInput = new SizeInput("450");
  public var beamDepth:String {
    get return beamDepthInput.digits();
  }
  public private(set) var beamStart:Null<String>;
  public final columnWidthInput = new SizeInput("300");
  public var columnWidth:String {
    get return columnWidthInput.digits();
  }
  public final columnDepthInput = new SizeInput("300");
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
    final width = PlanCreation.dimension(beamWidth), depth = PlanCreation.dimension(beamDepth);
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
    if (tool == "Quantities") quantities.close(session.scene);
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
    groupEdit = new TransformSelection();
    wallTools.clear();
    tool = name;
    if (name == "Quantities") quantities.refresh(plan, session.scene);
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
    final key = session.scene.treeSelectionKey();
    if (key.startsWith("arch:space:")) return Ok(key.substr(key.lastIndexOf(":") + 1));
    if (key.startsWith("arch:storey:"))
      return Err("Use " + (simpleMode ? "Structure" : "Modify") + ", Remove, Remove level to delete a level");
    if (key == "scene" && code.localRoom != "") return Ok(code.localRoom);
    if (!key.startsWith("hxon:")) return Err("Select an element to delete");
    final id = ArchitectureGeometry.sourceId(key);
    final part = key.substr("hxon:".length + id.length);
    if (part != "" && ![":derived:frame", ":derived:trim", ":derived:casing", ":derived:threshold"].contains(part))
      return Err("This part is generated. Select the element it belongs to, or change it in the Inspector");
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
        _ = session.scene.select("scene");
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
    for (i in 0...plan.levels.length) if (plan.levels[i].id == id) {
      showFloor(i);
      return;
    }
  }

  public function showFloor(index:Int):Void {
    if (index == floorIndex) return;
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    groupEdit = new TransformSelection();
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
      selectFloor(selected.substr(12));
      return;
    }
    if (selected.startsWith("arch:space:")) {
      var rest = selected.substr(11);
      var sep = rest.indexOf(":");
      if (sep > 0) selectFloor(rest.substr(0, sep));
      return;
    }
    if (!selected.startsWith("hxon:")) return;
    final id = ArchitectureGeometry.sourceId(selected);
    for (s in plan.building.stairs) if (s.spec.id == id) {
      if (!s.visible(plan.levels[floorIndex].id)) selectFloor(s.spec.base);
      return;
    }
    for (r in plan.building.roofs) if (r.spec.id == selected.substr("hxon:".length)) {
      selectFloor(r.spec.level);
      return;
    }
    for (b in plan.building.beams) if (b.spec.id == id) {
      selectFloor(b.spec.level);
      return;
    }
    for (c in plan.building.columns) if (c.id == id) {
      if (!c.crosses(plan.levels[floorIndex])) selectFloor(c.base);
      return;
    }
    for (i in 0...plan.levels.length) if (archkit.PlanDrawing.contains(plan.levels[i], id)) {
      showFloor(i);
      return;
    }
  }

  public final openingLibrary = new OpeningLibrary();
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
  public final assemblies = new AssemblyPanel();
  public private(set) var pending:Bool = false;
  var deadline:Float = 0;
  static inline final CODE_EDIT = "architecture-code";
  /** The history state in which the current draft was typed. */
  var draftToken:Int = -1;
  /** The draft came back through undo or redo, so it is checked but not applied by itself. */
  var restored:Bool = false;
  public final workbenches = BuiltinWorkbenches.standard();
  public final geometry:ArchitectureGeometry;

  public function registerWorkbench(plugin:ArchitectureWorkbench):Void {
    workbenches.register(new ArchitectureWorkbenchAdapter(plugin, this));
    ObjectKindRegistry.contribute(plugin.objectKindProviders());
  }

  public function currentScene():EditorScene return session.scene;

  public function workbenchContext(?files:SceneFileDialogs):WorkbenchContext
    return new WorkbenchContext(Architecture, session.scene, this, files);

  public function refreshView():Bool {
    try geometry.prepare(live, plan.building, session.scene) catch (error:Exception) {
      status = error.message;
      return false;
    }
    status = "";
    return true;
  }

  public private(set) var detailedFramingWall:Null<String>;

  public function showFramingDetail(wallId:Null<String>):Void {
    final previous = geometry.detailedWall;
    geometry.detailedWall = wallId;
    try {
      geometry.prepare(live, plan.building, session.scene);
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

  public function new(session:ProjectDocumentSession, source:String) {
    this.session = session;
    geometry = new ArchitectureGeometry(workbenches);
    plan = switch Plan.load(source) {
      case Ok(loaded): loaded;
      case Err(reason): throw new Exception('Could not load the building: $reason');
    };
    live = new LiveModel(plan.building);
    accepted = source;
    draft = source;
    for (plugin in BuiltinWorkbenches.architecture()) registerWorkbench(plugin);
    chooseAssembly();
    if (plan.levels[0].spaces.length == 0 && plan.levels[0].walls.length == 0
      && plan.levels[0].polygons.length == 0) setTool("Room");
  }

  function chooseAssembly():Void {
    final input = plan.binding.value;
    if (input.assembly.exists(a -> a.header.id == wallAssembly)) return;
    wallAssembly = input.exterior != "" ? input.exterior : input.assembly.length == 0
      ? "" : input.assembly[0].header.id ?? "";
  }

  public function finishCreation(stroke:PlanCreation):Void {
    if (stroke.base != plan || stroke.tool != tool || draft != accepted
      || stroke.frame.reference?.id != referenceFloor()?.id
      || stroke.frame.level.id != plan.levels[floorIndex].id) return;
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
    if (transact(plan, text, true)) draftToken = session.document.history.stateToken;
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
  function revertDraft():Bool {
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

  function resolveDraft():Result<Plan, String>
    return archkit.OpeningMarks.preserve(plan, try Plan.load(draft));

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
    live.apply(candidate.building, _ -> {
      geometry.prepare(live, candidate.building, session.scene);
    });
    live.model.cad.clearHistory();
  }

  public function reportPreviewError(problem:String):Void status = problem;

  /** Update the live solids only. Source, accepted plan and history remain unchanged. */
  public function previewGeometry(candidate:Plan, preserveError:Bool = false):Bool {
    try projectGeometry(candidate) catch (error:Exception) {
      status = error.message;
      return false;
    }
    if (!preserveError) status = "";
    return true;
  }

  // The project owns undo and redo. Both replay validated snapshots through the same transaction.
  function install(candidate:Plan):Void {
    projectGeometry(candidate);
    final storey = plan.levels[floorIndex].id;
    if (candidate.building.terrain?.id != plan.building.terrain?.id || candidate.building.roofs.length
      != plan.building.roofs.length || candidate.building.columns.length != plan.building.columns.length
      || candidate.levels.length != plan.levels.length || candidate.levels.exists(l -> {
        final old = plan.levels.find(previous -> previous.id == l.id);
        return old == null || old.polygons.length != l.polygons.length || old.spaces.length != l.spaces.length
          || old.slabs.length != l.slabs.length || old.walls.length != l.walls.length;
      })) fitScene = true;
    beamStart = null;
    polygonDraft = [];
    wallStart = null;
    sheets.reconcile(plan, candidate);
    section.reconcile(plan, candidate);
    elevation.reconcile(plan, candidate);
    groupEdit = new TransformSelection();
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
    if (tool == "Quantities") quantities.refresh(plan, session.scene);
    chooseAssembly();
    floorIndex = 0;
    for (i in 0...plan.levels.length) if (plan.levels[i].id == storey) floorIndex = i;
    if (referenceId != "" && referenceFloor() == null) setReference("");
    else if (plan.levels[floorIndex].id != storey) fit();
    accepted = candidate.binding.document.source;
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
    final prior = plan, before = draft;
    function undo():Void restore(prior, before);
    var edit:Null<EditOperation> = null;
    final operation = new EditOperation(code ? "Edit code" : editLabel(plan, target), () -> restore(target, text), undo,
      code ? CODE_EDIT : null,
      later -> {
        edit?.replaceActions(() -> later.apply(), undo);
        return edit != null;
      }, null, before.length + text.length);
    edit = operation;
    return session.document.apply(operation);
  }

  function commit(candidate:Plan, code:Bool = false):Void {
    // An edit the variant's own file cannot hold is refused now, not when the building is saved.
    var problem = session.variantProblem(candidate.binding.document.source) ?? "";
    if (problem == "") try {
      if (!transact(candidate, candidate.binding.document.source, code))
        problem = "This edit exceeds the project history budget.";
      else if (code) session.document.history.breakCoalescing();
    } catch (error:Exception) problem = error.message;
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
    if (kind == "corner" || kind == "polygonRoom") if (scalar is Number(mm, "length")) {
      create(plan.setLength(id, name, mm));
      return;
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
