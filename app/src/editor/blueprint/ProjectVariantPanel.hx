package app.editor.blueprint;

import app.Main.ReferenceEditorApp;
import app.core.editor.chrome.StyledBox;
import app.core.ui.EditorStyles;
import app.editor.blueprint.ProjectVariantModel.JobInspectorCard;
import app.editor.blueprint.ProjectVariantModel.ProjectVariantPanelSnapshot;
import app.editor.blueprint.ProjectVariantModel.VariantChoice;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import std.fs.Path;

private typedef PanelStyles = {
  final tokens:ThemeTokens;
  final wrap:TextStyleOverride;
  final caption:TextStyleOverride;
  final heading:TextStyleOverride;
}

/**
 * Desktop dock panel for switching declarative `materia.project.hxon` variants (`Bare Assembly` vs
 * declared job variants) and live-inspecting attached `.job.hxon` capabilities with 1-click Play Mode.
 */
class ProjectVariantPanel {
  /** Build the dock panel view bound to a live `ReferenceEditorApp`. */
  public static function buildForApp(app:ReferenceEditorApp, context:BuildContext):View {
    return build(app.designVariantModel, context.theme.tokens);
  }

  /** Build the panel view directly from a `ProjectVariantModel` and `ThemeTokens` (desktop & headless tests). */
  public static function build(model:ProjectVariantModel, tokens:ThemeTokens):View {
    final snap = model.snapshot();
    final styles:PanelStyles = {
      tokens: tokens,
      wrap: TextStyleOverride.paragraph(TextWrap.WordCharacter),
      caption: TextStyleOverride.text(Length.px(11.0)),
      heading: TextStyleOverride.text(Length.px(11.0), Length.px(0.8))
    };

    final rootStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      background = tokens.surface,
      padding = Insets(10.0, 10.0, 10.0, 10.0),
      childGap = 8.0
    };

    if (!snap.hasProject) {
      return Column([
        Keyed("heading", Text("VARIANTS & JOBS", null, tokens.textSecondary, styles.heading)),
        Keyed("empty",
          Text("No project variants available for this document. Open a materia.project.hxon project with declared variants to switch configurations and inspect attached jobs.",
          null, tokens.textSecondary, styles.wrap))
      ], rootStyle);
    }

    final rows:Array<Keyed> = [
      Keyed("header", buildHeader(snap, styles)),
      Keyed("header-divider", StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)),
      Keyed("variants-section", buildVariantSwitcher(model, snap, styles))
    ];

    if (snap.statusError != null) {
      rows.push(Keyed("error-banner", buildErrorBanner(model, snap.statusError, styles)));
    }

    rows.push(Keyed("actions-section", buildPlayModeActions(model, snap, styles)));
    rows.push(Keyed("jobs-divider", StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)));
    rows.push(Keyed("jobs-section", buildJobsSection(snap, styles)));

    final contentStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom,
      childGap = 10.0
    };
    final scrollStyle = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};

    return Column([
      Keyed("scroll", ScrollView(Column(rows, contentStyle), scrollStyle, ScrollAxis.Vertical))
    ], rootStyle);
  }

  static function buildHeader(snap:ProjectVariantPanelSnapshot, styles:PanelStyles):View {
    final tokens = styles.tokens;
    final headerRow = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0
    };
    final activeBadgeText = snap.activeVariantId ?? "bare";
    final badgeColor = snap.hasRunnableJob ? tokens.accent : tokens.textSecondary;
    return Column([
      Keyed("eyebrow", Text("PROJECT VARIANTS & JOBS", null, tokens.textSecondary, styles.heading)),
      Keyed("title-row", Row([
        Keyed("project-name", Text(snap.projectName, null, tokens.textPrimary, styles.wrap)),
        Keyed("spacer", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        Keyed("active-badge", pillBadge(activeBadgeText, badgeColor, tokens, styles.caption))
      ], headerRow)),
      Keyed("active-label",
        Text('Active: ${snap.activeVariantLabel}', null, tokens.accent, styles.wrap))
    ], compactColumnStyle(4.0));
  }

  static function buildVariantSwitcher(model:ProjectVariantModel, snap:ProjectVariantPanelSnapshot,
      styles:PanelStyles):View {
    final tokens = styles.tokens;
    final rows:Array<Keyed> = [
      Keyed("variants-title", Text("CONFIGURATION", null, tokens.textSecondary, styles.heading))
    ];
    final itemStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childAlignX = LayoutAlignmentX.Start,
      childAlignY = LayoutAlignmentY.Center,
      padding = Insets(8.0, 5.0, 8.0, 5.0),
      childGap = 6.0
    };
    for (choice in snap.variants) {
      rows.push(Keyed('variant-${choice.value}-${snap.switchAttempt}',
        buildVariantRow(model, choice, snap.canSwitch, itemStyle, styles)));
    }
    if (snap.activeVariantSummary != "") {
      rows.push(Keyed("active-summary",
        Text(snap.activeVariantSummary, null, tokens.textSecondary, styles.wrap)));
    }
    return Column(rows, compactColumnStyle(4.0));
  }

  static function buildVariantRow(model:ProjectVariantModel, choice:VariantChoice, enabled:Bool,
      itemStyle:LayoutStyle, styles:PanelStyles):View {
    final tokens = styles.tokens;
    final badgeText = if (choice.active) "Active" else if (choice.attachmentCount == 0) "Bare"
      else '${choice.attachmentCount} job${choice.attachmentCount == 1 ? "" : "s"}';
    final badgeColor = choice.active ? tokens.accent : tokens.textSecondary;
    final trailing = Text(badgeText, null, badgeColor, styles.caption);
    final icon = choice.id == null ? IconName.Cube : IconName.Activity;
    final targetId = choice.id;
    return Button(choice.label, itemStyle, () -> {
      if (!choice.active) _ = model.selectVariant(targetId);
    }, enabled, ButtonVariant.Navigation, choice.active, [EditorStyles.ToolbarButton], icon,
      trailingView: trailing, ellipsizeLabel: true, iconSize: Length.px(14.0),
      accessibilityLabel: 'Variant: ${choice.label} ($badgeText)');
  }

  static function buildErrorBanner(model:ProjectVariantModel, error:String, styles:PanelStyles):View {
    final tokens = styles.tokens;
    final danger = tokens.danger;
    final bannerStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      padding = Insets(8.0, 8.0, 8.0, 8.0),
      childGap = 6.0,
      background = Color.rgba(danger.red, danger.green, danger.blue, 0.12),
      radius = CornerRadii.all(6.0)
    };
    return Column([
      Keyed("error-title", Text("Variant switch error", null, danger, styles.caption)),
      Keyed("error-message", Text(error, null, danger, styles.wrap)),
      Keyed("error-dismiss", Button("Dismiss", null, model.clearError, true, ButtonVariant.Secondary))
    ], bannerStyle);
  }

  static function buildPlayModeActions(model:ProjectVariantModel, snap:ProjectVariantPanelSnapshot,
      styles:PanelStyles):View {
    final tokens = styles.tokens;
    final buttonLabel = if (snap.simulationRunning) "Stop Simulation" else if (snap.hasRunnableJob)
      "Run Job (Play Mode)" else "Run Bare Assembly (Play Mode)";
    final icon = snap.simulationRunning ? IconName.Stop : IconName.Play;
    final variant = snap.hasRunnableJob && !snap.simulationRunning ? ButtonVariant.Primary : ButtonVariant.Secondary;
    final actionStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0
    };
    final runButton = Button(buttonLabel, actionStyle, () -> {
      _ = model.runJob();
    }, snap.canRunJob, variant, null, null, icon, accessibilityLabel: buttonLabel);
    final rows:Array<Keyed> = [];
    if (snap.hasRunnableJob) {
      final actionRowStyle = LayoutStyle {
        width = LayoutAxis.grow(),
        direction = LayoutDirection.LeftToRight,
        childAlignY = LayoutAlignmentY.Center,
        childGap = 6.0
      };
      final exportButton = Button("Export CAM", actionStyle, () -> {
        _ = model.exportActiveJobCam();
      }, snap.canExportCam, ButtonVariant.Secondary, null, null, IconName.Save,
        accessibilityLabel: "Export CAM");
      rows.push(Keyed("action-buttons", Row([
        Keyed("run-job-button", runButton),
        Keyed("export-cam-button", exportButton)
      ], actionRowStyle)));
    } else {
      rows.push(Keyed("run-job-button", runButton));
    }
    if (snap.simulationActive) {
      final stateText = snap.simulationRunning ? "Play Mode running" : "Play Mode paused";
      rows.push(Keyed("sim-note", Text(stateText, null, tokens.success, styles.caption)));
    }
    final exported = snap.lastCamExport;
    if (exported != null) {
      final fileName = Path.of(exported.outputPath).name();
      final cycleText = '${exported.estimatedCycleTimeSec.roundTo(1)}s';
      rows.push(Keyed("export-cam-status",
        Text('Exported ${exported.format.toUpperCase()} (${exported.lineCount} lines · $cycleText) -> $fileName',
        null, tokens.success, styles.wrap)));
    }
    return Column(rows, compactColumnStyle(4.0));
  }

  static function buildJobsSection(snap:ProjectVariantPanelSnapshot, styles:PanelStyles):View {
    final tokens = styles.tokens;
    final rows:Array<Keyed> = [
      Keyed("jobs-heading",
        Text('ATTACHED JOBS (${snap.jobCards.length})', null, tokens.textSecondary, styles.heading))
    ];
    if (snap.jobCards.length == 0) {
      rows.push(Keyed("no-jobs",
        Text("Bare assembly active — no declarative .job.hxon attached. Select a project variant above to inspect and run a job.",
        null, tokens.textSecondary, styles.wrap)));
      return Column(rows, compactColumnStyle(6.0));
    }
    for (idx in 0...snap.jobCards.length) {
      rows.push(Keyed('job-card-$idx', buildJobCard(snap.jobCards[idx], styles)));
    }
    return Column(rows, compactColumnStyle(8.0));
  }

  static function buildJobCard(card:JobInspectorCard, styles:PanelStyles):View {
    final tokens = styles.tokens;
    final cardStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      padding = Insets(8.0, 8.0, 8.0, 8.0),
      childGap = 6.0,
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(6.0)
    };
    final headerRow = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0
    };

    final children:Array<Keyed> = [
      Keyed("card-header", Row([
        Keyed("title", Text(card.title, null, tokens.textPrimary, styles.wrap)),
        Keyed("spacer", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        Keyed("kind-badge", pillBadge(card.kindLabel, tokens.accent, tokens, styles.caption))
      ], headerRow)),
      Keyed("subtitle", Text(card.subtitle, null, tokens.textSecondary, styles.wrap)),
      Keyed("card-divider", StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border))
    ];

    for (idx in 0...card.facts.length) {
      final fact = card.facts[idx];
      children.push(Keyed('fact-$idx', Column([
        Keyed("fact-label", Text(fact.label, null, tokens.textSecondary, styles.caption)),
        Keyed("fact-value", Text(fact.value, null, tokens.textPrimary, styles.wrap))
      ], compactColumnStyle(1.0))));
    }

    if (card.items.length > 0) {
      children.push(Keyed("items-divider", StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)));
      children.push(Keyed("items-heading", Text(card.itemsHeading, null, tokens.textSecondary, styles.heading)));
      for (idx in 0...card.items.length) {
        final item = card.items[idx];
        children.push(Keyed('item-${item.id}-$idx', Column([
          Keyed("item-label", Text(item.label, null, tokens.textPrimary, styles.wrap)),
          Keyed("item-detail", Text(item.detail, null, tokens.textSecondary, styles.caption))
        ], compactColumnStyle(1.0))));
      }
    }

    return Column(children, cardStyle);
  }

  static function pillBadge(label:String, tint:Color, tokens:ThemeTokens, caption:TextStyleOverride):View {
    final badgeStyle = LayoutStyle {
      padding = Insets(6.0, 2.0, 6.0, 2.0),
      background = Color.rgba(tint.red, tint.green, tint.blue, 0.16),
      radius = CornerRadii.all(8.0)
    };
    return Row([Keyed("label", Text(label, null, tokens.textPrimary, caption))], badgeStyle);
  }

  static function compactColumnStyle(gap:Float):LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom,
      childGap = gap
    };
  }
}
