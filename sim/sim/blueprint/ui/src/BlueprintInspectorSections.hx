package materia.sim.blueprint.ui;

import app.core.ui.StudioPanel;
import app.core.ui.StudioPanel.ToolTileOptions;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Box;
import materia.component.Blueprint.BlueprintPatternKind;
import materia.component.MassBudget.AssemblyMassSummary;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Checkbox;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import materia.project.authoring.ComponentAssembly.AssemblyParameterState;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import materia.sim.blueprint.ui.BlueprintKinematicController.KinematicJointState;
import materia.sim.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import std.expression.Value;

/**
 * Modular inspector sections for ADR-006 `BlueprintInspectorPanel`:
 * display unit toggle, occurrence pose-solve mode toggle, rigid port-to-port snap mating,
 * and live kinematic joint sliders with Home / Apply-to-File controls.
 */
class BlueprintInspectorSections {
  /**
   * Live-drag parameter slider for bounded numeric parameters: scrubs live via Manifold
   * `session.previewParameter(...)` during drag and promotes to exact OCCT via
   * `session.commitParameterPreview(...)` on release (or reverts via `cancelParameterPreview()` on cancel).
   */
  public static function buildParameterSlider(session:BlueprintAssemblySession, targetId:String,
      param:AssemblyParameterState, editable:Bool):Null<View> {
    if (param.control.hints.choices.length > 0) return null;
    if (param.spec.type == "Bool" || param.value.match(Boolean(_))) return null;
    final currentNum:Null<Float> = switch param.value {
      case Number(n, _): n;
      default: null;
    };
    final min = param.control.hints.minimum;
    final max = param.control.hints.maximum;
    if (currentNum == null || min == null || max == null || !Math.isFinite(currentNum) || !Math.isFinite(min)
      || !Math.isFinite(max) || max <= min) {
      return null;
    }
    final isInt = param.spec.type == "Int" || param.spec.type == "Null<Int>";
    final range = max - min;
    final step = if (isInt) 1.0 else Math.max(0.1,
      (if (range >= 100.0) 1.0 else if (range >= 10.0) 0.5 else range / 100.0));
    final dim = BlueprintQuantityInput.dimensionOfParam(param) ?? "";
    final clamped = Math.max(min, Math.min(max, currentNum));

    return Slider(param.spec.name, clamped, min, max, step, next -> {
      if (!editable) return;
      final snapped = isInt ? Math.round(next) : next;
      session.clearParameterError(targetId, param.spec.name);
      _ = session.previewParameter(targetId, param.spec.name, Value.Number(snapped, dim));
    }, LayoutStyle {width = LayoutAxis.grow()}, enabled: editable, gestures: {onFinish: committed -> {
      if (!editable) return;
      if (committed) _ = session.commitParameterPreview('Edit ${param.spec.name}');
      else session.cancelParameterPreview();
    },
      onRelease: () -> {
      if (editable && session.fastPreviewActive)
        _ = session.commitParameterPreview('Edit ${param.spec.name}');
    }
    }, fineStep: isInt ? 1.0 : null);
  }

  /** Metric ↔ Imperial display unit system toggle bar. */
  public static function buildDisplayUnitBar(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      caption:TextStyleOverride):View {
    final system = session.displayUnitSystem;
    final nextLabel = switch system {
      case Metric: "Switch to Imperial";
      case Imperial: "Switch to Metric";
    };
    return Row([Keyed("unit-info", Column([
      Keyed("title", Text("Display Units", null, tokens.textPrimary)),
      Keyed("summary", Text(BlueprintQuantityInput.systemSummary(system), null, tokens.textSecondary, caption))
    ], LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      childGap = 1.0
    })),
      Keyed("toggle-units", Button(nextLabel, null, () -> {
        _ = session.toggleDisplayUnitSystem();
      }, enabled, ButtonVariant.Secondary, leadingIcon: IconName.Sliders, iconSize: Length.px(13.0),
        accessibilityLabel: "Toggle Display Unit System"))],
        LayoutStyle {
          width = LayoutAxis.stretch(),
          height = LayoutAxis.fit(),
          childGap = 6.0,
          rowGap = 4.0,
          childAlignY = LayoutAlignmentY.Center,
          wrapMode = LayoutWrapMode.Wrap
        });
  }

  /** Occurrence pose-mode indicator (`Auto-Posed` vs `Pinned Pose`) with one-click Auto-Solve / Pin toggle. */
  public static function buildPoseModeRow(session:BlueprintAssemblySession, resolved:ResolvedOccurrence,
      enabled:Bool, tokens:ThemeTokens, caption:TextStyleOverride):View {
    final unitSystem = session.displayUnitSystem;
    final autoPosed = session.isAutoPosed(resolved.id);
    final statusText = if (resolved.hasExplicitPose) "Pinned Pose" else if (autoPosed) "Auto-Posed" else "Origin";
    final statusColor = if (resolved.hasExplicitPose) tokens.accent else if (autoPosed) tokens.success
      else tokens.border;
    final xStr = BlueprintQuantityInput.formatQuantity(resolved.pose.ox, "length", unitSystem, "mm", false);
    final yStr = BlueprintQuantityInput.formatQuantity(resolved.pose.oy, "length", unitSystem, "mm", false);
    final zStr = BlueprintQuantityInput.formatQuantity(resolved.pose.oz, "length", unitSystem, "mm", false);
    final lenUnit = BlueprintQuantityInput.displayUnit("length", unitSystem, "mm");
    final actionLabel = resolved.hasExplicitPose ? "Auto-Solve Pose" : "Pin Pose";

    return Column([Keyed("pose-header", Row([Keyed("label", Text("Pose", null, tokens.textPrimary)),
      Keyed("badge", badge(statusText, statusColor, tokens)),
      Keyed("action", Button(actionLabel, null, () -> {
        if (resolved.hasExplicitPose) _ = session.clearPose(resolved.id);
        else _ = session.pinPose(resolved.id);
      }, enabled, ButtonVariant.Secondary, accessibilityLabel: '$actionLabel for ${resolved.label}'))], rowStyle(6.0))),
        Keyed("pose-coords",
        Text('($xStr, $yStr, $zStr) $lenUnit', null, tokens.textSecondary, caption))], cardStyle(tokens));
  }

  /**
   * Live Kinematic Joints section (automatically visible when the assembly has 1+ kinematic mates).
   * Scrubs poses via `session.setJointPreview` without dirtying `.assembly.hxon`, with per-joint Home,
   * Home All, and Apply to File controls.
   */
  public static function buildJointsSection(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      caption:TextStyleOverride):Null<View> {
    final joints = session.kinematicJoints();
    final flexJoints = session.flexibleSubAssemblyJoints();
    if (joints.length == 0 && flexJoints.length == 0) return null;

    final unitSystem = session.displayUnitSystem;
    final hasDirty = session.hasDirtyJointPreview();
    final clashPairs = session.integrityOverlay.clashPairs;
    final hasLiveClash = session.liveJointClashCheck && clashPairs.length > 0;
    final headerItems:Array<Keyed> = [
      Keyed("heading", Text("Joints", null, tokens.textPrimary)),
      Keyed("count", badge('${joints.length + flexJoints.length} DOF', tokens.accent, tokens))
    ];
    if (hasLiveClash) {
      final pairWord = clashPairs.length == 1 ? "pair" : "pairs";
      final volText = BlueprintQuantityInput.formatNumber(session.integrityOverlay.maxOverlapVolumeMm3(), 1);
      headerItems.push(Keyed("live-clash-badge",
        badge('Clash (${clashPairs.length} $pairWord, $volText mm³)', tokens.danger, tokens)));
    } else if (session.liveJointClashCheck && hasDirty && session.liveJointCheckActive) {
      headerItems.push(Keyed("live-clear-badge", badge("Clear", tokens.success, tokens)));
    }

    final rows:Array<Keyed> = [Keyed("joints-header", Row(headerItems, rowStyle(6.0))),
      Keyed("joints-live-clash", Checkbox("Live Clash Check", session.liveJointClashCheck, next -> {
        if (enabled) session.setLiveJointClashCheck(next);
      }, enabled:))];

    if (hasLiveClash) {
      final pairNames = [for (pair in clashPairs) '${pair.a} / ${pair.b}'];
      final pairWord = clashPairs.length == 1 ? "pair" : "pairs";
      final volText = BlueprintQuantityInput.formatNumber(session.integrityOverlay.maxOverlapVolumeMm3(), 1);
      rows.push(Keyed("joints-clash-summary",
        Text('Clash detected (${clashPairs.length} $pairWord, $volText mm³): ${pairNames.join(", ")}', null,
        tokens.danger, caption)));
    }

    for (i in 0...joints.length) {
      rows.push(Keyed('joint-$i-${joints[i].key}',
        buildJointCard(session, joints[i], unitSystem, enabled, tokens, caption)));
    }

    for (i in 0...flexJoints.length) {
      final fj = flexJoints[i];
      final dim = fj.kind == "prismatic" ? "length" : "angle";
      final liveText = BlueprintQuantityInput.formatQuantity(fj.previewValue, dim, unitSystem, fj.unit, true);
      final range = fj.sliderMax - fj.sliderMin;
      final step = Math.max(0.1, range >= 20.0 ? 1.0 : range / 100.0);
      final occId = fj.occurrenceId;
      final jId = fj.jointId;
      rows.push(Keyed('flex-joint-$i-${fj.key}', Column([Keyed("head", Row([
        Keyed("label", Text(fj.label, null, tokens.textPrimary)),
        Keyed("kind", badge('flexible · ${fj.kind}', tokens.accent, tokens)),
        Keyed("value", Text(liveText, null, fj.isPreviewDirty ? tokens.accent : tokens.textPrimary))
      ], rowStyle(6.0))),
        Keyed("slider", Slider(fj.label, fj.previewValue, fj.sliderMin, fj.sliderMax, step, next -> {
          if (enabled) _ = session.setFlexibleJointPreview(occId, jId, next);
        }, LayoutStyle {width = LayoutAxis.grow()}, enabled)),
          Keyed("foot", Row([Keyed("apply", Button("Apply Instance", null, () -> {
            _ = session.commitFlexibleJointOverrides(occId);
          }, enabled && fj.isPreviewDirty, ButtonVariant.Secondary))], rowStyle(6.0)))], cardStyle(tokens))));
    }

    if (joints.length > 0) {
      rows.push(Keyed("joints-actions", Row([Keyed("home-all", Button("Home All", null, () -> {
        _ = session.resetJointsToHome();
      }, enabled, ButtonVariant.Secondary)),
        Keyed("apply-file", Button("Apply to File", null, () -> {
        _ = session.commitJointValues();
      }, enabled && hasDirty, ButtonVariant.Secondary))], rowStyle(6.0))));
    }

    return Column(rows, compactColumnStyle(5.0));
  }

  /** Assembly Mates list + Snap Fixed Mate (Auto-Pose) port-to-port creator. */
  public static function buildPatternsSection(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      enabled:Bool, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):Null<View> {
    if (assembly.patterns.length == 0) return null;
    final rows:Array<Keyed> = [
      Keyed("patterns-header", Row([
        Keyed("heading", Text("Patterns", null, tokens.textPrimary)),
        Keyed("count", badge('${assembly.patterns.length}', tokens.info, tokens))
      ], rowStyle(6.0)))
    ];
    for (i in 0...assembly.patterns.length) {
      final pat = assembly.patterns[i];
      final patId = pat.id;
      final kindLabel = switch pat.kind {
        case BlueprintPatternKind.Linear: pat.count2 > 1 ? 'grid ${pat.count}x${pat.count2}' : 'linear x${pat.count}';
        case BlueprintPatternKind.Circular: 'circular x${pat.count}';
        case BlueprintPatternKind.Mirror: "mirror";
      };
      final detail = switch pat.kind {
        case BlueprintPatternKind.Linear:
          'source #${pat.source} · spacing ${BlueprintQuantityInput.formatNumber(pat.spacing, 2)} mm';
        case BlueprintPatternKind.Circular:
          'source #${pat.source} · sweep ${BlueprintQuantityInput.formatNumber(pat.totalAngleDeg, 1)}°';
        case BlueprintPatternKind.Mirror:
          'source #${pat.source} · normal (${BlueprintQuantityInput.formatNumber(pat.planeNormalX, 2)}, '
            + '${BlueprintQuantityInput.formatNumber(pat.planeNormalY, 2)}, '
            + '${BlueprintQuantityInput.formatNumber(pat.planeNormalZ, 2)})';
      };
      final skipNote = pat.skip.length > 0 ? ' · skip [${[for (s in pat.skip) '$s'].join(", ")}]' : "";
      final title = pat.label.trim() != "" ? pat.label.trim() : patId;
      rows.push(Keyed('pattern-$i-$patId', Column([Keyed("top", Row([
        Keyed("title", Text(title, null, tokens.textPrimary)),
        Keyed("kind", badge(kindLabel, tokens.accent, tokens))
      ], rowStyle(4.0))),
        Keyed("detail", Text(detail + skipNote, null, tokens.textSecondary, wrap)),
        Keyed("actions", Row([Keyed("remove", Button("Remove", null, () -> {
          _ = session.removePattern(patId);
        }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Remove pattern $title'))], rowStyle(4.0)))],
          cardStyle(tokens))));
    }
    _ = caption;
    return Column(rows, compactColumnStyle(5.0));
  }

  /** Assembly Mates list + Snap Fixed Mate (Auto-Pose) port-to-port creator. */
  public static function buildMatesSection(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      enabled:Bool, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final rows:Array<Keyed> = [
      Keyed("mates-header", StudioPanel.sectionBar("Mates", tokens, assembly.mates.length))
    ];

    if (assembly.mates.length == 0) {
      rows.push(Keyed("mates-empty", Text("No mates authored.", null, tokens.textSecondary, caption)));
    } else {
      for (i in 0...assembly.mates.length) {
        final mate = assembly.mates[i];
        final mateIndex = i;
        final title = mate.label.trim() != "" ? mate.label.trim() : (mate.id ?? 'Mate ${i + 1}');
        final toOccId = splitPortRef(mate.to)?.occId;
        final toOcc = toOccId == null ? null : assembly.occurrence(toOccId);
        final poseTag = if (toOcc == null) "" else if (toOcc.hasExplicitPose) " · Pinned Pose" else " · Auto-Posed";
        final kindColor = mate.isKinematic() ? tokens.accent : tokens.info;
        rows.push(Keyed('mate-$i', Column([Keyed("top", Row([
          Keyed("title", Text(title, null, tokens.textPrimary)),
          Keyed("kind", badge(mate.kind, kindColor, tokens))
        ], rowStyle(4.0))),
          Keyed("endpoints",
          Text('${mate.from} -> ${mate.to}$poseTag', null, tokens.textSecondary, wrap)),
          Keyed("actions", Row([Keyed("remove", Button("Remove", null, () -> {
            _ = session.removeMate(mateIndex);
          }, enabled, ButtonVariant.Secondary, leadingIcon: IconName.Trash, iconSize: Length.px(13.0),
            accessibilityLabel: 'Remove mate $title'))], rowStyle(4.0)))],
            cardStyle(tokens))));
      }
    }

    final portRefs = session.availablePortRefs();
    rows.push(Keyed("snap-3d-card", buildPortSnap3dCard(session, portRefs.length >= 2, enabled, tokens, wrap,
      caption)));
    final defaults = resolveDefaultSnapPair(session, portRefs);
    if (defaults != null) {
      final fromRef = defaults.fromRef;
      final toRef = defaults.toRef;
      final options = [for (ref in portRefs) SelectOption<String>(ref, ref, ref)];
      final canSnap = enabled && splitPortRef(fromRef)?.occId != splitPortRef(toRef)?.occId;

      rows.push(Keyed("snap-card",
        Column([Keyed("snap-title", Text("Snap Fixed Mate (Auto-Pose)", null, tokens.textPrimary)),
        Keyed("snap-from-label", Text("From port", null, tokens.textSecondary, caption)),
        Keyed("snap-from", Select<String>(options, fromRef, next -> {
          session.setSnapFromPort(next);
        }, selectStyle(), enabled, accessibilityLabel: "Snap mate from port")),
          Keyed("snap-to-label", Text("To port (auto-positioned)", null, tokens.textSecondary, caption)),
          Keyed("snap-to", Select<String>(options, toRef, next -> {
        session.setSnapToPort(next);
      }, selectStyle(), enabled, accessibilityLabel: "Snap mate to port")),
        Keyed("snap-action", Button("Snap Fixed Mate (Auto-Pose)", null, () -> {
        final fromParsed = splitPortRef(fromRef);
        final toParsed = splitPortRef(toRef);
        if (fromParsed != null && toParsed != null) {
          _ = session.snapMate(fromParsed.occId, fromParsed.portName, toParsed.occId, toParsed.portName);
        }
      }, canSnap, ButtonVariant.Primary, leadingIcon: IconName.Magnet, iconSize: Length.px(14.0)))],
        cardStyle(tokens))));
    }

    return Column(rows, compactColumnStyle(5.0));
  }

  /** On-demand Physical Integrity section with red clash / amber floating-mate 3D highlight controls. */
  public static function buildIntegritySection(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final report = session.lastIntegrityReport();
    final overlay = session.integrityOverlay;
    final statusLabel = if (report == null) "Not Checked" else if (report.isOk()) "Pass" else "Fail";
    final statusColor = if (report == null) tokens.border else if (report.isOk()) tokens.success else tokens.danger;

    final sectionRows:Array<Keyed> = [
      Keyed("integrity-header", StudioPanel.sectionBar("Physical Integrity", tokens)),
      Keyed("integrity-status", Row([Keyed("badge", badge(statusLabel, statusColor, tokens))], rowStyle(6.0)))
    ];

    if (report == null) {
      sectionRows.push(Keyed("integrity-hint",
        Text("Run on-demand overlap and mate contact diagnostics.", null, tokens.textSecondary, caption)));
    } else if (report.isOk()) {
      sectionRows.push(Keyed("integrity-pass",
        Text('${report.occurrencesChecked} occurrences · 0 overlaps · ${report.mateContacts.length} mate contacts',
        null, tokens.textSecondary, caption)));
    } else {
      final errors = report.errors();
      final floatingLinks = overlay.floatingMateLinks;
      sectionRows.push(Keyed("integrity-fail",
        Text('${errors.length} issue(s) · ${report.overlaps.length} overlap(s) · '
        + '${floatingLinks.length} floating mate(s) · ${report.occurrencesChecked} occurrences checked', null,
        tokens.danger, caption)));
      for (i in 0...report.overlaps.length) {
        final ov = report.overlaps[i];
        sectionRows.push(Keyed('integrity-ov-$i',
          Text('Overlap: ${ov.a} / ${ov.b} (${BlueprintQuantityInput.formatNumber(ov.volume)} mm3)', null,
          tokens.danger, wrap)));
      }
      for (i in 0...floatingLinks.length) {
        final link = floatingLinks[i];
        sectionRows.push(Keyed('integrity-float-$i',
          Text('Floating mate: ${link.mateId} (${link.fromOccurrence} -> ${link.toOccurrence}, '
          + '${BlueprintQuantityInput.formatNumber(link.gapMm)} mm)', null, tokens.warning, wrap)));
      }
      final shownErrors = errors.length > 6 ? 6 : errors.length;
      for (i in 0...shownErrors) {
        final d = errors[i];
        sectionRows.push(Keyed('integrity-err-$i',
          Text('[${d.code}] ${d.message}', null, tokens.warning, wrap)));
      }
      if (errors.length > shownErrors) {
        sectionRows.push(Keyed("integrity-more",
          Text('... and ${errors.length - shownErrors} more', null, tokens.textSecondary, caption)));
      }
    }

    final highlightActive = overlay.enabled && overlay.active;
    final highlightBtnLabel = highlightActive ? "Clear Highlights" : "Highlight Issues in 3D";
    final actions:Array<Keyed> = [Keyed("check", Button("Check Integrity", null, () -> {
      _ = session.runIntegrityCheck();
    }, enabled, ButtonVariant.Secondary, leadingIcon: IconName.Check, iconSize: Length.px(13.0))),
      Keyed("highlight-toggle", Button(highlightBtnLabel, null, () -> {
      if (highlightActive) session.clearIntegrityHighlights();
      else session.setIntegrityHighlightsEnabled(true);
    }, enabled && (highlightActive || overlay.hasIssues() || !overlay.enabled), ButtonVariant.Secondary,
      leadingIcon: highlightActive ? IconName.EyeOff : IconName.Eye, iconSize: Length.px(13.0)))];
    sectionRows.push(Keyed("integrity-action", Row(actions, LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = 6.0,
      rowGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap
    })));
    final summary = session.massSummary;
    if (summary != null) {
      sectionRows.push(Keyed("mass-card", buildMassCard(session, summary, enabled, tokens, wrap, caption)));
    }

    return Column(sectionRows, compactColumnStyle(4.0));
  }

  /** Mass & Inertia card: total mass, centre of gravity, principal moments, mass by material and the 3D reticle. */
  static function buildMassCard(session:BlueprintAssemblySession, summary:AssemblyMassSummary, enabled:Bool,
      tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final cog = summary.worldCogMm;
    final moments = [
      for (m in summary.principalMomentsKgM2.toArray()) BlueprintMassOverlay.formatInertia(m)
    ].join(" / ");
    final estimated = [for (b in summary.bodies) if (b.source == AnalyticEstimate) b].length;
    final rows:Array<Keyed> = [
      Keyed("mass-header", Row([
        Keyed("heading", Text("Mass & Inertia", null, tokens.textPrimary)),
        Keyed("badge", badge(BlueprintMassOverlay.formatMass(summary.totalMassKg), tokens.accent, tokens))
      ], rowStyle(6.0))),
      Keyed("mass-cog", Text('CoG (${BlueprintQuantityInput.formatNumber(cog.x, 2)}, '
        + '${BlueprintQuantityInput.formatNumber(cog.y, 2)}, ${BlueprintQuantityInput.formatNumber(cog.z, 2)}) mm',
        null, tokens.textSecondary, wrap)),
      Keyed("mass-moments", Text('Principal moments $moments', null, tokens.textSecondary, wrap))
    ];
    for (item in summary.byMaterial) {
      rows.push(Keyed('mass-material-${item.materialId}',
        Text('${item.materialName}: ${BlueprintMassOverlay.formatMass(item.totalMassKg)} · ${item.occurrenceCount} part(s)',
        null, tokens.textSecondary, caption)));
    }
    if (estimated > 0) {
      rows.push(Keyed("mass-estimated",
        Text('$estimated part(s) have no exact solid and are weighed as their bounding box', null, tokens.warning,
        caption)));
    }
    rows.push(Keyed("mass-reticle", Checkbox("Show CoG in 3D", session.massOverlayVisible, next -> {
      if (enabled) session.setMassOverlayVisible(next);
    }, enabled:)));
    return Column(rows, cardStyle(tokens));
  }

  /**
   * Production Export strip (`STEP`, `STL`, `MJCF`, `PDF`, `SVG`, `DXF`, `BOM JSON`, `BOM CSV`,
   * and full bundle) with live status feedback.
   */
  public static function buildExportSection(session:BlueprintAssemblySession, enabled:Bool,
      onExport:Null<(BlueprintExportKind) -> Void>, tokens:ThemeTokens, wrap:TextStyleOverride,
      caption:TextStyleOverride):View {
    final defaultDir = BlueprintAssemblyExporter.defaultExportDir(session);
    final canExport = enabled && (onExport != null || defaultDir != null);

    function trigger(kind:BlueprintExportKind):Void {
      if (!canExport) return;
      if (onExport != null) {
        onExport(kind);
        return;
      }
      final dir = defaultDir;
      if (dir == null) return;
      _ = BlueprintAssemblyExporter.exportSessionToDir(session, kind, dir);
    }

    final status = session.lastExportStatus;
    final exportTiles:Array<Keyed> = [
      Keyed("export-step", StudioPanel.toolTile("STEP", IconName.Cube, () -> trigger(Step),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export assembly STEP"))),
      Keyed("export-stl", StudioPanel.toolTile("STL", IconName.Cube, () -> trigger(Stl),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export assembly STL"))),
      Keyed("export-mjcf", StudioPanel.toolTile("MJCF", IconName.Sliders, () -> trigger(Mjcf),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export MuJoCo MJCF"))),
      Keyed("export-drawing-pdf", StudioPanel.toolTile("PDF", IconName.Drawing, () -> trigger(DrawingPdf),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export 2D drawing PDF"))),
      Keyed("export-drawing-svg", StudioPanel.toolTile("SVG", IconName.Drawing, () -> trigger(DrawingSvg),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export 2D drawing SVG"))),
      Keyed("export-drawing-dxf", StudioPanel.toolTile("DXF", IconName.Drawing, () -> trigger(DrawingDxf),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export 2D drawing DXF"))),
      Keyed("export-bom-json", StudioPanel.toolTile("BOM JSON", IconName.Export, () -> trigger(BomJson),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export BOM JSON"))),
      Keyed("export-bom-csv", StudioPanel.toolTile("BOM CSV", IconName.Export, () -> trigger(BomCsv),
        ToolTileOptions(enabled: canExport, accessibilityLabel: "Export BOM CSV"))),
      Keyed("export-bundle", StudioPanel.toolTile("Export All", IconName.Export, () -> trigger(Bundle),
        ToolTileOptions(enabled: canExport, variant: ButtonVariant.Primary,
        accessibilityLabel: "Export production bundle")))
    ];
    final rows:Array<Keyed> = [
      Keyed("export-header", StudioPanel.sectionBar("Production Export", tokens)),
      Keyed("export-grid", StudioPanel.toolGrid("bp-export", exportTiles, 3, 4.0, false))
    ];

    if (status != null && status.trim() != "") {
      final isErr = status.startsWith("Export failed");
      rows.push(Keyed("export-status",
        Text(status, null, isErr ? tokens.danger : tokens.success, wrap)));
    } else if (!canExport && enabled) {
      rows.push(Keyed("export-hint",
        Text("Save the assembly or use the desktop file chooser to export production files.", null,
        tokens.textSecondary, caption)));
    }

    return Column(rows, compactColumnStyle(4.0));
  }

  static function buildPortSnap3dCard(session:BlueprintAssemblySession, hasPorts:Bool, enabled:Bool,
      tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final tool = session.mateTool;
    final activeKind = BlueprintMateTool.kindPillLabel(tool.activeKind());
    final snapRows:Array<Keyed> = [Keyed("snap3d-head", Row([
      Keyed("title", Text("3D Click-to-Mate", null, tokens.textPrimary)),
      Keyed("state",
        badge(tool.active ? activeKind : "Idle", tool.active ? tokens.accent : tokens.border, tokens))
    ], rowStyle(6.0))),
      Keyed("snap3d-toggle", Row([Keyed("mode", Button(tool.active ? "Cancel 3D Mate" : "Mate in 3D", null, () -> {
        _ = session.toggleMateMode();
      }, enabled && hasPorts && !session.inContextEdit.active,
        tool.active ? ButtonVariant.Primary : ButtonVariant.Secondary, leadingIcon: IconName.Magnet,
        iconSize: Length.px(13.0))),
        Keyed("align", Button('Align: ${tool.alignModeLabel()}', null, () -> {
      _ = tool.cycleAlignMode();
    }, enabled && hasPorts, ButtonVariant.Secondary)),
      Keyed("roll", Button('Roll: ${Math.round(tool.rollDeg)}°', null, () -> {
      _ = tool.stepRoll();
    }, enabled && hasPorts, ButtonVariant.Secondary))], LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = 4.0,
      rowGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap
    }))];
    final preview = tool.currentPreview;
    if (preview != null) {
      final color = switch preview.status {
        case Valid: tokens.success;
        case Implied: tokens.warning;
        case Conflicting: tokens.danger;
      };
      snapRows.push(Keyed("snap3d-preview", Text(preview.summary, null, color, wrap)));
    } else if (tool.statusMessage != "") {
      snapRows.push(Keyed("snap3d-status", Text(tool.statusMessage, null, tokens.textSecondary, wrap)));
    } else if (!hasPorts) {
      snapRows.push(Keyed("snap3d-empty",
        Text("Add at least two components to mate in 3D.", null, tokens.textSecondary, caption)));
    }
    return Column(snapRows, cardStyle(tokens));
  }

  static function buildJointCard(session:BlueprintAssemblySession, joint:KinematicJointState,
      unitSystem:DisplayUnitSystem, enabled:Bool, tokens:ThemeTokens, caption:TextStyleOverride):View {
    final dim = joint.kind == "prismatic" ? "length" : "angle";
    final liveText = BlueprintQuantityInput.formatQuantity(joint.previewValue, dim, unitSystem, joint.unit, true);
    final homeText = BlueprintQuantityInput.formatQuantity(joint.home, dim, unitSystem, joint.unit, true);
    final minText = BlueprintQuantityInput.formatQuantity(joint.sliderMin, dim, unitSystem, joint.unit, false);
    final maxText = BlueprintQuantityInput.formatQuantity(joint.sliderMax, dim, unitSystem, joint.unit, true);
    final range = joint.sliderMax - joint.sliderMin;
    final step = Math.max(0.1, range >= 20.0 ? 1.0 : range / 100.0);
    final sliderStyle = LayoutStyle {width = LayoutAxis.grow()};
    final valueColor = joint.isPreviewDirty ? tokens.accent : tokens.textPrimary;

    return Column([Keyed("head", Row([
      Keyed("label", Text(joint.label, null, tokens.textPrimary)),
      Keyed("kind", badge('${joint.kind} · ${joint.axis}', tokens.info, tokens)),
      Keyed("value", Text(liveText, null, valueColor))
    ], rowStyle(6.0))),
      Keyed("slider", Slider(joint.label, joint.previewValue, joint.sliderMin, joint.sliderMax, step, next -> {
        if (enabled) _ = session.setJointPreview(joint.key, next);
      }, sliderStyle, enabled)),
        Keyed("foot", Row([Keyed("limits",
        Text('$minText..$maxText · home $homeText', null, tokens.textSecondary, caption)),
        Keyed("home", Button("Home", null, () -> {
          _ = session.resetJointToHome(joint.key);
        }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Home ${joint.label}'))], rowStyle(6.0)))],
          cardStyle(tokens));
  }

  static function resolveDefaultSnapPair(session:BlueprintAssemblySession,
      portRefs:Array<String>):Null<{
        fromRef:String,
        toRef:String
      }> {
    if (portRefs.length < 2) return null;
    final first = portRefs[0];
    final firstOcc = splitPortRef(first)?.occId;
    var second:Null<String> = null;
    for (ref in portRefs) {
      if (splitPortRef(ref)?.occId != firstOcc) {
        second = ref;
        break;
      }
    }
    if (second == null) return null;
    final fromRef = (session.snapFromPort != null && portRefs.contains(session.snapFromPort))
      ? session.snapFromPort : first;
    final toRef = (session.snapToPort != null && portRefs.contains(session.snapToPort))
      ? session.snapToPort : second;
    return {fromRef: fromRef, toRef: toRef};
  }

  static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.trim().splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    return {occId: pair.before.trim(), portName: pair.after.trim()};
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

  static function rowStyle(gap:Float):LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap
    };
  }

  static function compactColumnStyle(gap:Float):LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap
    };
  }

  static function cardStyle(tokens:ThemeTokens):LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(6.0, 6.0, 6.0, 6.0),
      childGap = 4.0,
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    };
  }

  static function selectStyle():LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(30.0)
    };
  }
}
