package materia.bim.ui;

import haxeon.ui.widgets.layout.Box;
import materia.arch.ServiceReview.ServiceClash;
import materia.building.BuildingMillwork.BuildingMillworkReport;
import materia.building.BuildingState;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.cabinetry.CabinetMepAudit.CabinetMepIssue;
import materia.cabinetry.CabinetMepAudit.MepIssueSeverity;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.framing.ConnectionAudit.AuditFinding;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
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

/** One clickable diagnostic or kit-pin link from `BuildingPanel` to an HXON `#id`. */
struct BuildingSourceLink {
  public final category:String;
  public final blockId:String;
  public final summary:String;
}

/**
 * Live Building verification panel rendering `BuildingState` using Materia's `haxeon.ui`
 * component style: overall engineering verification verdict, BuildingCheck (clashes, steel audit,
 * Portuguese `codes-pt` rules, team/hired cost), Millwork & CNC summary (`BuildingMillwork` +
 * `CabinetMepAudit`), Quantity Accounting, Wall-Linings Budget, ADR-006 `KitLockfile` pins/drift,
 * and multi-building `SiteCheck`.
 */
class BuildingPanel {
  public static function build(state:BuildingState, ?editor:ArchitectureSession, tokens:ThemeTokens,
      ?documentPath:String):View {
    _ = state.revision;
    final wrap = TextStyleOverride.paragraph(TextWrap.WordCharacter);
    final caption = TextStyleOverride.text(Length.px(11.0));
    final panelStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(10.0, 10.0, 10.0, 10.0),
      childGap = 8.0,
      background = tokens.surface
    };

    final rows:Array<Keyed> = [];
    final title = state.buildingLabel == "" ? "Building Verification" : state.buildingLabel;
    final statusBadge = if (state.hasSiteReport) {
      final problems = state.problemCount;
      badge(if (state.siteError != null) "Error" else if (problems == 0) "Site OK" else '$problems issue(s)',
        if (state.siteError != null) tokens.danger else if (problems == 0) tokens.success else tokens.warning, tokens);
    } else if (state.hasBuildingReport) {
      final problems = state.problemCount;
      badge(problems == 0 ? "Ready" : '$problems issue(s)', problems == 0 ? tokens.success : tokens.warning, tokens);
    } else {
      badge("Idle", tokens.border, tokens);
    };

    rows.push(Keyed("header", Column([
      Keyed("title-row", Row([
        Keyed("title", Text(title, null, tokens.textPrimary)),
        Keyed("status", statusBadge)
      ], rowStyle(6.0))),
      Keyed("subtitle", Text("Live Building Verification & Millwork Review", null, tokens.textSecondary, caption))
    ], compactColumnStyle(2.0))));

    if (state.hasBuildingReport && !state.hasSiteReport) {
      appendVerificationBanner(rows, state, tokens, wrap, caption);
    }

    if (editor != null) {
      final actions:Array<Keyed> = [Keyed("refresh", Button("Refresh Checks", null, () -> {
        state.refreshFromPlan(editor.plan, documentPath);
      }, true, ButtonVariant.Secondary)),
        Keyed("capture-lock", Button("Capture Kit Lockfile", null, () -> {
        _ = state.captureKitLockfile(editor.plan);
      }, true, ButtonVariant.Secondary))];
      rows.push(Keyed("actions", Row(actions, wrapRowStyle(6.0))));
    }

    final siteCheck = state.siteCheck;
    if (siteCheck != null) {
      appendSiteSection(rows, state, siteCheck, tokens, wrap, caption);
    } else if (state.siteError != null) {
      rows.push(Keyed("site-error", Text(state.siteError ?? "", null, tokens.danger, wrap)));
    } else if (!state.hasBuildingReport) {
      rows.push(Keyed("empty",
        Text("Run Refresh Checks on an open building or load a multi-building Site document.", null,
        tokens.textSecondary, wrap)));
    } else {
      appendBuildingCheckSection(rows, state, editor, tokens, wrap, caption);
      appendMillworkSection(rows, state, editor, tokens, wrap, caption);
      appendAccountingSection(rows, state, tokens, wrap, caption);
      appendWallLiningSection(rows, state, tokens, wrap, caption);
      appendKitLockSection(rows, state, editor, tokens, wrap, caption);
    }

    final viewportStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.grow(),
      background = tokens.surface
    };
    return ScrollView(Column(rows, panelStyle), viewportStyle, ScrollAxis.Vertical);
  }

  static function millworkReport(state:BuildingState):Null<BuildingMillworkReport>
    return state.houseCheck?.millwork ?? state.buildingBudget?.millwork;

  static function hardwareTotal(report:BuildingMillworkReport):Int {
    var total = 0;
    for (item in report.hardware.items) total += item.quantity;
    return total;
  }

  static function cutPanelCount(report:BuildingMillworkReport):Int {
    var total = 0;
    for (unit in report.units) total += unit.panels.length;
    return total;
  }

  static function appendVerificationBanner(rows:Array<Keyed>, state:BuildingState, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    final mw = millworkReport(state);
    final mwErrors = mw?.mepErrorCount() ?? 0;
    final mwWarnings = mw?.mepWarningCount() ?? 0;
    final totalErrors = state.clashCount + state.steelErrorCount + state.rulesFailed + mwErrors;
    final totalWarnings = state.steelWarningCount + state.rulesReview + mwWarnings;
    final failed = totalErrors > 0 || state.houseCheckError != null;
    final hasReview = !failed && totalWarnings > 0;
    final accent = if (failed) tokens.danger else if (hasReview) tokens.warning else tokens.success;
    final headline = if (failed) "Verification Failed"
      else if (hasReview) "Verification Review Needed"
      else "Verification Passed";
    final detail = 'Rules ${state.rulesPassed}/${state.rulesTotal} pass'
      + ' · Steel ${state.steelErrorCount} err'
      + ' · Clashes ${state.clashCount}'
      + ' · Millwork MEP $mwErrors err'
      + (totalWarnings > 0 ? ' · $totalWarnings review' : "");
    final bannerStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      direction = LayoutDirection.TopToBottom,
      childGap = 3.0,
      padding = Insets(10.0, 8.0, 10.0, 8.0),
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    };
    final badgeText = if (failed) '$totalErrors fail' else if (hasReview) '$totalWarnings note' else "Pass";
    rows.push(Keyed("verify-banner", Column([
      Keyed("verify-row", Row([
        Keyed("dot", Box(LayoutAxis.fixed(8.0), LayoutAxis.fixed(8.0), accent, 4.0)),
        Keyed("title", Text(headline, null, tokens.textPrimary)),
        Keyed("badge", badge(badgeText, accent, tokens))
      ], rowStyle(6.0))),
      Keyed("detail", Text(detail, null, tokens.textSecondary, wrap))
    ], bannerStyle)));
    _ = caption;
  }

  static function appendSiteSection(rows:Array<Keyed>, state:BuildingState, check:SiteCheck, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(Keyed("site-div", divider(tokens)));
    rows.push(Keyed("site-heading", Text("Multi-Building Site Check", null, tokens.textPrimary)));

    final cards:Array<Keyed> = [
      Keyed("buildings", metricCard("Buildings", '${check.buildingCount}', tokens)),
      Keyed("footprint", metricCard("Footprint", '${Numbers.fixed(check.totalFootprintM2, 1)} m²', tokens)),
      Keyed("floor", metricCard("Floor area", '${Numbers.fixed(check.totalFloorAreaM2, 1)} m²', tokens))
    ];
    if (check.coveragePercent != null) {
      cards.push(Keyed("coverage", metricCard("Coverage", '${Numbers.fixed(check.coveragePercent, 1)}%', tokens)));
    }
    if (check.floorAreaRatio != null) {
      cards.push(Keyed("far", metricCard("FAR", Numbers.fixed(check.floorAreaRatio, 2), tokens)));
    }
    rows.push(Keyed("site-kpis", Row(cards, wrapRowStyle(6.0))));
    rows.push(Keyed("site-earthworks",
      Text('Earthworks · Cut ${Numbers.fixed(check.excavationM3, 1)} m³ · Fill '
      + '${Numbers.fixed(check.fillM3, 1)} m³ · Net ${Numbers.fixed(check.netBalanceM3, 1)} m³',
      null, tokens.textSecondary, caption)));

    // Setbacks & inter-building clearances
    final setbacks = check.site.setbackChecks;
    final setbacksOk = setbacks.count(c -> c.compliant());
    final conflicts = check.site.buildingConflicts;
    final conflictCount = conflicts.count(c -> c.hasConflict());
    rows.push(Keyed("site-clearances",
      Text('Setbacks · $setbacksOk/${setbacks.length} compliant · Inter-building clearances · '
      + (conflictCount == 0 ? '${conflicts.length} pairs clear' : '$conflictCount conflict(s)'),
      null, conflictCount == 0 && setbacksOk == setbacks.length ? tokens.textSecondary : tokens.warning, caption)));

    // Truck access corridors
    if (check.accessChecks.length > 0) {
      rows.push(Keyed("site-access-div", divider(tokens)));
      final accessPassed = check.accessChecks.count(c -> c.compliant());
      rows.push(Keyed("site-access-header", Row([
        Keyed("heading", Text("Truck Access Corridors", null, tokens.textPrimary)),
        Keyed("badge", badge('$accessPassed/${check.accessChecks.length} clear',
          accessPassed == check.accessChecks.length ? tokens.success : tokens.warning, tokens))
      ], rowStyle(6.0))));
      for (i in 0...check.accessChecks.length) {
        final corridor = check.accessChecks[i];
        final doors = corridor.servedDoorCount > 0 ? ' · ${corridor.servedDoorCount} loading door(s)' : "";
        rows.push(Keyed('site-access-$i',
          Text('${corridor.label} · ${Numbers.fixed(corridor.routeLengthM, 1)} m · '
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
      rows.push(Keyed("site-budget-err",
        Text('Site budget unavailable: ${state.siteBudgetError ?? ""}', null, tokens.warning, wrap)));
    }

    if (check.problems.length == 0) {
      rows.push(Keyed("site-ok", Text("No site setback, separation, access, or drainage issues.", null,
        tokens.success, caption)));
    } else {
      final shown = check.problems.length > 8 ? 8 : check.problems.length;
      for (i in 0...shown) {
        rows.push(Keyed('site-problem-$i', Text(check.problems[i], null, tokens.danger, wrap)));
      }
      if (check.problems.length > shown) {
        rows.push(Keyed("site-more",
          Text('... and ${check.problems.length - shown} more', null, tokens.textSecondary, caption)));
      }
    }
  }

  static function appendSiteBudgetSection(rows:Array<Keyed>, budget:SiteBudget, tokens:ThemeTokens,
      caption:TextStyleOverride):Void {
    rows.push(Keyed("sb-div", divider(tokens)));
    final unresolved = budget.account.unresolved().length;
    rows.push(Keyed("sb-header", Row([
      Keyed("heading", Text("Site Budget", null, tokens.textPrimary)),
      Keyed("badge", badge(unresolved == 0 ? "Reconciled" : '$unresolved unresolved',
        unresolved == 0 ? tokens.success : tokens.warning, tokens))
    ], rowStyle(6.0))));
    rows.push(Keyed("sb-kpis", Row([
      Keyed("self", metricCard("Self / Team", euros(budget.totalSelfEur), tokens)),
      Keyed("hired", metricCard("Hired", euros(budget.totalHiredEur), tokens)),
      Keyed("steel", metricCard("Steel", '${Numbers.fixed(budget.totalSteelKg, 0)} kg', tokens)),
      Keyed("concrete", metricCard("Concrete", '${Numbers.fixed(budget.totalConcreteM3, 1)} m³', tokens))
    ], wrapRowStyle(6.0))));
    for (i in 0...budget.buildings.length) {
      final entry = budget.buildings[i];
      rows.push(Keyed('sb-building-$i',
        Text('${entry.label} (${entry.kind.rawValue}) · ${Numbers.fixed(entry.floorAreaM2, 0)} m² · '
        + '${euros(entry.selfHouseEur)} self / ${euros(entry.hiredHouseEur)} hired',
        null, tokens.textSecondary, caption)));
    }
    rows.push(Keyed("sb-account",
      Text('Unified account · ${budget.account.items.length} items · $unresolved unresolved'
      + (budget.totalWallLiningEur > 0 ? ' · Wall linings ${euros(budget.totalWallLiningEur)}' : ""),
      null, tokens.textSecondary, caption)));
  }

  /** Resolve the offending HXON `#id` for a service clash. */
  public static function resolveClashBlockId(editor:ArchitectureSession, clash:ServiceClash):Null<String>
    return editor.resolveBlockId(clash.run) ?? editor.resolveBlockId(clash.other);

  /** Resolve the offending HXON `#id` for a steel connection audit finding. */
  public static function resolveSteelBlockId(editor:ArchitectureSession, finding:AuditFinding):Null<String>
    return editor.resolveBlockId(finding.host) ?? editor.resolveBlockId(finding.member)
      ?? editor.resolveBlockId(finding.connection);

  /** Resolve the offending HXON `#id` for a millwork-vs-MEP coordination issue. */
  public static function resolveMillworkBlockId(editor:ArchitectureSession, issue:CabinetMepIssue):Null<String>
    return editor.resolveBlockId(issue.serviceId) ?? editor.resolveBlockId(issue.unitId);

  /** Resolve the associated HXON `#id` for a Portuguese building code rule result, when block-scoped. */
  public static function resolveRuleBlockId(editor:ArchitectureSession, result:RuleResult):Null<String> {
    final subject = result.subject.trim();
    if (subject == "") return null;
    final plan = editor.plan;
    final ruleLower = result.rule.toLowerCase();
    function findDoor():Null<String> {
      for (level in plan.levels) {
        for (wall in level.walls) {
          for (o in wall.openings) {
            if (o.label == subject) return editor.resolveBlockId(o.id);
          }
        }
        for (poly in level.polygons) {
          for (part in poly.parts) {
            for (o in part.openings) {
              if (o.label == subject) return editor.resolveBlockId(o.id);
            }
          }
        }
      }
      return null;
    }
    function findBox():Null<String> {
      for (box in plan.building.serviceBoxes) {
        if (box.label == subject) return editor.resolveBlockId(box.id);
      }
      return null;
    }
    function findCircuit():Null<String> {
      for (c in plan.binding.value.circuit) {
        final lbl = c.header.labels.length > 0 ? c.header.labels[0] : "";
        if ('${c.code} $lbl'.trim() == subject || lbl == subject) {
          final id = c.header.id;
          if (id != null) return editor.resolveBlockId(id);
        }
      }
      return null;
    }
    function findSpace():Null<String> {
      for (level in plan.levels) {
        for (space in level.spaces) {
          if (space.label == subject || plan.roomLabel(level, space) == subject) return editor.resolveBlockId(space.id);
        }
      }
      return null;
    }
    if (ruleLower.contains("porta")) return findDoor() ?? findSpace() ?? editor.resolveBlockId(subject);
    if (ruleLower.contains("ati")) return findBox() ?? editor.resolveBlockId(subject);
    if (ruleLower.contains("circuito") || ruleLower.contains("tensão") || ruleLower.contains("cabo"))
      return findCircuit() ?? editor.resolveBlockId(subject);
    return findSpace() ?? findDoor() ?? findBox() ?? findCircuit() ?? editor.resolveBlockId(subject);
  }

  /** Resolve the authored HXON `#id` from an ADR-006 `KitLockfile` occurrence ID (`level/scope/elementId`). */
  public static function resolveKitPinBlockId(editor:ArchitectureSession, pinId:String):Null<String> {
    final trimmed = pinId.trim();
    if (trimmed == "") return null;
    if (!trimmed.contains("/")) return editor.resolveBlockId(trimmed);
    final parts = trimmed.split("/");
    var idx = parts.length - 1;
    while (idx >= 0) {
      final segment = parts[idx].trim();
      if (segment != "") {
        final resolved = editor.resolveBlockId(segment);
        if (resolved != null) return resolved;
      }
      idx--;
    }
    return null;
  }

  /** Collect all resolvable diagnostic and kit-pin HXON source links from the current building state. */
  public static function sourceLinks(state:BuildingState, editor:ArchitectureSession):Array<BuildingSourceLink> {
    final links:Array<BuildingSourceLink> = [];
    for (c in state.serviceClashes) {
      final id = resolveClashBlockId(editor, c);
      if (id != null) links.push(BuildingSourceLink("clash", id, clashText(c)));
    }
    final mw = millworkReport(state);
    if (mw != null) {
      for (issue in mw.mepIssues) {
        final id = resolveMillworkBlockId(editor, issue);
        if (id != null) links.push(BuildingSourceLink("millwork-mep", id, millworkIssueText(issue)));
      }
    }
    for (f in state.steelFindings) {
      final id = resolveSteelBlockId(editor, f);
      if (id != null) links.push(BuildingSourceLink("steel", id, steelFindingText(f)));
    }
    for (r in state.ruleResults) {
      if (r.status == RuleStatus.Pass) continue;
      final id = resolveRuleBlockId(editor, r);
      if (id != null) links.push(BuildingSourceLink("rule", id, ruleText(r)));
    }
    final report = state.kitLockReport;
    if (report != null && !report.clean) {
      for (item in report.entries) {
        if (item.status == Clean) continue;
        final id = resolveKitPinBlockId(editor, item.id);
        if (id != null) {
          links.push(BuildingSourceLink("kit-lock", id,
            '${item.id} (${item.componentId}): ${item.message}'));
        }
      }
    } else {
      for (pin in state.kitPins) {
        final id = resolveKitPinBlockId(editor, pin.id);
        if (id != null) links.push(BuildingSourceLink("kit-pin", id, '${pin.id} (${pin.blueprint.componentId})'));
      }
    }
    return links;
  }

  static function clashText(c:ServiceClash):String
    return c.segment == 0 ? 'Box ${c.run} reaches ${c.overlap} mm into ${c.other}'
      : 'Run ${c.run}, segment ${c.segment}, reaches ${c.overlap} mm into ${c.other}';

  static function steelFindingText(f:AuditFinding):String
    return '${f.code} on ${f.host}${f.member == "" ? "" : "/" + f.member}: ${f.detail}';

  static function millworkIssueText(issue:CabinetMepIssue):String {
    final tag = issue.severity == MepIssueSeverity.Error ? "Error" : "Warn";
    return '[$tag] ${issue.code}: ${issue.message}';
  }

  static function ruleText(r:RuleResult):String {
    final tag = r.status == RuleStatus.Fail ? "Fail" : "Review";
    return '[$tag] ${r.rule}, ${r.subject}: ${r.found} (req. ${r.required})';
  }

  static function diagnosticRow(key:String, text:String, color:Color, blockId:Null<String>,
      editor:Null<ArchitectureSession>, wrap:TextStyleOverride):Keyed {
    if (blockId == null || editor == null) return Keyed(key, Text(text, null, color, wrap));
    final targetId:String = blockId;
    final session:ArchitectureSession = editor;
    final textStyle = LayoutStyle {width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0)};
    final buttonStyle = LayoutStyle {height = LayoutAxis.fixed(22.0), padding = Insets(6.0, 0.0, 6.0, 0.0)};
    final lineStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = 6.0,
      childAlignY = LayoutAlignmentY.Center
    };
    return Keyed(key, Row([Keyed("text", Text(text, textStyle, color, wrap)),
      Keyed("jump", Button('#$targetId', buttonStyle, () -> {
        _ = session.focusBlock(targetId);
      }, true, ButtonVariant.Secondary))], lineStyle));
  }

  static function appendBuildingCheckSection(rows:Array<Keyed>, state:BuildingState,
      editor:Null<ArchitectureSession>, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(Keyed("hc-div", divider(tokens)));
    rows.push(Keyed("hc-heading", Text("House Check", null, tokens.textPrimary)));

    final cards:Array<Keyed> = [
      Keyed("clashes", metricCard("Clashes", state.clashCount == 0 ? "None" : '${state.clashCount}', tokens)),
      Keyed("steel",
        metricCard("Steel errors", state.steelErrorCount == 0 ? "None" : '${state.steelErrorCount}', tokens)),
      Keyed("rules", metricCard("PT rules", '${state.rulesPassed}/${state.rulesTotal} pass', tokens))
    ];
    final generalBudget = state.buildingBudget;
    if (generalBudget != null) {
      cards.push(Keyed("building-budget",
        metricCard("Budget (inc. VAT)", euros(generalBudget.grandTotalIncVat), tokens)));
    }
    if (state.teamHouseCost != null) {
      cards.push(Keyed("team-cost", metricCard("Team cost", euros(state.teamHouseCost), tokens)));
    }
    if (state.hiredHouseCost != null) {
      cards.push(Keyed("hired-cost", metricCard("Hired cost", euros(state.hiredHouseCost), tokens)));
    }
    rows.push(Keyed("hc-kpis", Row(cards, wrapRowStyle(6.0))));
    if (state.steelSummary != "") {
      rows.push(Keyed("steel-detail", Text('Steel audit · ${state.steelSummary}', null,
        tokens.textSecondary, caption)));
    }
    if (state.rulesFailed > 0 || state.rulesReview > 0) {
      rows.push(Keyed("rules-detail",
        Text('Portuguese rules (codes-pt) · ${state.rulesFailed} failed · ${state.rulesReview} to review',
        null, state.rulesFailed > 0 ? tokens.danger : tokens.warning, caption)));
    }
    var renderedStructured = false;
    if (state.serviceClashes.length > 0) {
      renderedStructured = true;
      final shown = state.serviceClashes.length > 8 ? 8 : state.serviceClashes.length;
      for (i in 0...shown) {
        final c = state.serviceClashes[i];
        final target = editor == null ? null : resolveClashBlockId(editor, c);
        rows.push(diagnosticRow('hc-clash-$i', clashText(c), tokens.danger, target, editor, wrap));
      }
      if (state.serviceClashes.length > shown) {
        rows.push(Keyed("hc-clash-more",
          Text('... and ${state.serviceClashes.length - shown} more clash(es)', null, tokens.textSecondary,
          caption)));
      }
    }
    if (state.steelFindings.length > 0) {
      final errors = state.steelFindings.filter(f -> f.severity == "error");
      final reviews = state.steelFindings.filter(f -> f.severity != "error");
      final ordered = errors.concat(reviews);
      if (errors.length > 0) renderedStructured = true;
      final shown = ordered.length > 8 ? 8 : ordered.length;
      for (i in 0...shown) {
        final f = ordered[i];
        final target = editor == null ? null : resolveSteelBlockId(editor, f);
        rows.push(diagnosticRow('hc-steel-$i', steelFindingText(f),
          f.severity == "error" ? tokens.danger : tokens.warning, target, editor, wrap));
      }
      if (ordered.length > shown) {
        rows.push(Keyed("hc-steel-more",
          Text('... and ${ordered.length - shown} more steel finding(s)', null, tokens.textSecondary, caption)));
      }
    }
    final failedRules = state.ruleResults.filter(r -> r.status == RuleStatus.Fail);
    final reviewRules = state.ruleResults.filter(r -> r.status == RuleStatus.Review);
    final flaggedRules = failedRules.concat(reviewRules);
    if (flaggedRules.length > 0) {
      if (failedRules.length > 0) renderedStructured = true;
      final shown = flaggedRules.length > 8 ? 8 : flaggedRules.length;
      for (i in 0...shown) {
        final r = flaggedRules[i];
        final target = editor == null ? null : resolveRuleBlockId(editor, r);
        rows.push(diagnosticRow('hc-rule-$i', ruleText(r),
          r.status == RuleStatus.Fail ? tokens.danger : tokens.warning, target, editor, wrap));
      }
      if (flaggedRules.length > shown) {
        rows.push(Keyed("hc-rule-more",
          Text('... and ${flaggedRules.length - shown} more rule finding(s)', null, tokens.textSecondary,
          caption)));
      }
    }
    final hc = state.houseCheck;
    if (!renderedStructured && hc != null && hc.problems.length > 0) {
      final shown = hc.problems.length > 8 ? 8 : hc.problems.length;
      for (i in 0...shown) {
        rows.push(Keyed('hc-problem-$i', Text(hc.problems[i], null, tokens.danger, wrap)));
      }
      if (hc.problems.length > shown) {
        rows.push(Keyed("hc-more",
          Text('... and ${hc.problems.length - shown} more', null, tokens.textSecondary, caption)));
      }
    } else if (state.houseCheckError != null) {
      rows.push(Keyed("hc-error", Text(state.houseCheckError ?? "", null, tokens.warning, wrap)));
    }
  }

  static function appendMillworkSection(rows:Array<Keyed>, state:BuildingState,
      editor:Null<ArchitectureSession>, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(Keyed("mw-div", divider(tokens)));
    final report = millworkReport(state);
    if (report == null || !report.hasMillwork()) {
      rows.push(Keyed("mw-header", Row([
        Keyed("heading", Text("Millwork & CNC", null, tokens.textPrimary)),
        Keyed("badge", badge("None", tokens.border, tokens))
      ], rowStyle(6.0))));
      rows.push(Keyed("mw-empty",
        Text("No cabinetry or millwork runs configured.", null, tokens.textSecondary, wrap)));
      return;
    }
    final mepErrors = report.mepErrorCount();
    final mepWarnings = report.mepWarningCount();
    final mepLabel = if (mepErrors > 0) '$mepErrors MEP error(s)'
      else if (mepWarnings > 0) '$mepWarnings MEP warn'
      else "MEP clear";
    final mepTint = if (mepErrors > 0) tokens.danger else if (mepWarnings > 0) tokens.warning else tokens.success;
    rows.push(Keyed("mw-header", Row([
      Keyed("heading", Text("Millwork & CNC", null, tokens.textPrimary)),
      Keyed("badge", badge(mepLabel, mepTint, tokens))
    ], rowStyle(6.0))));

    final panels = cutPanelCount(report);
    final sheets = report.sheetCount();
    final hwCount = hardwareTotal(report);
    rows.push(Keyed("mw-kpis", Row([
      Keyed("units", metricCard("Units", '${report.units.length}', tokens)),
      Keyed("panels", metricCard("Cut panels", '$panels', tokens)),
      Keyed("sheets", metricCard("CNC sheets", '$sheets', tokens)),
      Keyed("hardware", metricCard("Hardware", '$hwCount', tokens))
    ], wrapRowStyle(6.0))));

    final hw = report.hardware;
    rows.push(Keyed("mw-summary",
      Text('Nesting ${Numbers.fixed(report.utilizationPercent(), 1)}% · '
      + 'Edge banding ${Numbers.fixed(hw.totalEdgeBandingM, 2)} m · '
      + '${hw.hingeCount} hinges · ${hw.drawerSlidePairs} slide pairs · '
      + '${hw.handleCount} handles · ${hw.shelfPinCount} pins · ${hw.plinthLegCount} legs',
      null, tokens.textSecondary, caption)));

    if (report.nestingError != null) {
      rows.push(Keyed("mw-nest-err",
        Text('Nesting unavailable: ${report.nestingError ?? ""}', null, tokens.warning, wrap)));
    }
    if (report.mepIssues.length > 0) {
      final errors = report.mepIssues.filter(i -> i.severity == MepIssueSeverity.Error);
      final warnings = report.mepIssues.filter(i -> i.severity != MepIssueSeverity.Error);
      final ordered = errors.concat(warnings);
      final shown = ordered.length > 8 ? 8 : ordered.length;
      for (i in 0...shown) {
        final issue = ordered[i];
        final target = editor == null ? null : resolveMillworkBlockId(editor, issue);
        rows.push(diagnosticRow('mw-mep-$i', millworkIssueText(issue),
          issue.severity == MepIssueSeverity.Error ? tokens.danger : tokens.warning, target, editor, wrap));
      }
      if (ordered.length > shown) {
        rows.push(Keyed("mw-mep-more",
          Text('... and ${ordered.length - shown} more millwork MEP finding(s)', null, tokens.textSecondary,
          caption)));
      }
    }
  }

  static function appendAccountingSection(rows:Array<Keyed>, state:BuildingState, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(Keyed("acc-div", divider(tokens)));
    final statusBadge = if (state.accounting == null) badge("Unavailable", tokens.border, tokens)
      else if (state.unresolvedCount == 0) badge("Reconciled", tokens.success, tokens)
      else badge('${state.unresolvedCount} unresolved', tokens.warning, tokens);
    rows.push(Keyed("acc-header", Row([
      Keyed("heading", Text("Quantity Accounting", null, tokens.textPrimary)),
      Keyed("badge", statusBadge)
    ], rowStyle(6.0))));
    if (state.accounting != null) {
      rows.push(Keyed("acc-summary",
        Text('${state.accountedCount} accounted items · ${state.unresolvedCount} unresolved', null,
        tokens.textSecondary, caption)));
    } else if (state.accountingError != null) {
      rows.push(Keyed("acc-error", Text(state.accountingError ?? "", null, tokens.textSecondary, wrap)));
    }
  }

  static function appendWallLiningSection(rows:Array<Keyed>, state:BuildingState, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(Keyed("wl-div", divider(tokens)));
    rows.push(Keyed("wl-heading", Text("Wall-Linings Budget", null, tokens.textPrimary)));
    final budget = state.wallLiningBudget;
    if (budget == null) {
      rows.push(Keyed("wl-empty",
        Text(state.wallLiningError ?? "No wall finishes configured.", null, tokens.textSecondary, wrap)));
      return;
    }
    rows.push(Keyed("wl-kpis", Row([
      Keyed("net", metricCard("Net area", '${Numbers.fixed(budget.totalNetAreaM2, 1)} m²', tokens)),
      Keyed("sheets", metricCard("Sheets", '${budget.totalOrderedSheets}', tokens)),
      Keyed("waste", metricCard("Waste", '${Numbers.fixed(state.wallLiningWastePercent, 1)}%', tokens)),
      Keyed("total", metricCard("Inc. VAT", euros(budget.grandTotalIncVat), tokens))
    ], wrapRowStyle(6.0))));
    rows.push(Keyed("wl-breakdown",
      Text('Materials ${euros(budget.totalMaterialsIncVat)} · Labour ${euros(budget.totalLabourIncVat)} · '
      + '${Numbers.fixed(budget.totalOrderedAreaM2, 1)} m² ordered', null, tokens.textSecondary, caption)));
  }

  static function appendKitLockSection(rows:Array<Keyed>, state:BuildingState,
      editor:Null<ArchitectureSession>, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(Keyed("lock-div", divider(tokens)));
    final report = state.kitLockReport;
    final label = if (state.kitLockError != null) "Error"
      else if (report == null) "Unpinned"
      else if (report.clean) "Pinned"
      else "Drifted";
    final color = if (state.kitLockError != null) tokens.danger
      else if (report == null) tokens.warning
      else if (report.clean) tokens.success
      else tokens.warning;
    rows.push(Keyed("lock-header", Row([
      Keyed("heading", Text("ADR-006 Kit Lockfile", null, tokens.textPrimary)),
      Keyed("badge", badge(label, color, tokens))
    ], rowStyle(6.0))));
    rows.push(Keyed("lock-pins",
      Text('${state.kitPinCount} AEC component pin(s) discovered from plan', null, tokens.textSecondary, caption)));
    if (state.kitLockError != null) {
      rows.push(Keyed("lock-error", Text(state.kitLockError ?? "", null, tokens.danger, wrap)));
    } else if (report != null && !report.clean) {
      final issues = report.entries.filter(e -> e.status != Clean);
      final shown = issues.length > 6 ? 6 : issues.length;
      for (i in 0...shown) {
        final item = issues[i];
        final target = editor == null ? null : resolveKitPinBlockId(editor, item.id);
        rows.push(diagnosticRow('lock-issue-$i', '${item.id} (${item.componentId}): ${item.message}', tokens.warning,
          target, editor, wrap));
      }
      if (issues.length > shown) {
        rows.push(Keyed("lock-more",
          Text('... and ${issues.length - shown} more', null, tokens.textSecondary, caption)));
      }
    } else if (editor != null && state.kitPins.length > 0) {
      final shown = state.kitPins.length > 6 ? 6 : state.kitPins.length;
      for (i in 0...shown) {
        final pin = state.kitPins[i];
        final target = resolveKitPinBlockId(editor, pin.id);
        rows.push(diagnosticRow('lock-pin-$i', '${pin.id} (${pin.blueprint.componentId})', tokens.textSecondary,
          target, editor, wrap));
      }
      if (state.kitPins.length > shown) {
        rows.push(Keyed("lock-pins-more",
          Text('... and ${state.kitPins.length - shown} more pin(s)', null, tokens.textSecondary, caption)));
      }
    }
  }

  static function metricCard(label:String, value:String, tokens:ThemeTokens):View {
    return Column([
      Keyed("label", Text(label, null, tokens.textSecondary, TextStyleOverride.text(Length.px(11.0)))),
      Keyed("value", Text(value, null, tokens.textPrimary, TextStyleOverride.text(Length.px(13.0))))
    ], LayoutStyle {
      width = LayoutAxis.grow(78.0),
      direction = LayoutDirection.TopToBottom,
      childGap = 2.0,
      padding = Insets(8.0, 6.0, 8.0, 6.0),
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    });
  }

  static function badge(label:String, accentTint:Color, tokens:ThemeTokens):View {
    return Row([
      Keyed("dot", Box(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0), accentTint, 3.0)),
      Keyed("text", Text(label, null, tokens.textPrimary, TextStyleOverride.text(Length.px(11.0))))
    ], LayoutStyle {
      width = LayoutAxis.fit(),
      height = LayoutAxis.fit(),
      padding = Insets(5.0, 2.0, 5.0, 2.0),
      childGap = 4.0,
      background = tokens.surfaceSunken,
      radius = CornerRadii.all(tokens.radiusSmall)
    });
  }

  static function divider(tokens:ThemeTokens):View
    return Box(LayoutAxis.stretch(), LayoutAxis.fixed(1.0), tokens.border);

  static function rowStyle(gap:Float):LayoutStyle
    return LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit(), childGap = gap};

  static function wrapRowStyle(gap:Float):LayoutStyle
    return LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap,
      rowGap = gap,
      wrapMode = LayoutWrapMode.Wrap
    };

  static function compactColumnStyle(gap:Float):LayoutStyle
    return LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fit(), childGap = gap};

  static function euros(value:Float):String return '€${Math.round(value)}';
}
