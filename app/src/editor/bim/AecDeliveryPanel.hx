package app.editor.bim;

import app.bim.ArchitectureSession;
import app.editor.chrome.StyledBox;
import archkit.ServiceReview.ServiceClash;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import deliverykit.AecDeliveryState;
import deliverykit.SiteBudget;
import deliverykit.SiteCheck;
import framingkit.ConnectionAudit.AuditFinding;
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

/** One clickable diagnostic or kit-pin link from `AecDeliveryPanel` to an HXON `#id`. */
struct DeliverySourceLink {
  public final category:String;
  public final blockId:String;
  public final summary:String;
}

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
      appendHouseCheckSection(rows, state, editor, tokens, wrap, caption);
      appendAccountingSection(rows, state, tokens, wrap, caption);
      appendWallLiningSection(rows, state, tokens, wrap, caption);
      appendKitLockSection(rows, state, editor, tokens, wrap, caption);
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
    final setbacksOk = setbacks.count(c -> c.compliant());
    final conflicts = check.site.buildingConflicts;
    final conflictCount = conflicts.count(c -> c.hasConflict());
    rows.push(new Keyed("site-clearances",
      new Text('Setbacks · $setbacksOk/${setbacks.length} compliant · Inter-building clearances · '
      + (conflictCount == 0 ? '${conflicts.length} pairs clear' : '$conflictCount conflict(s)'),
      null, conflictCount == 0 && setbacksOk == setbacks.length ? tokens.textSecondary : tokens.warning, caption)));

    // Truck access corridors
    if (check.accessChecks.length > 0) {
      rows.push(new Keyed("site-access-div", divider(tokens)));
      final accessPassed = check.accessChecks.count(c -> c.compliant());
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

  /** Resolve the offending HXON `#id` for a service clash. */
  public static function resolveClashBlockId(editor:ArchitectureSession, clash:ServiceClash):Null<String>
    return editor.resolveBlockId(clash.run) ?? editor.resolveBlockId(clash.other);

  /** Resolve the offending HXON `#id` for a steel connection audit finding. */
  public static function resolveSteelBlockId(editor:ArchitectureSession, finding:AuditFinding):Null<String>
    return editor.resolveBlockId(finding.host) ?? editor.resolveBlockId(finding.member)
      ?? editor.resolveBlockId(finding.connection);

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

  /** Collect all resolvable diagnostic and kit-pin HXON source links from the current delivery state. */
  public static function sourceLinks(state:AecDeliveryState, editor:ArchitectureSession):Array<DeliverySourceLink> {
    final links:Array<DeliverySourceLink> = [];
    for (c in state.serviceClashes) {
      final id = resolveClashBlockId(editor, c);
      if (id != null) links.push(new DeliverySourceLink("clash", id, clashText(c)));
    }
    for (f in state.steelFindings) {
      final id = resolveSteelBlockId(editor, f);
      if (id != null) links.push(new DeliverySourceLink("steel", id, steelFindingText(f)));
    }
    for (r in state.ruleResults) {
      if (r.status == RuleStatus.Pass) continue;
      final id = resolveRuleBlockId(editor, r);
      if (id != null) links.push(new DeliverySourceLink("rule", id, ruleText(r)));
    }
    final report = state.kitLockReport;
    if (report != null && !report.clean) {
      for (item in report.entries) {
        if (item.status == Clean) continue;
        final id = resolveKitPinBlockId(editor, item.id);
        if (id != null) {
          links.push(new DeliverySourceLink("kit-lock", id,
            '${item.id} (${item.componentId}): ${item.message}'));
        }
      }
    } else {
      for (pin in state.kitPins) {
        final id = resolveKitPinBlockId(editor, pin.id);
        if (id != null) links.push(new DeliverySourceLink("kit-pin", id, '${pin.id} (${pin.blueprint.componentId})'));
      }
    }
    return links;
  }

  static function clashText(c:ServiceClash):String
    return c.segment == 0 ? 'Box ${c.run} reaches ${c.overlap} mm into ${c.other}'
      : 'Run ${c.run}, segment ${c.segment}, reaches ${c.overlap} mm into ${c.other}';

  static function steelFindingText(f:AuditFinding):String
    return '${f.code} on ${f.host}${f.member == "" ? "" : "/" + f.member}: ${f.detail}';

  static function ruleText(r:RuleResult):String {
    final tag = r.status == RuleStatus.Fail ? "Fail" : "Review";
    return '[$tag] ${r.rule}, ${r.subject}: ${r.found} (req. ${r.required})';
  }

  static function diagnosticRow(key:String, text:String, color:Color, blockId:Null<String>,
      editor:Null<ArchitectureSession>, wrap:TextStyleOverride):Keyed {
    if (blockId == null || editor == null) return new Keyed(key, new Text(text, null, color, wrap));
    final targetId:String = blockId;
    final session:ArchitectureSession = editor;
    final textStyle = new LayoutStyle {width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0)};
    final buttonStyle = new LayoutStyle {height = LayoutAxis.fixed(22.0), padding = new Insets(6.0, 0.0, 6.0, 0.0)};
    final lineStyle = new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = 6.0,
      childAlignY = LayoutAlignmentY.Center
    };
    return new Keyed(key, new Row([new Keyed("text", new Text(text, textStyle, color, wrap)),
      new Keyed("jump", new Button('#$targetId', buttonStyle, () -> {
        _ = session.focusBlock(targetId);
      }, true, ButtonVariant.Secondary))], lineStyle));
  }

  static function appendHouseCheckSection(rows:Array<Keyed>, state:AecDeliveryState,
      editor:Null<ArchitectureSession>, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):Void {
    rows.push(new Keyed("hc-div", divider(tokens)));
    rows.push(new Keyed("hc-heading", new Text("House Check", null, tokens.textPrimary)));

    final cards:Array<Keyed> = [
      new Keyed("clashes", metricCard("Clashes", state.clashCount == 0 ? "None" : '${state.clashCount}', tokens)),
      new Keyed("steel",
        metricCard("Steel errors", state.steelErrorCount == 0 ? "None" : '${state.steelErrorCount}', tokens)),
      new Keyed("rules", metricCard("PT rules", '${state.rulesPassed}/${state.rulesTotal} pass', tokens))
    ];
    final generalBudget = state.buildingBudget;
    if (generalBudget != null) {
      cards.push(new Keyed("building-budget",
        metricCard("Budget (inc. VAT)", euros(generalBudget.grandTotalIncVat), tokens)));
    }
    if (state.teamHouseCost != null) {
      cards.push(new Keyed("team-cost", metricCard("Team cost", euros(state.teamHouseCost), tokens)));
    }
    if (state.hiredHouseCost != null) {
      cards.push(new Keyed("hired-cost", metricCard("Hired cost", euros(state.hiredHouseCost), tokens)));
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
        rows.push(new Keyed("hc-clash-more",
          new Text('... and ${state.serviceClashes.length - shown} more clash(es)', null, tokens.textSecondary,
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
        rows.push(new Keyed("hc-steel-more",
          new Text('... and ${ordered.length - shown} more steel finding(s)', null, tokens.textSecondary, caption)));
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
        rows.push(new Keyed("hc-rule-more",
          new Text('... and ${flaggedRules.length - shown} more rule finding(s)', null, tokens.textSecondary,
          caption)));
      }
    }
    final hc = state.houseCheck;
    if (!renderedStructured && hc != null && hc.problems.length > 0) {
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

  static function appendKitLockSection(rows:Array<Keyed>, state:AecDeliveryState,
      editor:Null<ArchitectureSession>, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):Void {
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
        final target = editor == null ? null : resolveKitPinBlockId(editor, item.id);
        rows.push(diagnosticRow('lock-issue-$i', '${item.id} (${item.componentId}): ${item.message}', tokens.warning,
          target, editor, wrap));
      }
      if (issues.length > shown) {
        rows.push(new Keyed("lock-more",
          new Text('... and ${issues.length - shown} more', null, tokens.textSecondary, caption)));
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
        rows.push(new Keyed("lock-pins-more",
          new Text('... and ${state.kitPins.length - shown} more pin(s)', null, tokens.textSecondary, caption)));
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
