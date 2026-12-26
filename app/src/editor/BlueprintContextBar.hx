package app.editor;

import app.BlueprintAssemblySession;
import app.BlueprintScene;
import app.Main.ReferenceEditorApp;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;

/** Snapshot summary of the interactive 3D assembly quick bar state. */
typedef BlueprintContextBarSummary = {
  final snapActive:Bool;
  final explodePercent:Int;
  final clashCount:Int;
  final floatingMateCount:Int;
  final checked:Bool;
}

/**
 * Floating bottom-center 3D viewport quick bar for open `.assembly.hxon` assemblies:
 * one-click Port Snap Mate, live Physical Integrity / Clash Check with 3D red/amber highlights,
 * Explode factor presets (0% / 50% / 100%, shared with 2D Mechanical Drawings), and 2D Drawing launcher.
 */
@:access(app.Main.ReferenceEditorApp)
class BlueprintContextBar {
  /** Summarize current mate/explode/clash state for UI rendering and unit tests. */
  public static function describe(blueprint:Null<BlueprintAssemblySession>):Null<BlueprintContextBarSummary> {
    if (blueprint == null || blueprint.closed) return null;
    final eval = blueprint.evaluated();
    if (eval == null || eval.resolved.length == 0) return null;
    final report = blueprint.lastIntegrityReport();
    return {
      snapActive: blueprint.portSnapTool.active,
      explodePercent: Math.round(blueprint.explodeFactor * 100.0),
      clashCount: report == null ? 0 : report.overlaps.length,
      floatingMateCount: blueprint.integrityOverlay.floatingMateLinks.length,
      checked: report != null
    };
  }

  /** Build the floating viewport overlay bar when an `.assembly.hxon` assembly is open. */
  public static function buildLayer(app:ReferenceEditorApp):Null<View> {
    if (app.documents.blocked() || app.simulation.isActive()) return null;
    final blueprint = app.session.blueprintAssembly;
    final info = describe(blueprint);
    if (blueprint == null || info == null) return null;
    final tokens = app.appearance.theme.tokens;
    final rowStyle = new LayoutStyle {
      childGap = 6.0,
      rowGap = 4.0,
      childAlignY = LayoutAlignmentY.Center,
      wrapMode = LayoutWrapMode.Wrap
    };

    final clashLabel = !info.checked ? "Check Clashes"
      : (info.clashCount == 0 && info.floatingMateCount == 0 ? "Clashes: 0"
        : 'Clashes: ${info.clashCount}');
    final snapLabel = info.snapActive ? "Snap Mate (Active)" : "Snap Mate";

    final items:Array<Keyed> = [
      new Keyed("bp-ctx-title", new Text("Assembly", null, tokens.textSecondary)),
      new Keyed("bp-snap", new Button(snapLabel, null, () -> {
        _ = blueprint.togglePortSnapMode();
        app.invalidateView();
      }, true, info.snapActive ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      new Keyed("bp-clash", new Button(clashLabel, null, () -> {
        _ = blueprint.runIntegrityCheck();
        blueprint.setIntegrityHighlightsEnabled(true);
        BlueprintScene.applyIntegrityHighlights(app.scene, blueprint.integrityOverlay);
        app.invalidateView();
      }, true, info.clashCount > 0 ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      new Keyed("bp-exp-0", new Button("0%", null, () -> {
        blueprint.setExplodeFactor(0.0);
        app.invalidateView();
      }, true, info.explodePercent == 0 ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      new Keyed("bp-exp-50", new Button("Explode 50%", null, () -> {
        blueprint.setExplodeFactor(0.5);
        app.invalidateView();
      }, true, info.explodePercent == 50 ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      new Keyed("bp-exp-100", new Button("100%", null, () -> {
        blueprint.setExplodeFactor(1.0);
        app.invalidateView();
      }, true, info.explodePercent == 100 ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      new Keyed("bp-drawing", new Button("2D Drawing", null, () -> {
        _ = app.commands.execute("workspace.show.drawing");
        app.invalidateView();
      }, true, ButtonVariant.Secondary))
    ];
    final card = ViewportOverlayCard.card([new Keyed("bp-ctx-row", new Row(items, rowStyle))], tokens,
      LayoutAxis.fit(0.0, 640.0), new Insets(10.0, 6.0, 10.0, 6.0), 8.0, 1.0, 1.0);
    return ViewportOverlayCard.cornerLayer("blueprint-context-bar", card, LayoutAlignmentX.Center,
      LayoutDistribution.End);
  }
}
