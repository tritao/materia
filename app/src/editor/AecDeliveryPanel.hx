package app.editor;

import app.AecDeliveryState;
import app.ArchitectureSession;
import deliverykit.SiteBudget;
import deliverykit.SiteCheck;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import std.text.Numbers;

/**
 * Live AEC Delivery & Check panel rendering `AecDeliveryState` using Materia's `haxeon.ui`
 * component style: HouseCheck (clashes, steel audit, Portuguese `codes-pt` rules, team/hired cost),
 * Quantity Accounting, Wall-Linings Budget, ADR-006 `KitLockfile` pins/drift, and multi-building `SiteCheck`.
 */
class AecDeliveryPanel {
  public static function build(state:AecDeliveryState, ?editor:ArchitectureSession, tokens:ThemeTokens,
      ?documentPath:String):View {
    _ = state.revision;
    final wrap = TextStyleOverride.paragraph(TextWrap.WordCharacter);
    final caption = TextStyleOverride.text(Length.px(11.0));
    final panelStyle = new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = new Insets(10.0, 10.0, 10.0, 10.0),
      childGap = 8.0,
      background = tokens.surface
    };

    final rows:Array<Keyed> = [];
    final title = state.buildingLabel == "" ? "AEC Delivery & Check" : state.buildingLabel;
    final statusBadge = if (state.hasSiteReport) {
      final problems = state.problemCount;
      badge(state.siteError != null ? "Error" : (problems == 0 ? "Site OK" : '$problems issue(s)'),
        state.siteError != null ? tokens.danger : (problems == 0 ? tokens.success : tokens.warning), tokens);
    } else if (state.hasBuildingReport) {
      final problems = state.problemCount;
      badge(problems == 0 ? "Ready" : '$problems issue(s)', problems == 0 ? tokens.success : tokens.warning, tokens);
    } else {
      badge("Idle", tokens.border, tokens);
    };

    rows.push(new Keyed("header", new Column([
      new Keyed("title-row", new Row([
        new Keyed("title", new Text(title, null, tokens.textPrimary)),
        new Keyed("status", statusBadge)
      ], rowStyle(6.0))),
      new Keyed("subtitle", new Text("Live AEC Delivery & Review", null, tokens.textSecondary, caption))
    ], compactColumnStyle(2.0))));

    if (editor != null) {
      final actions:Array<Keyed> = [new Keyed("refresh", new Button("Refresh Checks", null, () -> {
        state.refreshFromPlan(editor.plan, documentPath);
      }, true, ButtonVariant.Secondary)),
        new Keyed("capture-lock", new Button("Capture Kit Lockfile", null, () -> {
        _ = state.captureKitLockfile(editor.plan);
      }, true, ButtonVariant.Secondary))];
      rows.push(new Keyed("actions", new Row(actions, wrapRowStyle(6.0))));
    }

    final siteCheck = state.siteCheck;
    if (siteCheck != null) {
      appendSiteSection(rows, state, siteCheck, tokens, wrap, caption);
    } else if (state.siteError != null) {
      rows.push(new Keyed("site-error", new Text(state.siteError ?? "", null, tokens.danger, wrap)));
    } else if (!state.hasBuildingReport) {
      rows.push(new Keyed("empty",
        new Text("Run Refresh Checks on an open building or load a multi-building Site document.", null,
        tokens.textSecondary, wrap)));
    } else {
      appendHouseCheckSection(rows, state, tokens, wrap, caption);
      appendAccountingSection(rows, state, tokens, wrap, caption);
      appendWallLiningSection(rows, state, tokens, wrap, caption);
      appendKitLockSection(rows, state, tokens, wrap, caption);
    }

    final viewportStyle = new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.grow(),
      background = tokens.surface
    };
    return new ScrollView(new Column(rows, panelStyle), viewportStyle, ScrollAxis.Vertical);
  }

  static function appendSiteSection(rows:Array<Keyed>, state:AecDeliveryState, check:SiteCheck, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(new Keyed("site-div", divider(tokens)));
    rows.push(new Keyed("site-heading", new Text("Multi-Building Site Check", null, tokens.textPrimary)));

    final cards:Array<Keyed> = [
      new Keyed("buildings", metricCard("Buildings", '${check.buildingCount}', tokens)),
      new Keyed("footprint", metricCard("Footprint", '${Numbers.fixed(check.totalFootprintM2, 1)} m²', tokens)),
      new Keyed("floor", metricCard("Floor area", '${Numbers.fixed(check.totalFloorAreaM2, 1)} m²', tokens))
    ];
    if (check.coveragePercent != null) {
      cards.push(new Keyed("coverage", metricCard("Coverage", '${Numbers.fixed(check.coveragePercent, 1)}%', tokens)));
    }
    if (check.floorAreaRatio != null) {
      cards.push(new Keyed("far", metricCard("FAR", Numbers.fixed(check.floorAreaRatio, 2), tokens)));
    }
    rows.push(new Keyed("site-kpis", new Row(cards, wrapRowStyle(6.0))));
    rows.push(new Keyed("site-earthworks",
      new Text('Earthworks · Cut ${Numbers.fixed(check.excavationM3, 1)} m³ · Fill '
      + '${Numbers.fixed(check.fillM3, 1)} m³ · Net ${Numbers.fixed(check.netBalanceM3, 1)} m³',
      null, tokens.textSecondary, caption)));

    // Setbacks & inter-building clearances
    final setbacks = check.site.setbackChecks;
    final setbacksOk = setbacks.filter(c -> c.compliant()).length;
    final conflicts = check.site.buildingConflicts;
    final conflictCount = conflicts.filter(c -> c.hasConflict()).length;
    rows.push(new Keyed("site-clearances",
      new Text('Setbacks · $setbacksOk/${setbacks.length} compliant · Inter-building clearances · '
      + (conflictCount == 0 ? '${conflicts.length} pairs clear' : '$conflictCount conflict(s)'),
      null, conflictCount == 0 && setbacksOk == setbacks.length ? tokens.textSecondary : tokens.warning, caption)));

    // Truck access corridors
    if (check.accessChecks.length > 0) {
      rows.push(new Keyed("site-access-div", divider(tokens)));
      final accessPassed = check.accessChecks.filter(c -> c.compliant()).length;
      rows.push(new Keyed("site-access-header", new Row([
        new Keyed("heading", new Text("Truck Access Corridors", null, tokens.textPrimary)),
        new Keyed("badge", badge('$accessPassed/${check.accessChecks.length} clear',
          accessPassed == check.accessChecks.length ? tokens.success : tokens.warning, tokens))
      ], rowStyle(6.0))));
      for (i in 0...check.accessChecks.length) {
        final corridor = check.accessChecks[i];
        final doors = corridor.servedDoorCount > 0 ? ' · ${corridor.servedDoorCount} loading door(s)' : "";
        rows.push(new Keyed('site-access-$i',
          new Text('${corridor.label} · ${Numbers.fixed(corridor.routeLengthM, 1)} m · '
          + '${Numbers.fixed(corridor.widthMm / 1000.0, 1)} m wide · '
          + 'R ${Numbers.fixed(corridor.turningRadiusMm / 1000.0, 1)} m$doors',
          null, corridor.compliant() ? tokens.textSecondary : tokens.danger, caption)));
      }
    }

    // Combined Site Budget breakdown
    final budget = state.siteBudget;
    if (budget != null) {
      appendSiteBudgetSection(rows, budget, tokens, caption);
    } else if (state.siteBudgetError != null) {
      rows.push(new Keyed("site-budget-err",
        new Text('Site budget unavailable: ${state.siteBudgetError ?? ""}', null, tokens.warning, wrap)));
    }

    if (check.problems.length == 0) {
      rows.push(new Keyed("site-ok", new Text("No site setback, separation, access, or drainage issues.", null,
        tokens.success, caption)));
    } else {
      final shown = check.problems.length > 8 ? 8 : check.problems.length;
      for (i in 0...shown) {
        rows.push(new Keyed('site-problem-$i', new Text(check.problems[i], null, tokens.danger, wrap)));
      }
      if (check.problems.length > shown) {
        rows.push(new Keyed("site-more",
          new Text('... and ${check.problems.length - shown} more', null, tokens.textSecondary, caption)));
      }
    }
  }

  static function appendSiteBudgetSection(rows:Array<Keyed>, budget:SiteBudget, tokens:ThemeTokens,
      caption:TextStyleOverride):Void {
    rows.push(new Keyed("sb-div", divider(tokens)));
    final unresolved = budget.account.unresolved().length;
    rows.push(new Keyed("sb-header", new Row([
      new Keyed("heading", new Text("Site Budget", null, tokens.textPrimary)),
      new Keyed("badge", badge(unresolved == 0 ? "Reconciled" : '$unresolved unresolved',
        unresolved == 0 ? tokens.success : tokens.warning, tokens))
    ], rowStyle(6.0))));
    rows.push(new Keyed("sb-kpis", new Row([
      new Keyed("self", metricCard("Self / Team", euros(budget.totalSelfEur), tokens)),
      new Keyed("hired", metricCard("Hired", euros(budget.totalHiredEur), tokens)),
      new Keyed("steel", metricCard("Steel", '${Numbers.fixed(budget.totalSteelKg, 0)} kg', tokens)),
      new Keyed("concrete", metricCard("Concrete", '${Numbers.fixed(budget.totalConcreteM3, 1)} m³', tokens))
    ], wrapRowStyle(6.0))));
    for (i in 0...budget.buildings.length) {
      final entry = budget.buildings[i];
      rows.push(new Keyed('sb-building-$i',
        new Text('${entry.label} (${entry.kind.rawValue}) · ${Numbers.fixed(entry.floorAreaM2, 0)} m² · '
        + '${euros(entry.selfHouseEur)} self / ${euros(entry.hiredHouseEur)} hired',
        null, tokens.textSecondary, caption)));
    }
    rows.push(new Keyed("sb-account",
      new Text('Unified account · ${budget.account.items.length} items · $unresolved unresolved'
      + (budget.totalWallLiningEur > 0 ? ' · Wall linings ${euros(budget.totalWallLiningEur)}' : ""),
      null, tokens.textSecondary, caption)));
  }

  static function appendHouseCheckSection(rows:Array<Keyed>, state:AecDeliveryState, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(new Keyed("hc-div", divider(tokens)));
    rows.push(new Keyed("hc-heading", new Text("House Check", null, tokens.textPrimary)));

    final cards:Array<Keyed> = [
      new Keyed("clashes", metricCard("Clashes", state.clashCount == 0 ? "None" : '${state.clashCount}', tokens)),
      new Keyed("steel",
        metricCard("Steel errors", state.steelErrorCount == 0 ? "None" : '${state.steelErrorCount}', tokens)),
      new Keyed("rules", metricCard("PT rules", '${state.rulesPassed}/${state.rulesTotal} pass', tokens))
    ];
    if (state.teamHouseCost != null) {
      cards.push(new Keyed("team-cost", metricCard("Team cost", euros(state.teamHouseCost), tokens)));
    }
    if (state.hiredHouseCost != null) {
      cards.push(new Keyed("hired-cost", metricCard("Hired cost", euros(state.hiredHouseCost), tokens)));
    }
    final generalBudget = state.buildingBudget;
    if (state.teamHouseCost == null && state.hiredHouseCost == null && generalBudget != null) {
      cards.push(new Keyed("building-budget",
        metricCard("Budget (inc. VAT)", euros(generalBudget.grandTotalIncVat), tokens)));
    }
    rows.push(new Keyed("hc-kpis", new Row(cards, wrapRowStyle(6.0))));
    if (state.steelSummary != "") {
      rows.push(new Keyed("steel-detail", new Text('Steel audit · ${state.steelSummary}', null,
        tokens.textSecondary, caption)));
    }
    if (state.rulesFailed > 0 || state.rulesReview > 0) {
      rows.push(new Keyed("rules-detail",
        new Text('Portuguese rules (codes-pt) · ${state.rulesFailed} failed · ${state.rulesReview} to review',
        null, state.rulesFailed > 0 ? tokens.danger : tokens.warning, caption)));
    }
    final hc = state.houseCheck;
    if (hc != null && hc.problems.length > 0) {
      final shown = hc.problems.length > 8 ? 8 : hc.problems.length;
      for (i in 0...shown) {
        rows.push(new Keyed('hc-problem-$i', new Text(hc.problems[i], null, tokens.danger, wrap)));
      }
      if (hc.problems.length > shown) {
        rows.push(new Keyed("hc-more",
          new Text('... and ${hc.problems.length - shown} more', null, tokens.textSecondary, caption)));
      }
    } else if (state.houseCheckError != null) {
      rows.push(new Keyed("hc-error", new Text(state.houseCheckError ?? "", null, tokens.warning, wrap)));
    }
  }

  static function appendAccountingSection(rows:Array<Keyed>, state:AecDeliveryState, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(new Keyed("acc-div", divider(tokens)));
    final statusBadge = if (state.accounting == null) badge("Unavailable", tokens.border, tokens)
      else if (state.unresolvedCount == 0) badge("Reconciled", tokens.success, tokens)
      else badge('${state.unresolvedCount} unresolved', tokens.warning, tokens);
    rows.push(new Keyed("acc-header", new Row([
      new Keyed("heading", new Text("Quantity Accounting", null, tokens.textPrimary)),
      new Keyed("badge", statusBadge)
    ], rowStyle(6.0))));
    if (state.accounting != null) {
      rows.push(new Keyed("acc-summary",
        new Text('${state.accountedCount} accounted items · ${state.unresolvedCount} unresolved', null,
        tokens.textSecondary, caption)));
    } else if (state.accountingError != null) {
      rows.push(new Keyed("acc-error", new Text(state.accountingError ?? "", null, tokens.textSecondary, wrap)));
    }
  }

  static function appendWallLiningSection(rows:Array<Keyed>, state:AecDeliveryState, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(new Keyed("wl-div", divider(tokens)));
    rows.push(new Keyed("wl-heading", new Text("Wall-Linings Budget", null, tokens.textPrimary)));
    final budget = state.wallLiningBudget;
    if (budget == null) {
      rows.push(new Keyed("wl-empty",
        new Text(state.wallLiningError ?? "No wall finishes configured.", null, tokens.textSecondary, wrap)));
      return;
    }
    rows.push(new Keyed("wl-kpis", new Row([
      new Keyed("net", metricCard("Net area", '${Numbers.fixed(budget.totalNetAreaM2, 1)} m²', tokens)),
      new Keyed("sheets", metricCard("Sheets", '${budget.totalOrderedSheets}', tokens)),
      new Keyed("waste", metricCard("Waste", '${Numbers.fixed(state.wallLiningWastePercent, 1)}%', tokens)),
      new Keyed("total", metricCard("Inc. VAT", euros(budget.grandTotalIncVat), tokens))
    ], wrapRowStyle(6.0))));
    rows.push(new Keyed("wl-breakdown",
      new Text('Materials ${euros(budget.totalMaterialsIncVat)} · Labour ${euros(budget.totalLabourIncVat)} · '
      + '${Numbers.fixed(budget.totalOrderedAreaM2, 1)} m² ordered', null, tokens.textSecondary, caption)));
  }

  static function appendKitLockSection(rows:Array<Keyed>, state:AecDeliveryState, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(new Keyed("lock-div", divider(tokens)));
    final report = state.kitLockReport;
    final label = if (state.kitLockError != null) "Error"
      else if (report == null) "Unpinned"
      else if (report.clean) "Pinned"
      else "Drifted";
    final color = if (state.kitLockError != null) tokens.danger
      else if (report == null) tokens.warning
      else if (report.clean) tokens.success
      else tokens.warning;
    rows.push(new Keyed("lock-header", new Row([
      new Keyed("heading", new Text("ADR-006 Kit Lockfile", null, tokens.textPrimary)),
      new Keyed("badge", badge(label, color, tokens))
    ], rowStyle(6.0))));
    rows.push(new Keyed("lock-pins",
      new Text('${state.kitPinCount} AEC component pin(s) discovered from plan', null, tokens.textSecondary, caption)));
    if (state.kitLockError != null) {
      rows.push(new Keyed("lock-error", new Text(state.kitLockError ?? "", null, tokens.danger, wrap)));
    } else if (report != null && !report.clean) {
      final issues = report.entries.filter(e -> e.status != Clean);
      final shown = issues.length > 6 ? 6 : issues.length;
      for (i in 0...shown) {
        final item = issues[i];
        rows.push(new Keyed('lock-issue-$i',
          new Text('${item.id} (${item.componentId}): ${item.message}', null, tokens.warning, wrap)));
      }
      if (issues.length > shown) {
        rows.push(new Keyed("lock-more",
          new Text('... and ${issues.length - shown} more', null, tokens.textSecondary, caption)));
      }
    }
  }

  static function metricCard(label:String, value:String, tokens:ThemeTokens):View {
    return new Column([
      new Keyed("label", new Text(label, null, tokens.textSecondary, TextStyleOverride.text(Length.px(11.0)))),
      new Keyed("value", new Text(value, null, tokens.textPrimary, TextStyleOverride.text(Length.px(13.0))))
    ], new LayoutStyle {
      width = LayoutAxis.grow(78.0),
      direction = LayoutDirection.TopToBottom,
      childGap = 2.0,
      padding = new Insets(8.0, 6.0, 8.0, 6.0),
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    });
  }

  static function badge(label:String, accentTint:Color, tokens:ThemeTokens):View {
    return new Row([
      new Keyed("dot", new StyledBox(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0), accentTint, 3.0)),
      new Keyed("text", new Text(label, null, tokens.textPrimary, TextStyleOverride.text(Length.px(11.0))))
    ], new LayoutStyle {
      width = LayoutAxis.fit(),
      height = LayoutAxis.fit(),
      padding = new Insets(5.0, 2.0, 5.0, 2.0),
      childGap = 4.0,
      background = tokens.surfaceSunken,
      radius = CornerRadii.all(tokens.radiusSmall)
    });
  }

  static function divider(tokens:ThemeTokens):View
    return new StyledBox(LayoutAxis.stretch(), LayoutAxis.fixed(1.0), tokens.border);

  static function rowStyle(gap:Float):LayoutStyle
    return new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit(), childGap = gap};

  static function wrapRowStyle(gap:Float):LayoutStyle
    return new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap,
      rowGap = gap,
      wrapMode = LayoutWrapMode.Wrap
    };

  static function compactColumnStyle(gap:Float):LayoutStyle
    return new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit(), childGap = gap};

  static function euros(value:Float):String return '€${Math.round(value)}';
}
