package app.editor.blueprint;

import app.blueprint.BlueprintAssemblyExporter;
import app.blueprint.BlueprintAssemblyExporter.BlueprintExportKind;
import app.blueprint.BlueprintAssemblySession;
import app.blueprint.BlueprintAssemblySession.KinematicJointState;
import app.blueprint.BlueprintQuantityInput;
import app.blueprint.BlueprintQuantityInput.DisplayUnitSystem;
import app.editor.chrome.StyledBox;
import app.editor.machine.MachineControlSlider;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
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
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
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
    final step = isInt ? 1.0 : Math.max(0.1, range >= 100.0 ? 1.0 : (range >= 10.0 ? 0.5 : range / 100.0));
    final dim = BlueprintQuantityInput.dimensionOfParam(param) ?? "";
    final clamped = Math.max(min, Math.min(max, currentNum));

    return new MachineControlSlider(param.spec.name, clamped, min, max, step, next -> {
      if (!editable) return;
      final snapped = isInt ? Math.round(next) : next;
      session.clearParameterError(targetId, param.spec.name);
      _ = session.previewParameter(targetId, param.spec.name, Value.Number(snapped, dim));
    }, _ -> {}, committed -> {
      if (!editable) return;
      if (committed) _ = session.commitParameterPreview('Edit ${param.spec.name}');
      else session.cancelParameterPreview();
    }, editable, null, () -> {
      if (editable && session.fastPreviewActive) {
        _ = session.commitParameterPreview('Edit ${param.spec.name}');
      }
    });
  }

  /** Metric ↔ Imperial display unit system toggle bar. */
  public static function buildDisplayUnitBar(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      caption:TextStyleOverride):View {
    final system = session.displayUnitSystem;
    final nextLabel = switch system {
      case Metric: "Switch to Imperial";
      case Imperial: "Switch to Metric";
    };
    return new Row([new Keyed("unit-info", new Column([
      new Keyed("title", new Text("Display Units", null, tokens.textPrimary)),
      new Keyed("summary", new Text(BlueprintQuantityInput.systemSummary(system), null, tokens.textSecondary, caption))
    ], new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      childGap = 1.0
    })),
      new Keyed("toggle-units", new Button(nextLabel, null, () -> {
        _ = session.toggleDisplayUnitSystem();
      }, enabled, ButtonVariant.Secondary, accessibilityLabel: "Toggle Display Unit System"))], rowStyle(6.0));
  }

  /** Occurrence pose-mode indicator (`Auto-Posed` vs `Pinned Pose`) with one-click Auto-Solve / Pin toggle. */
  public static function buildPoseModeRow(session:BlueprintAssemblySession, resolved:ResolvedOccurrence,
      enabled:Bool, tokens:ThemeTokens, caption:TextStyleOverride):View {
    final unitSystem = session.displayUnitSystem;
    final autoPosed = session.isAutoPosed(resolved.id);
    final statusText = resolved.hasExplicitPose ? "Pinned Pose" : (autoPosed ? "Auto-Posed" : "Origin");
    final statusColor = resolved.hasExplicitPose ? tokens.accent : (autoPosed ? tokens.success : tokens.border);
    final xStr = BlueprintQuantityInput.formatQuantity(resolved.pose.ox, "length", unitSystem, "mm", false);
    final yStr = BlueprintQuantityInput.formatQuantity(resolved.pose.oy, "length", unitSystem, "mm", false);
    final zStr = BlueprintQuantityInput.formatQuantity(resolved.pose.oz, "length", unitSystem, "mm", false);
    final lenUnit = BlueprintQuantityInput.displayUnit("length", unitSystem, "mm");
    final actionLabel = resolved.hasExplicitPose ? "Auto-Solve Pose" : "Pin Pose";

    return new Column([new Keyed("pose-header", new Row([new Keyed("label", new Text("Pose", null, tokens.textPrimary)),
      new Keyed("badge", badge(statusText, statusColor, tokens)),
      new Keyed("action", new Button(actionLabel, null, () -> {
        if (resolved.hasExplicitPose) _ = session.clearPose(resolved.id);
        else _ = session.pinPose(resolved.id);
      }, enabled, ButtonVariant.Secondary, accessibilityLabel: '$actionLabel for ${resolved.label}'))], rowStyle(6.0))),
        new Keyed("pose-coords",
        new Text('($xStr, $yStr, $zStr) $lenUnit', null, tokens.textSecondary, caption))], cardStyle(tokens));
  }

  /**
   * Live Kinematic Joints section (automatically visible when the assembly has 1+ kinematic mates).
   * Scrubs poses via `session.setJointPreview` without dirtying `.assembly.hxon`, with per-joint Home,
   * Home All, and Apply to File controls.
   */
  public static function buildJointsSection(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      caption:TextStyleOverride):Null<View> {
    final joints = session.kinematicJoints();
    if (joints.length == 0) return null;

    final unitSystem = session.displayUnitSystem;
    final hasDirty = session.hasDirtyJointPreview();
    final clashPairs = session.integrityOverlay.clashPairs;
    final hasLiveClash = session.liveJointClashCheck && clashPairs.length > 0;
    final headerItems:Array<Keyed> = [
      new Keyed("heading", new Text("Joints", null, tokens.textPrimary)),
      new Keyed("count", badge('${joints.length} DOF', tokens.accent, tokens))
    ];
    if (hasLiveClash) {
      final pairWord = clashPairs.length == 1 ? "pair" : "pairs";
      final volText = BlueprintQuantityInput.formatNumber(session.integrityOverlay.maxOverlapVolumeMm3(), 1);
      headerItems.push(new Keyed("live-clash-badge",
        badge('Clash (${clashPairs.length} $pairWord, $volText mm³)', tokens.danger, tokens)));
    } else if (session.liveJointClashCheck && hasDirty && session.liveJointCheckActive) {
      headerItems.push(new Keyed("live-clear-badge", badge("Clear", tokens.success, tokens)));
    }

    final rows:Array<Keyed> = [new Keyed("joints-header", new Row(headerItems, rowStyle(6.0))),
      new Keyed("joints-live-clash", new Checkbox("Live Clash Check", session.liveJointClashCheck, next -> {
        if (enabled) session.setLiveJointClashCheck(next);
      }, enabled:))];

    if (hasLiveClash) {
      final pairNames = [for (pair in clashPairs) '${pair.a} / ${pair.b}'];
      final pairWord = clashPairs.length == 1 ? "pair" : "pairs";
      final volText = BlueprintQuantityInput.formatNumber(session.integrityOverlay.maxOverlapVolumeMm3(), 1);
      rows.push(new Keyed("joints-clash-summary",
        new Text('Clash detected (${clashPairs.length} $pairWord, $volText mm³): ${pairNames.join(", ")}', null,
        tokens.danger, caption)));
    }

    for (i in 0...joints.length) {
      rows.push(new Keyed('joint-$i-${joints[i].key}',
        buildJointCard(session, joints[i], unitSystem, enabled, tokens, caption)));
    }

    rows.push(new Keyed("joints-actions", new Row([new Keyed("home-all", new Button("Home All", null, () -> {
      _ = session.resetJointsToHome();
    }, enabled, ButtonVariant.Secondary)),
      new Keyed("apply-file", new Button("Apply to File", null, () -> {
      _ = session.commitJointValues();
    }, enabled && hasDirty, ButtonVariant.Secondary))], rowStyle(6.0))));

    return new Column(rows, compactColumnStyle(5.0));
  }

  /** Assembly Mates list + Snap Fixed Mate (Auto-Pose) port-to-port creator. */
  public static function buildMatesSection(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      enabled:Bool, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final rows:Array<Keyed> = [
      new Keyed("mates-header", new Row([
        new Keyed("heading", new Text("Mates", null, tokens.textPrimary)),
        new Keyed("count", badge('${assembly.mates.length}', tokens.info, tokens))
      ], rowStyle(6.0)))
    ];

    if (assembly.mates.length == 0) {
      rows.push(new Keyed("mates-empty", new Text("No mates authored.", null, tokens.textSecondary, caption)));
    } else {
      for (i in 0...assembly.mates.length) {
        final mate = assembly.mates[i];
        final mateIndex = i;
        final title = mate.label.trim() != "" ? mate.label.trim() : (mate.id ?? 'Mate ${i + 1}');
        final toOccId = splitPortRef(mate.to)?.occId;
        final toOcc = toOccId == null ? null : assembly.occurrence(toOccId);
        final poseTag = toOcc == null ? ""
          : (toOcc.hasExplicitPose ? " · Pinned Pose" : " · Auto-Posed");
        final kindColor = mate.isKinematic() ? tokens.accent : tokens.info;
        rows.push(new Keyed('mate-$i', new Column([new Keyed("top", new Row([
          new Keyed("title", new Text(title, null, tokens.textPrimary)),
          new Keyed("kind", badge(mate.kind, kindColor, tokens))
        ], rowStyle(4.0))),
          new Keyed("endpoints",
          new Text('${mate.from} -> ${mate.to}$poseTag', null, tokens.textSecondary, wrap)),
          new Keyed("actions", new Row([new Keyed("remove", new Button("Remove", null, () -> {
            _ = session.removeMate(mateIndex);
          }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Remove mate $title'))], rowStyle(4.0)))],
            cardStyle(tokens))));
      }
    }

    final portRefs = session.availablePortRefs();
    rows.push(new Keyed("snap-3d-card", buildPortSnap3dCard(session, portRefs.length >= 2, enabled, tokens, wrap,
      caption)));
    final defaults = resolveDefaultSnapPair(session, portRefs);
    if (defaults != null) {
      final fromRef = defaults.fromRef;
      final toRef = defaults.toRef;
      final options = [for (ref in portRefs) new SelectOption<String>(ref, ref, ref)];
      final canSnap = enabled && splitPortRef(fromRef)?.occId != splitPortRef(toRef)?.occId;

      rows.push(new Keyed("snap-card",
        new Column([new Keyed("snap-title", new Text("Snap Fixed Mate (Auto-Pose)", null, tokens.textPrimary)),
        new Keyed("snap-from-label", new Text("From port", null, tokens.textSecondary, caption)),
        new Keyed("snap-from", new Select<String>(options, fromRef, next -> {
          session.setSnapFromPort(next);
        }, selectStyle(), enabled, accessibilityLabel: "Snap mate from port")),
          new Keyed("snap-to-label", new Text("To port (auto-positioned)", null, tokens.textSecondary, caption)),
          new Keyed("snap-to", new Select<String>(options, toRef, next -> {
        session.setSnapToPort(next);
      }, selectStyle(), enabled, accessibilityLabel: "Snap mate to port")),
        new Keyed("snap-action", new Button("Snap Fixed Mate (Auto-Pose)", null, () -> {
        final fromParsed = splitPortRef(fromRef);
        final toParsed = splitPortRef(toRef);
        if (fromParsed != null && toParsed != null) {
          _ = session.snapMate(fromParsed.occId, fromParsed.portName, toParsed.occId, toParsed.portName);
        }
      }, canSnap, ButtonVariant.Secondary))], cardStyle(tokens))));
    }

    return new Column(rows, compactColumnStyle(5.0));
  }

  /** On-demand Physical Integrity section with red clash / amber floating-mate 3D highlight controls. */
  public static function buildIntegritySection(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final report = session.lastIntegrityReport();
    final overlay = session.integrityOverlay;
    final statusLabel = report == null ? "Not Checked" : (report.isOk() ? "Pass" : "Fail");
    final statusColor = report == null ? tokens.border : (report.isOk() ? tokens.success : tokens.danger);

    final sectionRows:Array<Keyed> = [
      new Keyed("integrity-header", new Row([
        new Keyed("heading", new Text("Physical Integrity", null, tokens.textPrimary)),
        new Keyed("badge", badge(statusLabel, statusColor, tokens))
      ], rowStyle(6.0)))
    ];

    if (report == null) {
      sectionRows.push(new Keyed("integrity-hint",
        new Text("Run on-demand overlap and mate contact diagnostics.", null, tokens.textSecondary, caption)));
    } else if (report.isOk()) {
      sectionRows.push(new Keyed("integrity-pass",
        new Text('${report.occurrencesChecked} occurrences · 0 overlaps · ${report.mateContacts.length} mate contacts',
        null, tokens.textSecondary, caption)));
    } else {
      final errors = report.errors();
      final floatingLinks = overlay.floatingMateLinks;
      sectionRows.push(new Keyed("integrity-fail",
        new Text('${errors.length} issue(s) · ${report.overlaps.length} overlap(s) · '
        + '${floatingLinks.length} floating mate(s) · ${report.occurrencesChecked} occurrences checked', null,
        tokens.danger, caption)));
      for (i in 0...report.overlaps.length) {
        final ov = report.overlaps[i];
        sectionRows.push(new Keyed('integrity-ov-$i',
          new Text('Overlap: ${ov.a} / ${ov.b} (${BlueprintQuantityInput.formatNumber(ov.volume)} mm3)', null,
          tokens.danger, wrap)));
      }
      for (i in 0...floatingLinks.length) {
        final link = floatingLinks[i];
        sectionRows.push(new Keyed('integrity-float-$i',
          new Text('Floating mate: ${link.mateId} (${link.fromOccurrence} -> ${link.toOccurrence}, '
          + '${BlueprintQuantityInput.formatNumber(link.gapMm)} mm)', null, tokens.warning, wrap)));
      }
      final shownErrors = errors.length > 6 ? 6 : errors.length;
      for (i in 0...shownErrors) {
        final d = errors[i];
        sectionRows.push(new Keyed('integrity-err-$i',
          new Text('[${d.code}] ${d.message}', null, tokens.warning, wrap)));
      }
      if (errors.length > shownErrors) {
        sectionRows.push(new Keyed("integrity-more",
          new Text('... and ${errors.length - shownErrors} more', null, tokens.textSecondary, caption)));
      }
    }

    final highlightActive = overlay.enabled && overlay.active;
    final highlightBtnLabel = highlightActive ? "Clear Highlights" : "Highlight Issues in 3D";
    final actions:Array<Keyed> = [new Keyed("check", new Button("Check Integrity", null, () -> {
      _ = session.runIntegrityCheck();
    }, enabled, ButtonVariant.Secondary)),
      new Keyed("highlight-toggle", new Button(highlightBtnLabel, null, () -> {
      if (highlightActive) session.clearIntegrityHighlights();
      else session.setIntegrityHighlightsEnabled(true);
    }, enabled && (highlightActive || overlay.hasIssues() || !overlay.enabled), ButtonVariant.Secondary))];
    sectionRows.push(new Keyed("integrity-action", new Row(actions, rowStyle(6.0))));

    return new Column(sectionRows, compactColumnStyle(4.0));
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
    final rows:Array<Keyed> = [
      new Keyed("export-header", new Row([
        new Keyed("heading", new Text("Production Export", null, tokens.textPrimary)),
        new Keyed("badge", badge("CAD · 2D · BOM · Sim", tokens.accent, tokens))
      ], rowStyle(6.0))),
      new Keyed("export-cad-sim", new Row([
        new Keyed("export-step", new Button("STEP", null, () -> trigger(Step), canExport, ButtonVariant.Secondary,
          accessibilityLabel: "Export assembly STEP")),
        new Keyed("export-stl", new Button("STL", null, () -> trigger(Stl), canExport, ButtonVariant.Secondary,
          accessibilityLabel: "Export assembly STL")),
        new Keyed("export-mjcf", new Button("MJCF", null, () -> trigger(Mjcf), canExport, ButtonVariant.Secondary,
          accessibilityLabel: "Export MuJoCo MJCF"))
      ], rowStyle(4.0))),
      new Keyed("export-drawings", new Row([
        new Keyed("export-drawing-pdf", new Button("PDF", null, () -> trigger(DrawingPdf), canExport,
          ButtonVariant.Secondary, accessibilityLabel: "Export 2D drawing PDF")),
        new Keyed("export-drawing-svg", new Button("SVG", null, () -> trigger(DrawingSvg), canExport,
          ButtonVariant.Secondary, accessibilityLabel: "Export 2D drawing SVG")),
        new Keyed("export-drawing-dxf", new Button("DXF", null, () -> trigger(DrawingDxf), canExport,
          ButtonVariant.Secondary, accessibilityLabel: "Export 2D drawing DXF"))
      ], rowStyle(4.0))),
      new Keyed("export-bom-bundle", new Row([
        new Keyed("export-bom-json", new Button("BOM JSON", null, () -> trigger(BomJson), canExport,
          ButtonVariant.Secondary, accessibilityLabel: "Export BOM JSON")),
        new Keyed("export-bom-csv", new Button("BOM CSV", null, () -> trigger(BomCsv), canExport,
          ButtonVariant.Secondary, accessibilityLabel: "Export BOM CSV")),
        new Keyed("export-bundle", new Button("Export All", null, () -> trigger(Bundle), canExport,
          ButtonVariant.Secondary, accessibilityLabel: "Export production bundle"))
      ], rowStyle(4.0)))
    ];

    if (status != null && status.trim() != "") {
      final isErr = status.startsWith("Export failed");
      rows.push(new Keyed("export-status",
        new Text(status, null, isErr ? tokens.danger : tokens.success, wrap)));
    } else if (!canExport && enabled) {
      rows.push(new Keyed("export-hint",
        new Text("Save the assembly or use the desktop file chooser to export production files.", null,
        tokens.textSecondary, caption)));
    }

    return new Column(rows, compactColumnStyle(4.0));
  }

  static function buildPortSnap3dCard(session:BlueprintAssemblySession, hasPorts:Bool, enabled:Bool,
      tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final tool = session.portSnapTool;
    final snapRows:Array<Keyed> = [new Keyed("snap3d-head", new Row([
      new Keyed("title", new Text("3D Port Snap", null, tokens.textPrimary)),
      new Keyed("state", badge(tool.active ? "Active" : "Idle", tool.active ? tokens.accent : tokens.border, tokens))
    ], rowStyle(6.0))),
      new Keyed("snap3d-toggle",
      new Row([new Keyed("mode", new Button(tool.active ? "Cancel 3D Port Snap" : "Snap Port in 3D", null, () -> {
        _ = session.togglePortSnapMode();
      }, enabled && hasPorts, ButtonVariant.Secondary)),
        new Keyed("align", new Button('Align: ${tool.alignModeLabel()}', null, () -> {
      _ = tool.cycleAlignMode();
    }, enabled && hasPorts, ButtonVariant.Secondary)),
      new Keyed("roll", new Button('Roll: ${Math.round(tool.rollDeg)}°', null, () -> {
      _ = tool.stepRoll();
    }, enabled && hasPorts, ButtonVariant.Secondary))], rowStyle(4.0)))];
    if (tool.statusMessage != "") {
      snapRows.push(new Keyed("snap3d-status", new Text(tool.statusMessage, null, tokens.textSecondary, wrap)));
    } else if (!hasPorts) {
      snapRows.push(new Keyed("snap3d-empty",
        new Text("Add at least two components with ports to snap in 3D.", null, tokens.textSecondary, caption)));
    }
    return new Column(snapRows, cardStyle(tokens));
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
    final sliderStyle = new LayoutStyle {width = LayoutAxis.grow()};
    final valueColor = joint.isPreviewDirty ? tokens.accent : tokens.textPrimary;

    return new Column([new Keyed("head", new Row([
      new Keyed("label", new Text(joint.label, null, tokens.textPrimary)),
      new Keyed("kind", badge('${joint.kind} · ${joint.axis}', tokens.info, tokens)),
      new Keyed("value", new Text(liveText, null, valueColor))
    ], rowStyle(6.0))),
      new Keyed("slider", new Slider(joint.label, joint.previewValue, joint.sliderMin, joint.sliderMax, step, next -> {
        if (enabled) _ = session.setJointPreview(joint.key, next);
      }, sliderStyle, enabled)),
        new Keyed("foot", new Row([new Keyed("limits",
        new Text('$minText..$maxText · home $homeText', null, tokens.textSecondary, caption)),
        new Keyed("home", new Button("Home", null, () -> {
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

  static function rowStyle(gap:Float):LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap
    };
  }

  static function compactColumnStyle(gap:Float):LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap
    };
  }

  static function cardStyle(tokens:ThemeTokens):LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = new Insets(6.0, 6.0, 6.0, 6.0),
      childGap = 4.0,
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    };
  }

  static function selectStyle():LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(30.0)
    };
  }
}
