package materia.machine.ui;

import materia.machine.ui.StockSimulationKind.StockSceneSurfaces;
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
import materia.machine.ui.StockSimulationKind.StockSimulationSceneSurface;

/** Result of generating and 3D-verifying one nested cabinetry CNC sheet via StockKit. */
struct CabinetryCncSheetCheck {
  public final sheet:NestedSheet;
  public final program:SheetCncProgram;
  public final verification:StockSimulationVerification;
  public final summary:String;
}

/**
 * Bridges BIM cabinetry millwork (`BuildingMillwork` + `PanelCnc`) into the desktop editor's
 * 3D StockKit simulation and `CamJobToolpathOverlay` ribbons without pulling native StockKit
 * into pure-data `cabinetrykit` or Wasm-GC `materia.bim.ui`.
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
      final preview = switch buildFirstSheetPreview(arch.plan) {
        case Ok(value): value;
        case Err(reason):
          host.reportFailure("Millwork CNC: " + reason);
          return;
      };
      var owned:Null<StockSimulationSession> = preview.session;
      defer owned?.dispose();
      host.runSceneEdit("Could not open 3D cabinetry CNC preview", () -> {
        if (!scene.createStockSimulation()) return false;
        final createdId = scene.selectedId;
        if (createdId == "") return false;
        final handoff = owned;
        if (handoff == null) return false;
        owned = null;
        StockSimulationRenderContributor.attach(scene, createdId, handoff);
        return true;
      });
      if (owned == null) {
        host.log(preview.check.summary);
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
    final sheet = nesting.sheets[sheetIndex];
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
      + '${verification.collisions} collisions, ${verification.deepestGougeMm} mm max gouge — $status';
    return Ok({
      check: CabinetryCncSheetCheck(sheet, prog, verification, summary),
      session: session
    });
  }
}
