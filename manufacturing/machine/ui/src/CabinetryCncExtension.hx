package materia.machine.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.arch.Plan;
import materia.bim.ui.ArchitectureSession;
import materia.building.BuildingMillwork;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelCnc.SheetCncProgram;
import materia.cabinetry.PanelNesting.NestedSheet;
import materia.machine.process.cnc.StockSimulationSession;
import materia.machine.process.cnc.StockSimulationSession.StockSimulationVerification;
import materia.machine.ui.StockSimulationKind.StockSceneSurfaces;
import materia.machine.ui.StockSimulationKind.StockSimulationSceneSurface;
import materia.machine.ui.StockSimulationKind.StockSimulationStore;
import std.text.Numbers;

/** Result of generating and 3D-verifying one nested cabinetry CNC sheet via `materia.stock`. */
struct CabinetryCncSheetCheck {
  public final sheet:NestedSheet;
  public final program:SheetCncProgram;
  public final verification:StockSimulationVerification;
  public final summary:String;
}

/**
 * Bridges BIM cabinetry millwork (`BuildingMillwork` + `PanelCnc`) into the desktop editor's
 * 3D `materia.stock` simulation and `CamJobToolpathOverlay` ribbons without pulling native
 * `materia-stock` into pure-data `materia-cabinetry` or Wasm-GC `materia.bim.ui`.
 */
class CabinetryCncExtension implements EditorExtension {
  public static inline final COMMAND_PREVIEW = "aec.preview-millwork-cnc";

  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.cabinetry-cnc", displayName: "Cabinetry CNC preview",
      dependsOn: ["materia.bim.ui", "materia.machine.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("bim", () -> WorkbenchContribution(commandIds: [COMMAND_PREVIEW],
      registerCommands:));

  static function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    function architecture():Null<ArchitectureSession>
      return host.documentSession.extensions.get(ArchitectureSession.DOC_KEY);
    function stockScene():Null<StockSimulationSceneSurface>
      return StockSceneSurfaces.of(host.sceneSurface);

    commands.register(Command(COMMAND_PREVIEW, "Millwork: 3D CNC sheet preview & verify", () -> {
      final arch = architecture();
      final scene = stockScene();
      if (arch == null || scene == null) return;
      final preview = switch buildPreviewAndVerifyAll(arch.plan) {
        case Ok(value): value;
        case Err(reason):
          host.reportFailure("Millwork CNC: " + reason);
          return;
      };
      final sheet = preview.previewCheck.sheet;
      final size = {
        width: preview.session.width,
        height: preview.session.height,
        depth: preview.session.depth
      };
      final label = 'Millwork Sheet ${sheet.sheetIndex} (${sheet.material} ${sheet.thicknessMm}mm)';
      final store = scene.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
      store.offerStandalone(preview.session);
      defer store.withdrawStandalone();
      var created = false;
      host.runSceneEdit("Could not open 3D cabinetry CNC preview", () -> {
        created = scene.createStockSimulation(null, size, label);
        return created;
      });
      if (created) {
        host.log(preview.summary);
        host.invalidateView();
      }
    }, null, () -> !host.isDocumentBlocked() && architecture() != null && host.canEditObjects()
      && stockScene()?.canCreate() == true));
  }

  /**
   * Analyze millwork for `plan`, generate CNC router programs, and build + verify a live
   * `StockSimulationSession` (with target panel mesh for deviation/gouge checks) for `sheetIndex`.
   * Caller owns and must dispose the returned `session`.
   */
  public static function buildFirstSheetPreview(plan:Plan, sheetIndex:Int = 0,
      ?profile:RouterProfile, ?spacing:Float):Result<{
        check:CabinetryCncSheetCheck,
        session:StockSimulationSession
      }, String> {
    final report = BuildingMillwork.analyze(plan);
    final nesting = report.nesting;
    if (nesting == null || nesting.sheets.length == 0)
      return Err("No nested millwork sheets found in this building");
    if (sheetIndex < 0 || sheetIndex >= nesting.sheets.length)
      return Err('Sheet index $sheetIndex out of range (0..${nesting.sheets.length - 1})');
    return verifySheet(nesting.sheets[sheetIndex], profile, spacing);
  }

  /**
   * Analyze millwork for `plan`, 3D-verify every nested sheet via `materia.stock`, and keep the
   * live `StockSimulationSession` for `previewIndex` (defaulting to Sheet 1) ready for 3D display.
   * Caller owns and must dispose the returned `session`.
   */
  public static function buildPreviewAndVerifyAll(plan:Plan, previewIndex:Int = 0,
      ?profile:RouterProfile, ?spacing:Float):Result<{
        checks:Array<CabinetryCncSheetCheck>,
        previewCheck:CabinetryCncSheetCheck,
        session:StockSimulationSession,
        summary:String
      }, String> {
    final report = BuildingMillwork.analyze(plan);
    final nesting = report.nesting;
    if (nesting == null || nesting.sheets.length == 0)
      return Err("No nested millwork sheets found in this building");
    if (previewIndex < 0 || previewIndex >= nesting.sheets.length)
      return Err('Sheet index $previewIndex out of range (0..${nesting.sheets.length - 1})');

    final checks:Array<CabinetryCncSheetCheck> = [];
    var previewCheck:Null<CabinetryCncSheetCheck> = null;
    var previewSession:Null<StockSimulationSession> = null;
    defer previewSession?.dispose();

    for (i in 0...nesting.sheets.length) {
      final built = try verifySheet(nesting.sheets[i], profile, spacing);
      checks.push(built.check);
      if (i == previewIndex) {
        previewCheck = built.check;
        previewSession = built.session;
      } else {
        built.session.dispose();
      }
    }

    final keptCheck = previewCheck;
    final keptSession = previewSession;
    if (keptCheck == null || keptSession == null)
      return Err("Internal error: preview sheet was not built");
    previewSession = null;

    final summary = formatMultiSheetSummary(checks, keptCheck);
    return Ok({
      checks: checks,
      previewCheck: keptCheck,
      session: keptSession,
      summary: summary
    });
  }

  static function verifySheet(sheet:NestedSheet, ?profile:RouterProfile, ?spacing:Float):Result<{
    check:CabinetryCncSheetCheck,
    session:StockSimulationSession
  }, String> {
    final prog = PanelCnc.generateSheet(sheet, profile);
    final targetMesh = PanelCnc.targetPanelMesh(sheet);
    final session = try StockSimulationSession.fromToolpathProgram(prog.program, spacing, {
      positions: targetMesh.positions,
      indices: targetMesh.indices
    });
    final verification = session.verify();
    final status = verification.passed ? "PASS" : "CHECK";
    final summary = 'Millwork CNC Sheet ${sheet.sheetIndex} (${sheet.material} ${sheet.thicknessMm}mm): '
      + '${prog.summary.panelCount} panels, ${prog.summary.cutoutCount} cutouts, '
      + '${verification.moveCount} moves, ${verification.rapidContacts} rapid contacts, '
      + '${verification.collisions} collisions, ${Numbers.fixed(verification.deepestGougeMm, 3)} mm max gouge — $status';
    return Ok({
      check: CabinetryCncSheetCheck(sheet, prog, verification, summary),
      session: session
    });
  }

  static function formatMultiSheetSummary(checks:Array<CabinetryCncSheetCheck>,
      previewCheck:CabinetryCncSheetCheck):String {
    if (checks.length == 1) return checks[0].summary;
    var passedCount = 0;
    var totalPanels = 0;
    var totalCutouts = 0;
    var totalMoves = 0;
    var totalRapidContacts = 0;
    var totalCollisions = 0;
    var maxGougeMm = 0.0;
    for (check in checks) {
      if (check.verification.passed) passedCount++;
      totalPanels += check.program.summary.panelCount;
      totalCutouts += check.program.summary.cutoutCount;
      totalMoves += check.verification.moveCount;
      totalRapidContacts += check.verification.rapidContacts;
      totalCollisions += check.verification.collisions;
      if (check.verification.deepestGougeMm > maxGougeMm) maxGougeMm = check.verification.deepestGougeMm;
    }
    final status = passedCount == checks.length ? "PASS" : "CHECK";
    final lines:Array<String> = [
      'Millwork CNC (${checks.length} sheets, previewing Sheet ${previewCheck.sheet.sheetIndex}): '
        + '$passedCount/${checks.length} passed, $totalPanels panels, $totalCutouts cutouts, '
        + '$totalMoves moves, $totalRapidContacts rapid contacts, $totalCollisions collisions, '
        + '${Numbers.fixed(maxGougeMm, 3)} mm max gouge — $status'
    ];
    for (check in checks) lines.push("  " + check.summary);
    return lines.join("\n");
  }
}
