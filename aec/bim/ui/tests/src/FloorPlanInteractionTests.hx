package materia.bim.ui.tests;

import haxeon.ui.Rect;
import haxeon.ui.core.RenderNode.CursorShape;
import materia.arch.Authoring;
import materia.arch.DraftVector;
import materia.arch.OpeningTag;
import materia.arch.Plan;
import materia.arch.ServiceEdit;
import materia.arch.TransformSnap;
import materia.bim.ui.FloorPlanEdit;
import materia.bim.ui.FloorPlanEdit.PlanFeature;
import materia.bim.ui.FloorPlanEdit.PlanFrame;
import materia.bim.ui.FloorPlanGestures;
import materia.bim.ui.FloorPlanGestures.FloorGroupDrag;
import materia.bim.ui.FloorPlanHitTest;
import materia.bim.ui.FloorPlanHitTest.PlanProbe;
import materia.bim.ui.FloorPlanView.FloorPlanState;
import materia.bim.ui.PlanHandles;
import materia.bim.ui.TransformSelection;
import materia.project.scene.RepositoryFiles;
import std.fs.Files;
import std.test.Expect;

/** Headless unit tests for `FloorPlanHitTest` and `FloorPlanGestures` without a desktop GPU window. */
class FloorPlanInteractionTests {
  static function loadHouse():Plan {
    final source = Files.readText(RepositoryFiles.resolve("aec/arch/examples/house.hxon")).unwrap();
    return Plan.load(source).unwrap();
  }

  static function loadKitchen():Plan {
    final source = Files.readText(RepositoryFiles.resolve("aec/cabinetry/examples/kitchen.hxon")).unwrap();
    return Plan.load(source).unwrap();
  }

  public static function selectionNormalizationAndRoomResolution():Void {
    final plan = loadHouse();
    final level = plan.levels[0];
    final living = level.spaces.find(s -> s.id == "a1") ?? throw Exception("Missing living room a1");

    Expect.equal(FloorPlanHitTest.normalizePlanSelection("hxon:d1:derived:frame"), "hxon:d1");
    Expect.equal(FloorPlanHitTest.normalizePlanSelection("hxon:d1:derived:trim"), "hxon:d1");
    Expect.equal(FloorPlanHitTest.normalizePlanSelection("hxon:d1:derived:casing"), "hxon:d1");
    Expect.equal(FloorPlanHitTest.normalizePlanSelection("hxon:d1:derived:threshold"), "hxon:d1");
    Expect.equal(FloorPlanHitTest.normalizePlanSelection("hxon:d1"), "hxon:d1");

    // Room resolution via derived finish, slab, and localRoom fallback when scene is selected.
    Expect.equal(FloorPlanHitTest.selectedSpace(level, "hxon:a1:derived:finish-floor")?.id ?? "", living.id);
    Expect.equal(FloorPlanHitTest.selectedSpace(level, "hxon:a1:derived:ceiling-main")?.id ?? "", living.id);
    Expect.equal(FloorPlanHitTest.selectedSpace(level, "hxon:a1:derived:skirting-south")?.id ?? "", living.id);
    final slab = level.slabs.find(p -> p.space.id == living.id) ?? throw Exception("Missing slab for a1");
    Expect.equal(FloorPlanHitTest.selectedSpace(level, "hxon:" + slab.id)?.id ?? "", living.id);
    Expect.equal(FloorPlanHitTest.selectedSpace(level, "scene", living.id)?.id ?? "", living.id);
    Expect.that(FloorPlanHitTest.selectedSpace(level, "scene", "") == null);
  }

  public static function roomResizeAndMultipartFaceHandles():Void {
    final plan = loadHouse();
    final level = plan.levels[0];
    final frame = PlanFrame(level, 960, 720);
    final living = level.spaces.find(s -> s.id == "a1") ?? throw Exception("Missing living room a1");

    // Single-part rectangular room handle hit.
    final southRect = PlanHandles.handle(frame, living, South);
    final southHit = FloorPlanHitTest.pickSelectionHandle(plan, 0, frame, living, "scene",
      southRect.x + southRect.width / 2, southRect.y + southRect.height / 2);
    Expect.that(southHit != null);
    if (southHit != null) {
      Expect.that(southHit.feature.match(RoomEdge(_, South)));
      Expect.equal(FloorPlanHitTest.handleCursor(southHit.feature), CursorShape.VerticalResize);
    }

    // Opening aperture handle hit (works even when scene selected derived trim).
    final doorWall = level.walls.find(w -> w.openings.exists(o -> o.id == "d1"))
      ?? throw Exception("Missing wall hosting door d1");
    final door = doorWall.openings.find(o -> o.id == "d1") ?? throw Exception("Missing door d1");
    final doorEndX = frame.x(doorWall.x + door.along + door.width);
    final doorEndY = frame.y(doorWall.y);
    final apertureHit = FloorPlanHitTest.pickSelectionHandle(plan, 0, frame, null, "hxon:d1:derived:trim",
      doorEndX, doorEndY);
    Expect.that(apertureHit != null);
    if (apertureHit != null) {
      Expect.that(apertureHit.feature.match(Aperture(_, _, true)));
      Expect.equal(FloorPlanHitTest.handleCursor(apertureHit.feature), CursorShape.HorizontalResize);
    }

    // Multipart (L-shaped) room face handle hit via Authoring.extend on the clear west face.
    final extended = Authoring.extend(plan, "a1", -2000, 0, 2000, 3000).unwrap();
    final extLevel = extended.levels[0];
    final extFrame = PlanFrame(extLevel, 960, 720);
    final extRoom = extLevel.spaces.find(s -> s.id == "a1") ?? throw Exception("Missing extended a1");
    Expect.that(extRoom.parts.length > 1);
    final partGrips = PlanHandles.partHandles(extFrame, extRoom);
    Expect.that(partGrips.length > 0);
    final grip = partGrips[0];
    final partHit = FloorPlanHitTest.pickSelectionHandle(extended, 0, extFrame, extRoom, "scene",
      grip.rect.x + grip.rect.width / 2, grip.rect.y + grip.rect.height / 2);
    Expect.that(partHit != null);
    if (partHit != null) {
      Expect.that(partHit.feature.match(PartEdge(_, _, _)));
    }
  }

  public static function serviceMidpointsPipesAndRemovalTargets():Void {
    final base = loadHouse();
    final levelId = base.levels[0].id;
    final drawn = ServiceEdit.addPolylineRun(base, levelId, "cold", 20, 2400, [
      {x: 1000, y: 2500},
      {x: 5000, y: 2500}
    ]).unwrap();
    final plan = drawn.plan;
    final level = plan.levels[0];
    final frame = PlanFrame(level, 960, 720);

    // shownRoutes respects visibility and active tool.
    Expect.that(FloorPlanHitTest.shownRoutes(plan, false, "Select") == null);
    Expect.that(FloorPlanHitTest.shownRoutes(plan, true, "Roof") == null);
    final routes = FloorPlanHitTest.shownRoutes(plan, true, "Select");
    Expect.that(routes != null);

    // Midpoint grip hit when the run is selected.
    final midX = frame.x(3000);
    final midY = frame.y(2500);
    final runSel = PlanHandles.runSceneId(drawn.runId);
    final midHit = FloorPlanHitTest.pickMidpoint(plan, routes, frame, runSel, midX, midY);
    Expect.that(midHit != null);
    Expect.equal(midHit?.segment?.id ?? "", drawn.runId);

    // Hovering over the midpoint yields Hand cursor and hotHandle.
    final hoverMid = FloorPlanHitTest.resolveHover(PlanProbe(plan, 0, frame, runSel, midX, midY, routes), {
      editable: true,
      showTags: true,
      dimensionHit: false
    });
    Expect.that(hoverMid.cursor == CursorShape.Hand);
    Expect.that(hoverMid.hotHandle != null);

    // Pipe picking and removalTarget precedence over floor slab.
    final pipeX = frame.x(2000);
    final pipeY = frame.y(2500);
    final removalPipe = FloorPlanHitTest.removalTarget(plan, routes, frame, pipeX, pipeY);
    Expect.equal(removalPipe ?? "", drawn.runId);

    // Removal target inside room away from pipe picks the room.
    final roomRemoval = FloorPlanHitTest.removalTarget(plan, routes, frame, frame.x(3000), frame.y(4000));
    Expect.equal(roomRemoval ?? "", "a1");

    // Removal target far outside the plan returns null.
    Expect.that(FloorPlanHitTest.removalTarget(plan, routes, frame, 2, 2) == null);

    // Cabinet hit-testing and removalTarget on kitchen.hxon.
    final kitchen = loadKitchen();
    final kLevel = kitchen.levels[0];
    final kFrame = PlanFrame(kLevel, 960, 720);
    final kWall = kLevel.walls[0];
    final kRun = kWall.cabinetRun ?? throw Exception("Missing kitchen cabinet run");
    final kArea = materia.arch.PlanDrawing.cabinets(kWall) ?? throw Exception("Missing cabinet area");
    final cabWx = (kArea.west + kArea.east) / 2;
    final cabWy = (kArea.south + kArea.north) / 2;
    Expect.equal(FloorPlanHitTest.cabinetsAt(kLevel, kWall.id, cabWx, cabWy)?.id ?? "", kWall.id);
    Expect.equal(FloorPlanHitTest.removalTarget(kitchen, null, kFrame, kFrame.x(cabWx), kFrame.y(cabWy)) ?? "",
      kRun.id);
  }

  public static function openingTagPickingAndHover():Void {
    final plan = loadHouse();
    final level = plan.levels[0];
    final frame = PlanFrame(level, 960, 720);
    final tags = OpeningTag.layout(plan, level, frame.x(0), frame.y(0), frame.view.scale);
    Expect.that(tags.length > 0);
    final first = tags[0];

    final probe = PlanProbe(plan, 0, frame, "scene", first.x, first.y);

    // Hidden tags are never picked.
    Expect.that(FloorPlanHitTest.pickTag(probe, false, true) == null);

    // Visible tag is picked at its centre and resolves hover hotId.
    final picked = FloorPlanHitTest.pickTag(probe, true, true);
    Expect.equal(picked?.id ?? "", first.id);

    final hover = FloorPlanHitTest.resolveHover(probe, {
      editable: true,
      showTags: true,
      dimensionHit: false
    });
    Expect.equal(hover.hotId ?? "", first.id);
  }

  public static function gesturesResizeDragAndCancel():Void {
    final plan = loadHouse();
    final level = plan.levels[0];
    final frame = PlanFrame(level, 960, 720);
    final living = level.spaces.find(s -> s.id == "a1") ?? throw Exception("Missing living room a1");

    final state = FloorPlanState();
    defer state.dispose();

    Expect.that(!FloorPlanGestures.isGestureActive(state));
    Expect.that(FloorPlanGestures.activeCursor(state, "Select") == null);

    // Begin dragging the south edge of the living room.
    final southRect = PlanHandles.handle(frame, living, South);
    final startX = southRect.x + southRect.width / 2;
    final startY = southRect.y + southRect.height / 2;
    final edit = FloorPlanGestures.beginFeatureDrag(plan, frame, RoomEdge(living, South), {
      x: startX,
      y: startY,
      step: 100
    });
    state.drag = edit;
    state.pressX = startX;
    state.pressY = startY;
    state.pressLeft = 0;
    state.pressTop = 0;
    state.dragMoved = false;

    Expect.that(FloorPlanGestures.isGestureActive(state));
    Expect.that(FloorPlanGestures.activeCursor(state, "Select") == CursorShape.VerticalResize);

    // Sub-threshold movement (< 3px) does not initiate a drag or queue a preview.
    Expect.that(!FloorPlanGestures.stepPlanDrag(state, startX + 1, startY + 1, startX + 1, startY + 1));
    Expect.that(!state.dragMoved);

    // Moving past 3px downward (south in screen coords is +Y) moves the south edge south and updates preview.
    final dragPx = Math.max(20.0, 500.0 * frame.view.scale);
    Expect.that(FloorPlanGestures.stepPlanDrag(state, startX, startY + dragPx, startX, startY + dragPx));
    Expect.that(state.dragMoved);
    state.pending.flush();
    Expect.that(edit.target < edit.origin);
    Expect.that(edit.preview != plan);

    // cancelAll clears every transient gesture, hover, pan, and drag field.
    state.panButton = 2;
    state.hotId = "a1";
    state.hotHandle = Rect(0, 0, 10, 10);
    state.cursor = CursorShape.Hand;
    FloorPlanGestures.cancelAll(state);
    Expect.that(!FloorPlanGestures.isGestureActive(state));
    Expect.that(state.drag == null);
    Expect.that(state.hotId == null);
    Expect.that(state.hotHandle == null);
    Expect.that(state.cursor == null);
    Expect.equal(state.panButton, -1);
  }

  public static function gesturesTransformBoxAndGroupDrag():Void {
    final plan = loadHouse();
    final level = plan.levels[0];
    final frame = PlanFrame(level, 960, 720);
    final living = level.spaces.find(s -> s.id == "a1") ?? throw Exception("Missing living room a1");

    final state = FloorPlanState();
    defer state.dispose();

    // 1. Transform marquee box selects rooms enclosed by the drag rectangle.
    final selection = TransformSelection();
    final x0 = frame.x(living.x - 200);
    final y0 = frame.y(living.north() + 200);
    final x1 = frame.x(living.east() + 200);
    final y1 = frame.y(living.y - 200);
    state.groupBox = {selection: selection, frame: frame, x: x0, y: y0, add: false};
    Expect.that(FloorPlanGestures.isGestureActive(state));

    // Tiny movement below 3px leaves box null.
    Expect.that(FloorPlanGestures.stepGroupBox(state, plan, selection, x0 + 1, y0 + 1));
    Expect.that(state.box == null);

    // Full marquee encloses living room a1 and commits selection on finish.
    Expect.that(FloorPlanGestures.stepGroupBox(state, plan, selection, x1, y1));
    Expect.that(state.box != null);
    Expect.that(state.boxIds.contains("a1"));
    FloorPlanGestures.finishGroupBox(state, selection);
    Expect.that(selection.ids.contains("a1"));
    Expect.that(state.groupBox == null && state.box == null && state.boxIds.length == 0);

    // 2. Transform group drag updates offset when moved past threshold.
    selection.ids = ["a1"];
    selection.resetDistance();
    final snap = TransformSnap(level, selection.ids, false, "", 0, "", null);
    state.groupDrag = FloorGroupDrag(DraftVector(), snap, selection, "a1", {
      x: 100,
      y: 100,
      scale: frame.view.scale,
      remove: true
    });
    Expect.that(FloorPlanGestures.stepGroupDrag(state, selection, [], 101, 101,
      {snap: true, shift: false, alt: false}));
    Expect.that(!(state.groupDrag?.moved ?? true));

    final shiftPx = Math.max(20.0, 500.0 * frame.view.scale);
    Expect.that(FloorPlanGestures.stepGroupDrag(state, selection, [], 100 + shiftPx, 100, {
      snap: true,
      shift: false,
      alt: false
    }));
    Expect.that(state.groupDrag?.moved ?? false);
    Expect.that(state.groupSnap != null);
    Expect.that(selection.dx != "0");
    FloorPlanGestures.finishGroupDrag(state, selection);
    Expect.that(state.groupDrag == null && state.groupSnap == null);
    // Moved drag keeps the item selected even when remove=true.
    Expect.that(selection.ids.contains("a1"));

    // 3. Click-only group drag with remove=true toggles the item off on finish.
    state.groupDrag = FloorGroupDrag(DraftVector(), snap, selection, "a1", {
      x: 100,
      y: 100,
      scale: frame.view.scale,
      remove: true
    });
    FloorPlanGestures.finishGroupDrag(state, selection);
    Expect.that(!selection.ids.contains("a1"));
  }
}

@:test function floorPlanSelectionNormalization():Void
  FloorPlanInteractionTests.selectionNormalizationAndRoomResolution();

@:test function floorPlanRoomAndMultipartHandles():Void
  FloorPlanInteractionTests.roomResizeAndMultipartFaceHandles();

@:test function floorPlanServiceMidpointsAndRemoval():Void
  FloorPlanInteractionTests.serviceMidpointsPipesAndRemovalTargets();

@:test function floorPlanOpeningTagsAndHover():Void
  FloorPlanInteractionTests.openingTagPickingAndHover();

@:test function floorPlanGestureResizeAndCancel():Void
  FloorPlanInteractionTests.gesturesResizeDragAndCancel();

@:test function floorPlanGestureTransformBoxAndGroupDrag():Void
  FloorPlanInteractionTests.gesturesTransformBoxAndGroupDrag();
