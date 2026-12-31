package tests;

import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.scene.EditorScene;
import haxeon.platform.event.EventPump;
import haxeon.ui.host.EventPumpScheduler;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyValue;
import materia.arch.Plan;
import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.BuildingMillwork.CncHoldDownMode;
import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.BaseCabinetSpec;
import materia.cabinetry.CabinetUnits.MillworkKind;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cabinetry.PanelNesting.SheetCuttingMode;
import materia.cabinetry.PanelTargetMesh;
import materia.cabinetry.ui.CabinetryCncExtension;
import materia.cabinetry.ui.CabinetryCncExtension.CabinetryCncJobState;
import materia.cabinetry.ui.CabinetryCncExtension.CabinetryCncPreviewResult;
import materia.cabinetry.ui.CabinetryCncExtension.CabinetryCncVerifyOptions;
import materia.machine.process.cnc.StockSimulationSession;
import materia.machine.stock.ui.StockSimulationKind;
import materia.machine.stock.ui.StockSimulationKind.StockSimulationStore;
import materia.machine.stock.ui.StockSimulationRenderContributor;
import std.Exception;
import std.async.Scheduler;
import std.fs.Files;
import std.thread.Guarded;
import std.thread.Semaphore;
import std.time.Instant;

/** Thread-safe deterministic scheduler for testing off-thread delivery ordering without sleeps. */
private class DeferredScheduler implements Scheduler {
  final queue = Guarded<Array<() -> Void>>([]);
  final ready = Semaphore(0);

  public function new() {}

  public function schedule(escaping task:() -> Void):Void {
    queue.withVoid(items -> items.push(task));
    ready.release();
  }

  public function waitForTasks(count:Int):Void {
    for (_ in 0...count) ready.acquire();
  }

  public function step():Bool {
    final next:Null<() -> Void> = queue.with(items -> items.length == 0 ? null : items.shift());
    if (next == null) return false;
    next();
    return true;
  }

  public function drain():Int {
    var ran = 0;
    while (step()) ran++;
    return ran;
  }
}

/** Off-thread cabinetry CNC verification tests: EventPump delivery, stale disposal, and re-entry guard. */
@:access(materia.machine.process.cnc.StockSimulationSession)
class CabinetryCncAsyncTests {
  static inline final LIMIT_SECONDS = 120.0;
  static final FAST_OPTIONS = CabinetryCncVerifyOptions(spacing: 0.004);

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception(message);
  }

  public static function main():Int {
    try {
      run();
      println("Cabinetry CNC async tests passed");
      return 0;
    } catch (failure:Exception) {
      println('Cabinetry CNC async tests failed: $failure');
      return 1;
    }
  }

  static function loadPlan(source:String):Plan return switch Plan.load(source) {
    case Ok(plan): plan;
    case Err(reason): throw Exception('Failed to load test plan: $reason');
  };

  static function readSource(relative:String):String return switch Files.readText(TestPaths.of(relative)) {
    case Ok(text): text;
    case Err(error): throw Exception('Failed to read $relative: $error');
  };

  static function kitchenPlan():Plan return loadPlan(readSource("aec/cabinetry/examples/kitchen.hxon"));

  static function fullKitchenPlan():Plan return loadPlan(readSource("aec/cabinetry/examples/kitchen-full.hxon"));

  static function emptyPlan():Plan return loadPlan('Building "Empty" #1 {\n'
    + '  partition = "e1"\n'
    + '  assembly "Wall" #e1 { layer "Core" #e11 { thickness = 100mm } }\n'
    + '  level "Ground" #10 {\n'
    + '    elevation = 0mm\n'
    + '    height = 2700mm\n'
    + '    partition "Plain wall" #a1 { assembly = "e1" startX = 0mm startY = 0mm endX = 3000mm endY = 0mm }\n'
    + '  }\n'
    + '}\n');

  static function run():Void {
    final kitchen = kitchenPlan();
    final empty = emptyPlan();

    TestEventRuntime.withEvents(events -> {
      testVerifyAsyncViaEventPump(events, kitchen, empty);
      return true;
    });
    testDoubleLaunchGuardAndDisposedStaleCleanup(kitchen);
    testDocumentSwitchStaleDisposal(kitchen);
    testInvalidationDoesNotClobberNewerJob(kitchen);
    testErrorResetAndSyncFallback(kitchen, empty);
    testExtensionMapClearDisposesInFlightSession(kitchen);
    testHoldDownProfileSwitchingAndLiveInspectorRebuild(kitchen);
    testShopFloor3dStockVerificationPassesWithDadosDrillsAndHingeCups(kitchen);
    testFullKitchen3dStockVerificationUnderShopFloorAndVacuumTable(fullKitchenPlan());
  }

  static function pollUntil(events:EventPump, done:() -> Bool, label:String):Void {
    final started = Instant.now();
    while (!done()) {
      check(started.elapsed() < LIMIT_SECONDS, 'Timed out waiting for $label');
      if (!events.poll()) events.wait(1);
    }
  }

  static function testVerifyAsyncViaEventPump(events:EventPump, kitchen:Plan, empty:Plan):Void {
    var received:Null<Result<CabinetryCncPreviewResult, String>> = null;
    CabinetryCncExtension.verifyAsync(EventPumpScheduler(events), kitchen, result -> {
      received = result;
    }, FAST_OPTIONS);
    pollUntil(events, () -> received != null, "verifyAsync kitchen");
    final preview = switch received {
      case Ok(value): value;
      case Err(reason): throw Exception('Expected valid cabinetry CNC preview, got Err: $reason');
      case null: throw Exception("Missing verifyAsync result");
    };
    defer preview.session.dispose();
    check(preview.checks.length >= 1, "at least one nested millwork sheet verified");
    check(preview.previewCheck.sheet.sheetIndex == 1, "preview sheet defaults to Sheet 1");
    check(preview.previewCheck.verification.moveCount > 0, "verified sheet has CNC moves");
    check(preview.previewCheck.verification.rapidContacts == 0, "verified sheet has no rapid contacts");
    check(preview.previewCheck.verification.collisions == 0, "verified sheet has no collisions");
    check(preview.session.moveCount() == preview.previewCheck.verification.moveCount,
      "returned session matches verification move count");
    check(!preview.session.disposed, "returned session is live until caller disposes it");
    final direct = switch CabinetryCncExtension.buildPreviewAndVerifyAll(kitchen, 0, FAST_OPTIONS.profile,
      FAST_OPTIONS.spacing) {
        case Ok(value): value;
        case Err(reason): throw Exception('Direct buildPreviewAndVerifyAll failed: $reason');
      };
    defer direct.session.dispose();
    check(preview.checks.length == direct.checks.length && preview.summary == direct.summary,
      "off-thread verification matches direct buildPreviewAndVerifyAll summary");
    preview.session.dispose();
    check(preview.session.disposed, "caller disposal releases StockSimulationSession");

    var emptyResult:Null<Result<CabinetryCncPreviewResult, String>> = null;
    CabinetryCncExtension.verifyAsync(EventPumpScheduler(events), empty, result -> {
      emptyResult = result;
    }, FAST_OPTIONS);
    pollUntil(events, () -> emptyResult != null, "verifyAsync empty");
    switch emptyResult {
      case Err(reason):
        check(reason.contains("No nested millwork sheets"), 'unexpected empty error: $reason');
      case Ok(unexpected):
        unexpected.session.dispose();
        throw Exception("Empty building unexpectedly produced a preview");
      case null:
        throw Exception("Missing empty verifyAsync result");
    }
  }

  static function testDoubleLaunchGuardAndDisposedStaleCleanup(kitchen:Plan):Void {
    final scheduler = DeferredScheduler();
    final jobState = CabinetryCncJobState();
    var completed = 0;
    var staleDisposedSessions = 0;

    final startedFirst = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen, {stillValid: () -> true,
      onComplete: result -> {
        completed++;
        if (result is Ok(preview)) preview.session.dispose();
      },
        onStaleDisposed: hadSession -> if (hadSession) staleDisposedSessions++}, FAST_OPTIONS);
    check(startedFirst && jobState.running && jobState.generation == 1, "first job starts and marks running");

    // Overlapping second launch must be rejected immediately while first is in flight.
    final startedSecond = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen, {stillValid: () -> true,
      onComplete: result -> {
        completed++;
        if (result is Ok(preview)) preview.session.dispose();
      }
    }, FAST_OPTIONS);
    check(!startedSecond && jobState.running && jobState.generation == 1,
      "concurrent second launch is rejected while running");

    // Wait for worker to finish building a real StockSimulationSession, then close document before delivery.
    scheduler.waitForTasks(1);
    jobState.dispose();
    check(jobState.disposed && !jobState.running && jobState.generation == 2,
      "dispose marks jobState disposed and bumps generation");

    check(scheduler.drain() == 1, "drains the stale completion callback");
    check(completed == 0, "stale disposed job does not invoke onComplete");
    check(staleDisposedSessions == 1, "stale disposed job disposes its built StockSimulationSession");

    // Disposed state must refuse subsequent launches.
    final startedAfterDispose = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen, {
      stillValid: () -> true,
      onComplete: result -> if (result is Ok(preview)) preview.session.dispose()
    }, FAST_OPTIONS);
    check(!startedAfterDispose, "disposed jobState refuses new runs");
  }

  static function testDocumentSwitchStaleDisposal(kitchen:Plan):Void {
    final scheduler = DeferredScheduler();
    final jobState = CabinetryCncJobState();
    var sameDocument = true;
    var completed = 0;
    var staleDisposedSessions = 0;

    final started = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen, {stillValid: () -> sameDocument,
      onComplete: result -> {
        completed++;
        if (result is Ok(preview)) preview.session.dispose();
      },
        onStaleDisposed: hadSession -> if (hadSession) staleDisposedSessions++}, FAST_OPTIONS);
    check(started && jobState.running, "job starts before document switch");

    scheduler.waitForTasks(1);
    sameDocument = false;
    check(scheduler.drain() == 1, "delivers stale completion after document switch");
    check(!jobState.running, "running flag clears even when stillValid is false");
    check(completed == 0 && staleDisposedSessions == 1,
      "document switch disposes StockSimulationSession instead of applying to wrong document");

    // Guard is cleanly reset so a later run on the active document succeeds.
    sameDocument = true;
    final restarted = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen,
      {stillValid: () -> sameDocument,
      onComplete: result -> {
        completed++;
        switch result {
          case Ok(preview):
            check(preview.session.moveCount() > 0, "restarted job delivers valid session");
            preview.session.dispose();
            check(preview.session.disposed, "restarted session disposes cleanly");
          case Err(reason):
            throw Exception('Restarted job failed: $reason');
        }
      }
    }, FAST_OPTIONS);
    check(restarted && jobState.running, "restarted job launches after stale cleanup");
    scheduler.waitForTasks(1);
    check(scheduler.drain() == 1, "restarted job completes");
    check(completed == 1 && !jobState.running, "restarted job completes and resets running");
  }

  static function testInvalidationDoesNotClobberNewerJob(kitchen:Plan):Void {
    final scheduler = DeferredScheduler();
    final jobState = CabinetryCncJobState();
    var job1Completed = 0;
    var job1StaleDisposed = 0;
    var job2Completed = 0;

    final started1 = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen, {stillValid: () -> true,
      onComplete: result -> {
        job1Completed++;
        if (result is Ok(preview)) preview.session.dispose();
      },
        onStaleDisposed: hadSession -> if (hadSession) job1StaleDisposed++}, FAST_OPTIONS);
    check(started1, "job 1 starts");
    scheduler.waitForTasks(1);

    // Invalidate job 1 before its callback runs, then start job 2 immediately.
    jobState.invalidate();
    final started2 = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen, {stillValid: () -> true,
      onComplete: result -> {
        job2Completed++;
        switch result {
          case Ok(preview): preview.session.dispose();
          case Err(reason): throw Exception('Job 2 failed: $reason');
        }
      }
    }, FAST_OPTIONS);
    check(started2 && jobState.running, "job 2 starts while job 1 delivery is pending");
    scheduler.waitForTasks(1);

    // Step 1 delivers job 1: must dispose job 1's session WITHOUT clearing job 2's running flag.
    check(scheduler.step(), "step delivers job 1");
    check(job1Completed == 0 && job1StaleDisposed == 1 && jobState.running,
      "stale job 1 delivery disposes its session without clobbering job 2 running state");

    // Step 2 delivers job 2 cleanly.
    check(scheduler.step(), "step delivers job 2");
    check(job2Completed == 1 && !jobState.running, "job 2 completes and clears running state");
  }

  static function testErrorResetAndSyncFallback(kitchen:Plan, empty:Plan):Void {
    final scheduler = DeferredScheduler();
    final jobState = CabinetryCncJobState();
    var errMessage = "";

    final startedErr = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, empty, {stillValid: () -> true,
      onComplete: result -> switch result {
        case Err(reason): errMessage = reason;
        case Ok(preview):
          preview.session.dispose();
          throw Exception("Expected Err for empty building");
      }
    }, FAST_OPTIONS);
    check(startedErr && jobState.running, "error job marks running while pending");
    scheduler.waitForTasks(1);
    check(scheduler.drain() == 1, "delivers Err result");
    check(!jobState.running && errMessage.contains("No nested millwork sheets"),
      'Err completion resets running flag cleanly: $errMessage');

    // Headless synchronous fallback (`scheduler == null`) runs through the same guard and resets cleanly.
    var syncMoves = 0;
    final startedSync = CabinetryCncExtension.verifyWithGuard(null, jobState, kitchen, {stillValid: () -> true,
      onComplete: result -> switch result {
        case Ok(preview):
          syncMoves = preview.session.moveCount();
          preview.session.dispose();
        case Err(reason):
          throw Exception('Sync fallback failed: $reason');
      }
    }, FAST_OPTIONS);
    check(startedSync && !jobState.running && syncMoves > 0,
      "null-scheduler fallback completes synchronously and clears running state");
  }

  static function testExtensionMapClearDisposesInFlightSession(kitchen:Plan):Void {
    final scheduler = DeferredScheduler();
    final extensions = ExtensionMap();
    defer extensions.dispose();
    final jobState = extensions.getOrCreate(CabinetryCncJobState.DOC_KEY, () -> CabinetryCncJobState());
    var completed = 0;
    var staleDisposed = 0;

    final started = CabinetryCncExtension.verifyWithGuard(scheduler, jobState, kitchen, {stillValid: () -> true,
      onComplete: result -> {
        completed++;
        if (result is Ok(preview)) preview.session.dispose();
      },
        onStaleDisposed: hadSession -> if (hadSession) staleDisposed++}, FAST_OPTIONS);
    check(started && jobState.running, "extension-scoped job starts");
    scheduler.waitForTasks(1);

    // Clearing documentSession.extensions (new document / tab close) disposes CabinetryCncJobState.
    final cachedA = jobState.nestingFor(kitchen, CabinetryCncExtension.defaultProfile());
    final cachedB = jobState.nestingFor(kitchen, CabinetryCncExtension.defaultProfile());
    check(cachedA != null && cachedB != null && cachedA.sheets == cachedB.sheets,
      "CabinetryCncJobState.nestingFor caches CNC nesting per (Plan, RouterProfile)");

    extensions.clear();
    check(jobState.disposed && !jobState.running, "ExtensionMap.clear() disposes CabinetryCncJobState");
    check(scheduler.drain() == 1, "delivers completion after ExtensionMap.clear()");
    check(completed == 0 && staleDisposed == 1,
      "ExtensionMap.clear() causes in-flight StockSimulationSession to dispose cleanly");
  }

  static function testShopFloor3dStockVerificationPassesWithDadosDrillsAndHingeCups(kitchen:Plan):Void {
    // 1. Default desktop CabinetryCncExtension uses 8 mm CNC kerf + RouterProfile.shopFloor("linuxcnc"),
    //    so EVERY sheet of kitchen.hxon passes 3D gouge & collision verification out of the box!
    final result = CabinetryCncExtension.buildPreviewAndVerifyAll(kitchen, 0, null, 0.002);
    final preview = switch result {
      case Ok(v): v;
      case Err(reason): throw Exception('Shop-floor 3D verification failed: $reason');
    };
    defer preview.session.dispose();
    var totalDados = 0;
    var totalDrills = 0;
    var totalHinges = 0;
    for (sheetCheck in preview.checks) {
      totalDados += sheetCheck.program.summary.dadoCount;
      totalDrills += sheetCheck.program.summary.drillCount;
      totalHinges += sheetCheck.program.summary.hingeBoreCount;
      check(sheetCheck.verification.rapidContacts == 0,
        'Sheet ${sheetCheck.sheet.sheetIndex} had ${sheetCheck.verification.rapidContacts} rapid contacts');
      check(sheetCheck.verification.collisions == 0,
        'Sheet ${sheetCheck.sheet.sheetIndex} had ${sheetCheck.verification.collisions} collisions');
      check(sheetCheck.verification.passed,
        'Sheet ${sheetCheck.sheet.sheetIndex} failed 3D verify: ${sheetCheck.summary}');
    }
    check(totalDados > 0, "Expected milled back dados across kitchen sheets");
    check(totalDrills > 0, "Expected System-32 shelf-pin drills across kitchen sheets");
    check(totalHinges > 0, "Expected 35 mm hinge-cup bores across kitchen sheets");
    check(preview.summary.contains("dados") && preview.summary.contains("drills")
      && preview.summary.contains("hinge cups"),
      'Expected shop-floor counts in verification summary: ${preview.summary}');

    // 2. Vacuum-table OnionSkin(0.3) + 24 mm ramped lead-ins also passes 3D verification across EVERY kitchen sheet.
    final vacProfile = RouterProfile.vacuumTable("linuxcnc");
    final vacResult = CabinetryCncExtension.buildPreviewAndVerifyAll(kitchen, 0, vacProfile, 0.002);
    final vacPreview = switch vacResult {
      case Ok(v): v;
      case Err(reason): throw Exception('Vacuum-table 3D verification failed: $reason');
    };
    defer vacPreview.session.dispose();
    for (sheetCheck in vacPreview.checks) {
      check(sheetCheck.verification.rapidContacts == 0,
        'Vacuum sheet ${sheetCheck.sheet.sheetIndex} had ${sheetCheck.verification.rapidContacts} rapid contacts');
      check(sheetCheck.verification.collisions == 0,
        'Vacuum sheet ${sheetCheck.sheet.sheetIndex} had ${sheetCheck.verification.collisions} collisions');
      check(sheetCheck.verification.passed,
        'Vacuum sheet ${sheetCheck.sheet.sheetIndex} failed 3D verify: ${sheetCheck.summary}');
    }

    // 3. Direct PanelTargetMesh.build + SheetBoardSpec.euroCnc carcass & door sheets pass 3D verification
    //    under BOTH RouterProfile.shopFloor("linuxcnc") (ramped tabs) AND RouterProfile.vacuumTable("linuxcnc") (onion-skin).
    final cab = switch CabinetUnits.baseCabinet(BaseCabinetSpec("shop1", widthMm: 600.0, depthMm: 560.0,
      heightMm: 720.0, shelfCount: 1, doorCount: 1)) {
        case Ok(u): u;
        case Err(reason): throw Exception(reason);
      };
    final nesting = switch PanelNesting.nest(cab.panels, SheetBoardSpec.euroCnc()) {
      case Ok(n): n;
      case Err(reason): throw Exception(reason);
    };
    for (profile in [RouterProfile.shopFloor("linuxcnc"), RouterProfile.vacuumTable("linuxcnc")]) {
      for (sheet in nesting.sheets) {
        final prog = PanelCnc.generateSheet(sheet, profile);
        final targetMesh = PanelTargetMesh.build(sheet, profile);
        final session = switch StockSimulationSession.fromToolpathProgram(prog.program, 0.002, {
          positions: targetMesh.positions,
          indices: targetMesh.indices
        }) {
          case Ok(s): s;
          case Err(reason): throw Exception('Sheet ${sheet.sheetIndex} simulation failed: $reason');
        };
        defer session.dispose();
        final v = session.verify();
        check(v.rapidContacts == 0 && v.collisions == 0 && v.passed,
          'CNC sheet ${sheet.sheetIndex} (${sheet.material}) failed 3D verify: gouge=${v.deepestGougeMm} mm');
      }
    }
  }

  static function testHoldDownProfileSwitchingAndLiveInspectorRebuild(kitchen:Plan):Void {
    final jobState = CabinetryCncJobState();
    check(jobState.holdDownMode == CncHoldDownMode.Tabs, "holdDownMode defaults to Tabs");
    check(jobState.profile() == RouterProfile.shopFloor("linuxcnc"),
      "Tabs holdDownMode resolves to shopFloor(linuxcnc)");
    jobState.holdDownMode = CncHoldDownMode.OnionSkin;
    check(jobState.profile() == CabinetryCncExtension.vacuumTableProfile()
      && jobState.profile() == RouterProfile.vacuumTable("linuxcnc"),
      "OnionSkin holdDownMode resolves to vacuumTable(linuxcnc)");
    jobState.holdDownMode = CncHoldDownMode.None;
    check(jobState.profile().holdDown == materia.cabinetry.PanelCnc.HoldDownStrategy.None,
      "None holdDownMode resolves to HoldDownStrategy.None");
    jobState.holdDownMode = CncHoldDownMode.Tabs;
    check(jobState.profile() == CabinetryCncExtension.defaultProfile(),
      "switching back to Tabs restores shopFloor(linuxcnc)");

    // Live Inspector "Hold-down" property rebuilds the active sheet session in place on EditorScene.
    final scene = EditorScene([]);
    defer scene.dispose();
    CabinetryCncExtension.attachToScene(scene, () -> kitchen, () -> jobState);
    final initial = switch CabinetryCncExtension.buildFirstSheetPreview(kitchen, 0, jobState.profile(), 0.004) {
      case Ok(v): v;
      case Err(reason): throw Exception('Initial sheet preview failed: $reason');
    };
    final uri = CabinetryCncExtension.sheetUri(initial.check.sheet.sheetIndex);
    final store = scene.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
    store.offer(uri, initial.session);
    defer store.withdraw(uri);
    check(StockSimulationKind.createStockSimulation(scene, uri, {
      width: initial.session.width,
      height: initial.session.height,
      depth: initial.session.depth
    }, "Sheet 1"), "create millwork stock simulation");
    final id = scene.selectedId;
    final tabsSession = StockSimulationRenderContributor.sessionFor(scene, id);

    var holdDownDesc:Null<haxeon.ui.properties.PropertyDescriptor> = null;
    for (prop in scene.properties()) {
      if (prop.label == "Hold-down") {
        holdDownDesc = prop;
        break;
      }
    }
    final prop = holdDownDesc ?? throw Exception("Missing Hold-down inspector property");
    check(PropertyValue.same(prop.readValue(), PropertyValue.Enum("tabs")),
      "Hold-down property reads initial tabs mode");
    switch PropertyBinding(prop, scene.context()).apply(PropertyValue.Enum("onion-skin")) {
      case Applied:
      case other:
        throw Exception('Expected Hold-down toggle to apply, got $other');
    }
    check(jobState.holdDownMode == CncHoldDownMode.OnionSkin, "Hold-down property updates jobState.holdDownMode");
    check(PropertyValue.same(prop.readValue(), PropertyValue.Enum("onion-skin")),
      "Hold-down property reads updated onion-skin mode");
    final vacuumSession = StockSimulationRenderContributor.sessionFor(scene, id);
    check(vacuumSession != tabsSession, "toggling Hold-down rebuilds the live StockSimulationSession");
    check(vacuumSession.moveCount() > 0 && vacuumSession.rapidContacts() == 0 && vacuumSession.collisions() == 0,
      "rebuilt vacuum-table session has valid collision-free moves");
  }

  static function testFullKitchen3dStockVerificationUnderShopFloorAndVacuumTable(fullKitchen:Plan):Void {
    final report = BuildingMillwork.analyzeForCnc(fullKitchen, RouterProfile.shopFloor("linuxcnc"));
    check(report.hasMillwork() && report.units.length == 7,
      "kitchen-full.hxon has drawer + sink + hob + tall + 2 wall units + countertop");
    final worktop = report.units.find(u -> u.kind == MillworkKind.Countertop)
      ?? throw Exception("Missing countertop in kitchen-full.hxon");
    check(worktop.cutouts.length == 2, "kitchen-full.hxon worktop carries sink and hob cutouts");
    final worktopBoard = SheetBoardSpec.forMode(SheetCuttingMode.CncRouter, 38.0);
    final worktopNest = switch PanelNesting.nest(worktop.panels, worktopBoard) {
      case Ok(n): n;
      case Err(reason): throw Exception('Failed to nest kitchen-full worktop: $reason');
    };
    check(worktopNest.sheets.length == 1, "kitchen-full worktop nests on 1 slab");

    for (entry in [
      {label: "shopFloor", profile: RouterProfile.shopFloor("linuxcnc")},
      {label: "vacuumTable", profile: RouterProfile.vacuumTable("linuxcnc")}
    ]) {
      final result = CabinetryCncExtension.buildPreviewAndVerifyAll(fullKitchen, 0, entry.profile, 0.002);
      final preview = switch result {
        case Ok(v): v;
        case Err(reason): throw Exception('kitchen-full ${entry.label} 3D verify failed: $reason');
      };
      defer preview.session.dispose();
      check(preview.checks.length >= 3, 'kitchen-full ${entry.label}: expected >= 3 nested sheets');
      var totalDados = 0;
      var totalDrills = 0;
      var totalHinges = 0;
      for (sheetCheck in preview.checks) {
        totalDados += sheetCheck.program.summary.dadoCount;
        totalDrills += sheetCheck.program.summary.drillCount;
        totalHinges += sheetCheck.program.summary.hingeBoreCount;
        check(sheetCheck.verification.rapidContacts == 0,
          'kitchen-full ${entry.label} Sheet ${sheetCheck.sheet.sheetIndex} rapidContacts='
          + '${sheetCheck.verification.rapidContacts}');
        check(sheetCheck.verification.collisions == 0,
          'kitchen-full ${entry.label} Sheet ${sheetCheck.sheet.sheetIndex} collisions='
          + '${sheetCheck.verification.collisions}');
        check(sheetCheck.verification.passed,
          'kitchen-full ${entry.label} Sheet ${sheetCheck.sheet.sheetIndex} failed: ${sheetCheck.summary}');
      }
      check(totalDados > 0, 'kitchen-full ${entry.label}: expected back/drawer dados');
      check(totalDrills > 0, 'kitchen-full ${entry.label}: expected System-32 shelf-pin drills');
      check(totalHinges > 0, 'kitchen-full ${entry.label}: expected 35 mm hinge-cup bores');

      // Also 3D-verify the 38 mm worktop slab carrying the sink & hob cutouts under the same profile.
      final wtSheet = worktopNest.sheets[0];
      final wtProg = PanelCnc.generateSheet(wtSheet, entry.profile);
      check(wtProg.summary.cutoutCount == 2,
        'kitchen-full ${entry.label} worktop cutouts=${wtProg.summary.cutoutCount}');
      final wtTarget = PanelTargetMesh.build(wtSheet, entry.profile);
      final wtSession = switch StockSimulationSession.fromToolpathProgram(wtProg.program, 0.002, {
        positions: wtTarget.positions,
        indices: wtTarget.indices
      }) {
        case Ok(s): s;
        case Err(reason): throw Exception('kitchen-full ${entry.label} worktop sim failed: $reason');
      };
      defer wtSession.dispose();
      final wtVerify = wtSession.verify();
      check(wtVerify.rapidContacts == 0 && wtVerify.collisions == 0 && wtVerify.passed,
        'kitchen-full ${entry.label} worktop 3D verify failed: rapid=${wtVerify.rapidContacts}, '
        + 'collisions=${wtVerify.collisions}, gouge=${wtVerify.deepestGougeMm} mm');
    }
  }
}
