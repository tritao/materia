package materia.bim.ui.tests;

import materia.cabinetry.ui.CabinetRunView;
import materia.cabinetry.ui.CabinetRunView.CabinetPanel;
import materia.cabinetry.ui.CabinetRunView.CabinetRunOptions;
import materia.cabinetry.ui.CabinetToolState;
import materia.cabinetry.PanelNesting.SheetCuttingMode;
import materia.arch.Authoring;
import materia.arch.Plan;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.bim.core.QuantitySchedule;
import materia.cabinetry.BaseCabinets;
import materia.assembly.AssemblyFrames;
import std.encoding.Url;
import std.test.Expect;

final KITCHEN = Embed.text("../../../../cabinetry/examples/kitchen.hxon");
final FULL_KITCHEN = Embed.text("../../../../cabinetry/examples/kitchen-full.hxon");

function swap(source:String, from:String, to:String):String {
  Expect.that(source.contains(from));
  return source.replace(from, to);
}

function kitchen(vertical:Bool = false, side:String = "positive"):Plan {
  final source = swap(KITCHEN, 'side = "positive"', 'side = "$side"');
  if (!vertical) return Plan.load(source).unwrap();
  return Plan.load(swap(swap(source, "endX = 3200mm", "endX = 0mm"), "endY = 0mm", "endY = 3200mm")).unwrap();
}

function view(plan:Plan, revision:Int = 0):CabinetRunView {
  final storey = plan.levels[0];
  final wall = storey.walls[0];
  return CabinetRunView(storey, wall, wall.cabinetRun ?? throw Exception("Missing run"), 1, revision);
}

function select(run:CabinetRunView, component:String):CabinetPanel
  return run.selected("hxon:a1:derived:" + component) ?? throw Exception("Missing " + component);

function at(panel:CabinetPanel, x:Float, y:Float, z:Float):Bool {
  final p = panel.world;
  return Math.abs(p.x - x) < 1e-6 && Math.abs(p.y - y) < 1e-6 && Math.abs(p.z - z) < 1e-6;
}

@:test function identicalBlanksAreSelectedApart():Void {
  final run = view(kitchen());
  final first = select(run, "c1/cabinet/1/left");
  final second = select(run, "c1/cabinet/2/left");
  Expect.equal(first.part.blank(), second.part.blank());
  Expect.that(first.id != second.id);
  Expect.that(at(first, 259, 330, 360) && at(second, 859, 330, 360));
  Expect.equal(first.part.cabinet, 1);
  Expect.equal(second.part.cabinet, 2);
  // Both sides of all four cabinets are cut alike.
  Expect.equal(run.identical(first.part), 8);
  for (i in 0...24) {
    for (j in 0...i) Expect.that(run.panels[i].id != run.panels[j].id);
  }
  for (other in ["scene", "hxon:a1", "hxon:a2:derived:c1/cabinet/1/left"]) Expect.that(run.selected(other) == null);
}

/** The oracle is the placement arithmetic of `ArchitectureGeometry`, which draws the panels. */
@:test function everyPoseMatchesTheViewport():Void {
  for (vertical in [false, true]) {
    for (side in ["positive", "negative"]) {
      final plan = kitchen(vertical, side);
      final storey = plan.levels[0];
      final wall = storey.walls[0];
      final run = view(plan);
      Expect.equal(run.panels.length, 24);
      for (panel in run.panels) {
        final c = panel.part.component;
        final along = c.along + c.width / 2;
        Expect.that(at(panel, vertical ? wall.x - c.offset : wall.left() + along,
          vertical ? wall.bottom() + along : wall.y + c.offset, storey.elevation + c.base + c.height / 2));
        // The turned box covers the same floor as the box that the viewport draws.
        final size = AssemblyFrames.transformVector(panel.world, c.width, c.depth, c.height);
        Expect.that(Math.abs(Math.abs(size.x) - (vertical ? c.depth : c.width)) < 1e-6);
        Expect.that(Math.abs(Math.abs(size.y) - (vertical ? c.width : c.depth)) < 1e-6);
      }
    }
  }
}

@:test function turningTheHostTurnsThePanels():Void {
  final before = view(kitchen());
  final after = view(kitchen(true));
  Expect.that(at(select(after, "c1/cabinet/1/left"), -330, 259, 360));
  // Places inside the run stay as they were. Only the host frame turns.
  final local = before.assembly.assemblies?.shift();
  final turned = after.assembly.assemblies?.shift();
  if (local == null || turned == null) throw Exception("Missing run definition");
  for (i in 0...24) Expect.equal(turned.occurrences[i].initialPose, local.occurrences[i].initialPose);
}

@:test function panelsReconcileWithCutRows():Void {
  final plan = kitchen();
  final run = view(plan);
  final rows = BaseCabinets.cutList(plan.building).trim().split("\n").slice(1);
  Expect.equal(rows.length, 24);
  for (i in 0...24) {
    final id = run.panels[i].id;
    final part = run.panels[i].part;
    Expect.equal(rows[i], [
      id.storey,
      id.host,
      id.component,
      part.material,
      '${part.length}',
      '${part.width}',
      '${part.thickness}'
    ].join(","));
  }
  final definition = run.assembly.assemblies?.shift() ?? throw Exception("Missing run definition");
  Expect.equal([for (blank in definition.definitions) {
    final key = Url.decodeComponent(blank.id).unwrap();
    key + " x" + run.panels.count(panel -> panel.part.blank() == key);
  }].join(" "), "carcass/720x560x18 x8 carcass/564x560x18 x8 back/564x620x6 x4 carcass/564x100x18 x4");
}

/** Material volumes and cut rows are what the building buys. Turning its wall or viewing its panels buys nothing. */
@:test function viewingAndTurningKeepPurchases():Void {
  function volumes(plan:Plan):String return QuantitySchedule(plan.building).materials.map(m -> m.label).join(",")
    + [for (layer in materia.bim.core.WallLayer.ordered(plan.levels[0].walls[0]))
    '${layer.volume(plan.levels[0].walls[0], plan.levels[0].clearHeight, null)}'].join(",");
  final plan = kitchen();
  final turned = kitchen(true);
  final source = plan.binding.document.source;
  final cuts = BaseCabinets.cutList(plan.building);
  final material = volumes(plan);
  _ = view(plan);
  Expect.equal(BaseCabinets.cutList(plan.building), cuts);
  Expect.equal(volumes(plan), material);
  Expect.equal(plan.binding.document.source, source);
  Expect.equal(BaseCabinets.cutList(turned.building), cuts);
  Expect.equal(volumes(turned), material);
}

/** As in `ArchitectureSession`, undo installs the earlier plan again while the history's revision still advances. */
@:test function extendingAndUndoingReadTheRunAgain():Void {
  final base = kitchen().setLength("a1", "endX", 3800).unwrap();
  final longer = Authoring.setProperty(base, "c1", "count", Number(5, "")).unwrap();
  final before = view(base, 0);
  final held = select(before, "c1/cabinet/2/left");
  final cuts = BaseCabinets.cutList(base.building);

  final extended = view(longer, 1);
  Expect.equal(extended.panels.length, 30);
  Expect.equal(extended.identical(held.part), 10);
  for (i in 0...24) Expect.equal(extended.panels[i].world, before.panels[i].world);
  Expect.that(BaseCabinets.cutList(longer.building).startsWith(cuts));
  Expect.that(!extended.panels.exists(panel -> panel.id == held.id));
  Expect.equal(select(extended, held.id.component).world, held.world);
  // Only the count is written. Generated panels never reach the source.
  Expect.equal(longer.binding.document.source, swap(base.binding.document.source, "count = 4", "count = 5"));

  final undone = view(base, 2);
  Expect.equal(undone.panels.length, 24);
  Expect.equal(BaseCabinets.cutList(base.building), cuts);
  Expect.that(!undone.panels.exists(panel -> panel.id == held.id));
  Expect.that(extended.selected("hxon:a1:derived:c1/cabinet/5/left") != null);
  Expect.that(undone.selected("hxon:a1:derived:c1/cabinet/5/left") == null);
  for (i in 0...24) Expect.equal(undone.panels[i].world, before.panels[i].world);
}

@:test function cabinetRunAndToolStateRespectCuttingMode():Void {
  final plan = kitchen();
  final storey = plan.levels[0];
  final wall = storey.walls[0];
  final run = wall.cabinetRun ?? throw Exception("Missing run");

  // Default mode is CNC router (8 mm kerf) matching 3D CNC verification.
  final tool = CabinetToolState();
  Expect.equal(tool.cuttingMode, SheetCuttingMode.CncRouter);
  Expect.equal(tool.boardSpec().kerfMm, 8.0);
  Expect.equal(CabinetToolState.cuttingModeKey(tool.cuttingMode), "cnc");
  Expect.equal(CabinetToolState.parseCuttingMode("saw"), SheetCuttingMode.PanelSaw);
  Expect.equal(CabinetToolState.parseCuttingMode("cnc"), SheetCuttingMode.CncRouter);

  final cncView = CabinetRunView(storey, wall, run, 1, 0, CabinetRunOptions(plan, SheetCuttingMode.CncRouter));
  final cncNest = cncView.nesting ?? throw Exception("Missing CNC nesting");
  for (sheet in cncNest.sheets) Expect.equal(sheet.kerfMm, 8.0);

  // Switching to PanelSaw uses 4 mm saw kerf consistently on tool state and run view.
  tool.cuttingMode = SheetCuttingMode.PanelSaw;
  Expect.equal(tool.boardSpec().kerfMm, 4.0);
  final sawView = CabinetRunView(storey, wall, run, 1, 0, CabinetRunOptions(plan, tool.cuttingMode));
  final sawNest = sawView.nesting ?? throw Exception("Missing PanelSaw nesting");
  for (sheet in sawNest.sheets) Expect.equal(sheet.kerfMm, 4.0);
}

@:test function cabinetRunViewHandlesFullKitchenMixedSlotsAndUpperWallRun():Void {
  final plan = Plan.load(FULL_KITCHEN).unwrap();
  final storey = plan.levels[0];
  final wall = storey.walls[0];
  final baseRun = wall.cabinetRun ?? throw Exception("Missing base run");
  Expect.equal(baseRun.slots[0].kind, CabinetSlotKind.Drawer);
  Expect.equal(baseRun.slots[3].kind, CabinetSlotKind.Tall);
  Expect.equal(wall.wallCabinetRuns.length, 1);
  final wallRun = wall.wallCabinetRuns[0];
  Expect.equal(wallRun.slots[0].kind, CabinetSlotKind.Wall);

  final baseView = CabinetRunView(storey, wall, baseRun, 1, 0, CabinetRunOptions(plan, SheetCuttingMode.CncRouter));
  // 4 floor units + 1 continuous worktop over drawer/sink/hob (broken before tall tower).
  Expect.equal(baseView.units.length, 5);
  Expect.equal(baseView.hardware.drawerSlidePairs, 3);
  Expect.that(baseView.nesting != null && baseView.nesting.sheetCount >= 2);
  Expect.that(baseView.panels.all(p -> p.id.component.startsWith("c1/")));
  final worktop = baseView.units.find(u -> u.kind == materia.cabinetry.CabinetUnits.MillworkKind.Countertop)
    ?? throw Exception("Missing worktop");
  Expect.equal(worktop.cutouts.length, 2);

  final wallView = CabinetRunView(storey, wall, wallRun, 1, 0, CabinetRunOptions(plan, SheetCuttingMode.CncRouter));
  // 2 wall cabinets and zero countertops.
  Expect.equal(wallView.units.length, 2);
  Expect.equal(wallView.hardware.wallBracketSets, 4);
  Expect.equal(wallView.hardware.plinthLegCount, 0);
  Expect.that(wallView.panels.all(p -> p.id.component.startsWith("w1/")));
  for (panel in wallView.panels) Expect.that(panel.world.z >= 1450.0);
  Expect.that(wallView.nesting != null && wallView.nesting.sheetCount >= 1);
}
