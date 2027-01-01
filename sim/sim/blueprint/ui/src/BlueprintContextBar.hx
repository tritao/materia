package materia.sim.blueprint.ui;

import app.core.editor.viewport.ViewportOverlayCard;
import app.core.ui.EditorStyles;
import app.core.ui.SceneSurface;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.ui.CadWorkbench;
import materia.cad.ui.ModelessFaceSketchController;
import materia.cad.ui.PartMaterialDropper;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.TextRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.sim.blueprint.ui.BlueprintMateTool.MateKindOption;
import materia.sim.blueprint.ui.BlueprintMateTool.MatePreviewStatus;
import materia.sim.blueprint.ui.BlueprintMaterialDropper.BlueprintPaintMode;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.BlueprintCopyMode;
import materia.sim.blueprint.ui.BlueprintPatternDraft.PatternKindOption;

/** Snapshot summary of the interactive 3D assembly quick bar state. */
typedef BlueprintContextBarSummary = {
  final snapActive:Bool;
  final explodePercent:Int;
  final clashCount:Int;
  final floatingMateCount:Int;
  final checked:Bool;
  final mateKind:String;
  final mateKindValue:String;
  final mateAlignLabel:String;
  final mateRollDeg:Float;
  final mateDistanceMm:Float;
  final mateAngleDeg:Float;
  final showDistanceInput:Bool;
  final showAngleInput:Bool;
  final previewStatus:Null<String>;
  final previewSummary:String;
  final canConfirmMate:Bool;
  final inferredJointCount:Int;
  final couplingCount:Int;
  final constrainedDragActive:Bool;
  final dragCollisionCount:Int;
  final dragClearanceCount:Int;
  /** Kind of the pattern being created (`"linear"`, `"circular"`, `"mirror"`), or null when none is. */
  final patternKind:Null<String>;
  final patternSummary:String;
  final patternGhostCount:Int;
  /** Whether a plain drag copies the component under it. */
  final copyMode:Bool;
  /** What the current copy gesture shows and accepts, or `""` when there is none. */
  final copyCue:String;
  /** Whether a click paints the component under it. */
  final paintMode:Bool;
  /** Whether the selected occurrence's part can be edited in context. */
  final canEditInContext:Bool;
  /** Banner of the in-context part edit, or null when none is open. */
  final inContextBanner:Null<String>;
}

/**
 * Floating bottom-center 3D viewport quick bar for open `.assembly.hxon` assemblies:
 * - Unified Click-to-Mate with 1-click mate-kind pill switcher (`Fixed | Coaxial | Planar | Parallel |
 *   Perp | Distance | Angle | Revolute | Prismatic`), `Flip`, `90° Roll`, numeric Distance/Angle input,
 *   and live pre-commit solve preview status (`Valid`, `Implied / Redundant`, or `Conflicting`)
 * - Create Pattern on the selected component (`Linear | Circular | Mirror`) with live ghost instances
 * - Edit in Context for a component made from a `.part.hxon`, which replaces the bar with its own banner
 * - Move-Copy (`Ctrl`-drag, or the Copy toggle) with typed spacing, `*N` repeat and `/N` divide
 * - Paint bucket (`B`): click a component to give it the chosen material, `Alt`-click to pick one up
 * - Live Physical Integrity / Clash Check with 3D highlights
 * - Explode factor presets (0% / 50% / 100%, shared with 2D Mechanical Drawings)
 * - 2D Drawing launcher
 */
class BlueprintContextBar {
  /** Summarize current mate/explode/clash/DOF state for UI rendering and unit tests. */
  public static function describe(blueprint:Null<BlueprintAssemblySession>,
      ?scene:SceneSurface):Null<BlueprintContextBarSummary> {
    if (blueprint == null || blueprint.closed) return null;
    // Subscribe reactively so viewport quick-bar clicks (Mate pills, Flip, Roll, Cancel, Explode, Clash)
    // update immediately without waiting for a window resize.
    _ = blueprint.revision;
    _ = blueprint.authoringToolRevision;
    _ = blueprint.explodeRevision;
    _ = blueprint.integrityRevision;
    _ = blueprint.constrainedDragRevision;
    final eval = blueprint.evaluated();
    if (eval == null || eval.resolved.length == 0) return null;
    final report = blueprint.lastIntegrityReport();
    final tool = blueprint.mateTool;
    final activeKind = tool.activeKind();
    final preview = tool.currentPreview;
    final pattern = scene == null ? null : BlueprintPatternDraft.active(scene, blueprint);
    final copyTool = scene == null ? null : BlueprintCopyMode.active(scene);
    return {
      snapActive: tool.active,
      explodePercent: Math.round(blueprint.explodeFactor * 100.0),
      clashCount: report == null ? 0 : report.overlaps.length,
      floatingMateCount: blueprint.integrityOverlay.floatingMateLinks.length,
      checked: report != null,
      mateKind: BlueprintMateTool.kindPillLabel(activeKind),
      mateKindValue: BlueprintMateTool.kindValue(activeKind),
      mateAlignLabel: tool.alignModeLabel(),
      mateRollDeg: tool.rollDeg,
      mateDistanceMm: tool.distanceMm,
      mateAngleDeg: tool.angleDeg,
      showDistanceInput: activeKind == MateKindOption.Distance || activeKind == MateKindOption.Planar,
      showAngleInput: activeKind == MateKindOption.Angle,
      previewStatus: preview?.statusLabel,
      previewSummary: preview?.summary ?? tool.statusMessage,
      canConfirmMate: tool.canConfirm(),
      inferredJointCount: eval.inferredJoints.length,
      couplingCount: eval.couples.length,
      constrainedDragActive: blueprint.constrainedDragActive,
      dragCollisionCount: blueprint.integrityOverlay.dragCollisionCount,
      dragClearanceCount: blueprint.integrityOverlay.dragClearanceCount,
      patternKind: pattern == null ? null : BlueprintPatternDraft.kindValue(pattern.kind),
      patternSummary: pattern?.summary() ?? "",
      patternGhostCount: pattern == null ? 0 : pattern.ghosts().length,
      copyMode: copyTool != null,
      copyCue: if (pattern != null) pattern.cue else copyTool?.statusSummary() ?? "",
      paintMode: scene != null && BlueprintPaintMode.active(scene) != null,
      canEditInContext: scene != null && !blueprint.inContextEdit.active
        && blueprint.inContextEdit.canEdit(BlueprintScene.targetId(blueprint, scene.selectedId)),
      inContextBanner: blueprint.inContextEdit.active ? blueprint.inContextEdit.summary() : null
    };
  }

  /** Build the floating viewport overlay bar when an `.assembly.hxon` assembly is open. */
  public static function buildLayer(host:WorkbenchHost, blueprint:Null<BlueprintAssemblySession>):Null<View> {
    if (host.isDocumentBlocked() || host.isSimulationActive()) return null;
    final scene = host.sceneSurface;
    final info = describe(blueprint, scene);
    if (blueprint == null || info == null) return null;
    final pattern = BlueprintPatternDraft.active(scene, blueprint);
    final tokens = host.themeTokens();
    final rowStyle = LayoutStyle {
      childGap = 3.0,
      rowGap = 4.0,
      childAlignY = LayoutAlignmentY.Center,
      wrapMode = LayoutWrapMode.Wrap
    };

    final banner = info.inContextBanner;
    if (banner != null)
      return barLayer(host, [Keyed("bp-in-context", buildInContextRow(host, blueprint, banner, rowStyle))]);

    final clashLabel = if (!info.checked) "Clashes" else if (info.clashCount == 0 && info.floatingMateCount == 0)
      "Clashes: 0" else 'Clashes: ${info.clashCount}';
    final mateLabel = info.snapActive ? "Mate (Active)" : "Mate";

    final iconSize = Length.px(13.0);
    final btnClasses = [EditorStyles.ContextBarButton];
    final items:Array<Keyed> = [Keyed("bp-ctx-title",
      Text("Assembly", null, tokens.textSecondary, null, TextRole.Caption)),
      Keyed("bp-snap", Button(mateLabel, null, () -> {
        _ = blueprint.bindViewportTools(scene);
        _ = blueprint.toggleMateMode(true);
        host.invalidateView();
      }, true, info.snapActive ? ButtonVariant.Primary : ButtonVariant.Secondary,
        classes: btnClasses, leadingIcon: IconName.Magnet, iconSize:)),
        Keyed("bp-pattern", Button(pattern != null ? "Pattern (Active)" : "Pattern", null, () -> {
      final tools = blueprint.bindViewportTools(scene);
      if (pattern != null) {
        // The draft of a copy gesture belongs to the Copy tool, which is put away with it.
        _ = tools.cancelActive();
      } else if (BlueprintPatternDraft.begin(scene, blueprint) is Err(reason)) {
        host.reportFailure(reason);
      }
      host.invalidateView();
    }, pattern != null || BlueprintPatternDraft.patternSource(scene, blueprint).isOk(),
      pattern != null ? ButtonVariant.Primary : ButtonVariant.Secondary,
      classes: btnClasses, leadingIcon: IconName.Pattern, iconSize:)),
      Keyed("bp-copy", Button(info.copyMode ? "Copy (Active)" : "Copy", null, () -> {
      final tools = blueprint.bindViewportTools(scene);
      if (!tools.deactivateIf(BlueprintCopyMode.ID)) BlueprintCopyMode.enable(scene);
      host.invalidateView();
    }, true, info.copyMode ? ButtonVariant.Primary : ButtonVariant.Secondary,
      classes: btnClasses, leadingIcon: IconName.Copy, iconSize:)),
      Keyed("bp-paint", Button(info.paintMode ? "Paint (Active)" : "Paint", null, () -> {
      _ = BlueprintPaintMode.toggle(scene, blueprint);
      host.invalidateView();
    }, true, info.paintMode ? ButtonVariant.Primary : ButtonVariant.Secondary,
      classes: btnClasses, leadingIcon: IconName.Edit, iconSize:)),
      Keyed("bp-clash", Button(clashLabel, null, () -> {
      _ = blueprint.runIntegrityCheck();
      blueprint.setIntegrityHighlightsEnabled(true);
      BlueprintScene.applySessionHighlights(host.sceneSurface, blueprint);
      host.invalidateView();
    }, true, info.clashCount > 0 ? ButtonVariant.Primary : ButtonVariant.Secondary,
      classes: btnClasses, leadingIcon: info.clashCount > 0 ? IconName.AlertTriangle : IconName.Check, iconSize:,
      accessibilityLabel: info.checked ? clashLabel : "Check Clashes")),
      Keyed("bp-exp-0", Button("0%", null, () -> {
      blueprint.setExplodeFactor(0.0);
      host.invalidateView();
    }, true, info.explodePercent == 0 ? ButtonVariant.Primary : ButtonVariant.Secondary, classes: btnClasses)),
      Keyed("bp-exp-50", Button("50%", null, () -> {
      blueprint.setExplodeFactor(0.5);
      host.invalidateView();
    }, true, info.explodePercent == 50 ? ButtonVariant.Primary : ButtonVariant.Secondary,
      classes: btnClasses, accessibilityLabel: "Explode 50%")),
      Keyed("bp-exp-100", Button("100%", null, () -> {
      blueprint.setExplodeFactor(1.0);
      host.invalidateView();
    }, true, info.explodePercent == 100 ? ButtonVariant.Primary : ButtonVariant.Secondary, classes: btnClasses)),
      Keyed("bp-section", Button("Section", null, () -> {
      _ = host.commands.execute("view.toggle-section-plane");
      host.invalidateView();
    }, true, ButtonVariant.Secondary, classes: btnClasses, leadingIcon: IconName.Slice, iconSize:)),
      Keyed("bp-drawing", Button("2D Drawing", null, () -> {
      _ = host.commands.execute("workspace.show.drawing");
      host.invalidateView();
    }, true, ButtonVariant.Secondary, classes: btnClasses, leadingIcon: IconName.Drawing, iconSize:))];

    if (info.canEditInContext) {
      items.push(Keyed("bp-edit-in-context", Button("Edit in Context", null,
        () -> BlueprintAssemblyCommands.editInContext(host, blueprint), true, ButtonVariant.Secondary,
        classes: btnClasses, leadingIcon: IconName.Cube, iconSize:)));
    }

    if (info.constrainedDragActive) {
      final dragBadge = if (info.dragCollisionCount > 0) {
        Text('Drag Collision: ${info.dragCollisionCount}', null, tokens.danger);
      } else if (info.dragClearanceCount > 0) {
        Text('Clearance: ${info.dragClearanceCount}', null, tokens.warning);
      } else {
        Text("Drag Clear", null, tokens.success);
      };
      items.push(Keyed("bp-drag-status", dragBadge));
    }

    final cardRows:Array<Keyed> = [Keyed("bp-ctx-row", Row(items, rowStyle))];
    if (pattern != null) {
      cardRows.push(Keyed("bp-pattern-pills", buildPatternPillRow(host, pattern, rowStyle)));
      cardRows.push(Keyed("bp-pattern-controls", buildPatternControlsRow(host, pattern, rowStyle)));
    } else if (info.copyMode) {
      cardRows.push(Keyed("bp-copy-controls", buildCopyRow(host, info, rowStyle)));
    } else if (info.paintMode) {
      final paint = BlueprintPaintMode.active(scene);
      if (paint != null) cardRows.push(Keyed("bp-paint-controls", buildPaintRows(host, paint)));
    } else if (info.snapActive) {
      cardRows.push(Keyed("bp-mate-pills", buildMatePillRow(host, blueprint, info, rowStyle)));
      cardRows.push(Keyed("bp-mate-controls", buildMateControlsRow(host, blueprint, info, rowStyle)));
    }

    return barLayer(host, cardRows);
  }

  static function barLayer(host:WorkbenchHost, rows:Array<Keyed>):View {
    final colStyle = LayoutStyle {
      width = LayoutAxis.fit(),
      height = LayoutAxis.fit(),
      childGap = 6.0
    };
    final card = ViewportOverlayCard.card([Keyed("bp-ctx-col", Column(rows, colStyle))], host.themeTokens(),
      LayoutAxis.fit(0.0, 1060.0), Insets(10.0, 6.0, 10.0, 6.0), 8.0, 1.0, 1.0);
    return ViewportOverlayCard.cornerLayer("blueprint-context-bar", card, LayoutAlignmentX.Center,
      LayoutDistribution.End);
  }

  static function buildInContextRow(host:WorkbenchHost, blueprint:BlueprintAssemblySession, banner:String,
      rowStyle:LayoutStyle):View {
    final edit = blueprint.inContextEdit;
    final tokens = host.themeTokens();
    final items:Array<Keyed> = [Keyed("bp-in-context-title", Text(banner)),
      Keyed("bp-in-context-undo", Button("Undo", null, () -> {
        _ = edit.undoInContext();
        host.invalidateView();
      }, edit.editCount > 0, ButtonVariant.Secondary)),
        Keyed("bp-in-context-redo", Button("Redo", null, () -> {
      _ = edit.redoInContext();
      host.invalidateView();
    }, edit.canRedo, ButtonVariant.Secondary)),
      Keyed("bp-in-context-done", Button("Done (Esc)", null,
      () -> BlueprintAssemblyCommands.exitInContext(host, blueprint, true), true, ButtonVariant.Primary)),
      Keyed("bp-in-context-cancel", Button("Cancel", null,
      () -> BlueprintAssemblyCommands.exitInContext(host, blueprint, false), true, ButtonVariant.Secondary))];
    final drawing = edit.sketch?.controller;
    if (drawing == null) {
      items.push(Keyed("bp-in-context-sketch", Button("Sketch on Face", null, () -> {
        _ = edit.beginSketch("line");
        host.invalidateView();
      }, true, ButtonVariant.Secondary)));
    } else {
      for (tool in ModelessFaceSketchController.tools()) {
        final name = tool.name;
        items.push(Keyed("bp-in-context-draw-" + name, Button(tool.label, null, () -> {
          _ = edit.beginSketch(name);
          host.invalidateView();
        }, true, drawing.tool == name ? ButtonVariant.Primary : ButtonVariant.Secondary)));
      }
      items.push(Keyed("bp-in-context-sketch-stop", Button("Stop Sketch", null, () -> {
        edit.endSketch();
        host.invalidateView();
      }, true, ButtonVariant.Secondary)));
    }
    if (edit.message != "") items.push(Keyed("bp-in-context-message", Text(edit.message, null, tokens.danger)));
    return Row(items, rowStyle);
  }

  static function buildPaintRows(host:WorkbenchHost, paint:BlueprintPaintMode):View
    return CadWorkbench.materialPicker(host, {category: paint.category,
      activeId: paint.materialId,
      swatches: PartMaterialDropper.library(paint.category),
      hint: paint.statusSummary() ?? "",
      failed: paint.failed,
      setCategory: name -> paint.setCategory(name),
      choose: id -> {
        _ = paint.choose(id);
      }
    });

  static function buildCopyRow(host:WorkbenchHost, info:BlueprintContextBarSummary, rowStyle:LayoutStyle):View {
    final scene = host.sceneSurface;
    final turning = BlueprintCopyMode.active(scene)?.rotate == true;
    function mode(key:String, label:String, rotate:Bool):Keyed return Keyed(key, Button(label, null, () -> {
      BlueprintCopyMode.enable(scene, rotate);
      host.invalidateView();
    }, true, rotate == turning ? ButtonVariant.Primary : ButtonVariant.Secondary));
    return Row([
      mode("bp-copy-move", "Move", false),
      mode("bp-copy-rotate", "Rotate", true),
      Keyed("bp-copy-cue", Text(info.copyCue, null, host.themeTokens().textSecondary))
    ], rowStyle);
  }

  static function buildPatternPillRow(host:WorkbenchHost, draft:BlueprintPatternDraft, rowStyle:LayoutStyle):View {
    final pills:Array<Keyed> = [];
    for (kind in BlueprintPatternDraft.KINDS) {
      pills.push(Keyed("bp-pattern-kind-" + BlueprintPatternDraft.kindValue(kind),
        Button(BlueprintPatternDraft.kindLabel(kind), null, () -> {
          draft.setKind(kind);
          host.invalidateView();
        }, true, kind == draft.kind ? ButtonVariant.Primary : ButtonVariant.Secondary)));
    }
    final role = draft.kind == PatternKindOption.Mirror ? "Normal " : "Axis ";
    for (axis in BlueprintPatternDraft.AXES) {
      pills.push(Keyed("bp-pattern-axis-" + axis, Button(role + axis, null, () -> {
        _ = draft.setAxis(axis);
        host.invalidateView();
      }, true, axis == draft.axis() ? ButtonVariant.Primary : ButtonVariant.Secondary)));
    }
    return Row(pills, rowStyle);
  }

  static function buildPatternControlsRow(host:WorkbenchHost, draft:BlueprintPatternDraft,
      rowStyle:LayoutStyle):View {
    final tokens = host.themeTokens();
    final controls:Array<Keyed> = [];
    function stepper(key:String, label:String, value:Int, apply:(Int) -> Bool):Void {
      function step(delta:Int):() -> Void return () -> {
        _ = apply(value + delta);
        host.invalidateView();
      };
      controls.push(Keyed(key + "-less", Button("−", null, step(-1), true, ButtonVariant.Secondary,
        accessibilityLabel: "Fewer: " + label)));
      controls.push(Keyed(key, Text('$label $value')));
      controls.push(Keyed(key + "-more", Button("+", null, step(1), true, ButtonVariant.Secondary,
        accessibilityLabel: "More: " + label)));
    }
    function field(key:String, title:String, text:String, fieldWidth:Float, apply:(String) -> Bool):Void {
      final style = LayoutStyle {
        width = LayoutAxis.fixed(fieldWidth),
        height = LayoutAxis.fixed(28.0)
      };
      controls.push(Keyed(key, TextField(text, nextText -> {
        _ = apply(nextText);
        host.invalidateView();
      }, style, label: title)));
    }
    function number(key:String, label:String, value:Float, apply:(Float) -> Bool):Void
      field(key, label, BlueprintQuantityInput.formatNumber(value, 2), 84.0, text -> draft.setNumber(text, apply));

    switch draft.kind {
      case Linear:
        stepper("bp-pattern-count", "Count", draft.count, value -> draft.setCount(value));
        number("bp-pattern-spacing", "Spacing (mm)", draft.spacingMm, value -> draft.setSpacing(value));
        stepper("bp-pattern-count2", "Rows " + draft.secondAxis(), draft.count2,
          value -> draft.setSecondCount(value));
        if (draft.count2 > 1) {
          number("bp-pattern-spacing2", "Row spacing (mm)", draft.spacing2Mm, value -> draft.setSecondSpacing(value));
        }
      case Circular:
        stepper("bp-pattern-count", "Count", draft.circularCount, value -> draft.setCount(value));
        final step = draft.angleStepDeg;
        if (step == null) {
          number("bp-pattern-angle", "Total angle (deg)", draft.totalAngleDeg, value -> draft.setTotalAngle(value));
        } else {
          number("bp-pattern-step", "Angle between (deg)", step, value -> draft.setAngleStep(value));
        }
        field("bp-pattern-center", "Centre x, y, z (mm)", draft.centerText(), 140.0,
          text -> draft.setCenterText(text));
        controls.push(Keyed("bp-pattern-rotate", Button("Rotate instances", null, () -> {
          draft.setRotateInstances(!draft.rotateInstances);
          host.invalidateView();
        }, true, draft.rotateInstances ? ButtonVariant.Primary : ButtonVariant.Secondary)));
      case Mirror:
        number("bp-pattern-plane", "Plane offset (mm)", draft.planeOffsetMm, value -> draft.setPlaneOffset(value));
    }

    controls.push(Keyed("bp-pattern-confirm", Button("Confirm Pattern", null, () -> {
      if (BlueprintPatternDraft.confirm(host.sceneSurface, draft.blueprint) is Err(reason)) host.reportFailure(reason);
      host.invalidateView();
    }, true, ButtonVariant.Primary)));
    controls.push(Keyed("bp-pattern-cancel", Button("Cancel", null, () -> {
      _ = BlueprintPatternDraft.cancel(host.sceneSurface);
      host.invalidateView();
    }, true, ButtonVariant.Secondary)));
    controls.push(Keyed("bp-pattern-status",
      Text(draft.statusSummary() ?? "", null,
      draft.message != "" ? tokens.danger : tokens.textSecondary)));
    return Row(controls, rowStyle);
  }

  static function buildMatePillRow(host:WorkbenchHost, blueprint:BlueprintAssemblySession,
      info:BlueprintContextBarSummary, rowStyle:LayoutStyle):View {
    final tool = blueprint.mateTool;
    final activeKind = tool.activeKind();
    final pills:Array<Keyed> = [];
    for (kind in BlueprintMateTool.ALL_MATE_KINDS) {
      final label = BlueprintMateTool.kindPillLabel(kind);
      final key = 'bp-mate-kind-${BlueprintMateTool.kindValue(kind)}';
      pills.push(Keyed(key, Button(label, null, () -> {
        tool.setMateKind(kind);
        host.invalidateView();
      }, true, kind == activeKind ? ButtonVariant.Primary : ButtonVariant.Secondary)));
    }
    _ = info;
    return Row(pills, rowStyle);
  }

  static function buildMateControlsRow(host:WorkbenchHost, blueprint:BlueprintAssemblySession,
      info:BlueprintContextBarSummary, rowStyle:LayoutStyle):View {
    final tool = blueprint.mateTool;
    final tokens = host.themeTokens();
    final controls:Array<Keyed> = [Keyed("bp-mate-flip", Button('Flip (${info.mateAlignLabel})', null, () -> {
      _ = tool.flipAlignment();
      host.invalidateView();
    }, true, ButtonVariant.Secondary)),
      Keyed("bp-mate-roll", Button('90° Roll (${Math.round(info.mateRollDeg)}°)', null, () -> {
      _ = tool.stepRoll();
      host.invalidateView();
    }, true, ButtonVariant.Secondary))];

    final inputStyle = LayoutStyle {
      width = LayoutAxis.fixed(84.0),
      height = LayoutAxis.fixed(28.0)
    };
    if (info.showDistanceInput) {
      final text = BlueprintQuantityInput.formatNumber(info.mateDistanceMm, 2);
      controls.push(Keyed("bp-mate-dist", TextField(text, nextText -> {
        _ = tool.setDistanceFromText(nextText);
        host.invalidateView();
      }, inputStyle, label: "Offset (mm)")));
    }
    if (info.showAngleInput) {
      final text = BlueprintQuantityInput.formatNumber(info.mateAngleDeg, 2);
      controls.push(Keyed("bp-mate-angle", TextField(text, nextText -> {
        _ = tool.setAngleFromText(nextText);
        host.invalidateView();
      }, inputStyle, label: "Angle (deg)")));
    }

    if (info.canConfirmMate) {
      final isConflicting = tool.currentPreview?.status == MatePreviewStatus.Conflicting;
      controls.push(Keyed("bp-mate-confirm", Button("Confirm Mate", null, () -> {
        _ = tool.confirm();
        host.invalidateView();
      }, !isConflicting, ButtonVariant.Primary)));
    }
    controls.push(Keyed("bp-mate-cancel", Button("Cancel", null, () -> {
      tool.cancel();
      host.invalidateView();
    }, true, ButtonVariant.Secondary)));

    if (info.previewSummary != "") {
      final statusColor = switch tool.currentPreview?.status {
        case Valid: tokens.success;
        case Implied: tokens.warning;
        case Conflicting: tokens.danger;
        case null: tokens.textSecondary;
      };
      controls.push(Keyed("bp-mate-status", Text(info.previewSummary, null, statusColor)));
    }

    return Row(controls, rowStyle);
  }
}
