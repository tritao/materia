package materia.sim.blueprint.ui;

import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import materia.sim.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import haxeon.ui.widgets.layout.Box;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.ComponentContract.ParameterSource;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentDiagnostic;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Checkbox;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.project.authoring.ComponentAssembly.AssemblyParameterState;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.project.authoring.ComponentLockfile.LockDriftKind;
import std.collections.ReadonlyArray;
import std.expression.Value;

private typedef InspectorStyle = {
  final tokens:ThemeTokens;
  final wrap:TextStyleOverride;
  final caption:TextStyleOverride;
}

private typedef TargetHeaderTarget = {
  final resolved:Null<materia.project.authoring.ComponentAssembly.ResolvedOccurrence>;
  final unresolved:Null<materia.project.authoring.ComponentAssembly.UnresolvedOccurrence>;
  final variant:Null<materia.project.authoring.ComponentAssembly.AssemblyVariant>;
}

/**
 * Compact inspector panel for ADR-006 fixed-grammar `ComponentAssembly` targets driven by
 * `BlueprintAssemblySession`. Renders uniform parameter rows across all component kinds
 * (`HxonPart`, `PinnedAsset`, `Code`, `Assembly`), unresolved occurrences, and shared variants:
 * origin badges (`Authored` / `Inherited` / `Default`), formula lock indicators, Reset buttons,
 * dynamic `FieldControl` bounds/choices, unresolved-package banners, and facet summaries.
 */
class BlueprintInspectorPanel {
  public static function availableComponents(session:BlueprintAssemblySession):Array<ComponentDescriptor>
    return session.availableComponents();

  public static function originLabel(source:ParameterSource):String {
    return switch source {
      case Authored: "Authored";
      case Inherited(_): "Inherited";
      case SchemaDefault: "Default";
    };
  }

  public static function originDetail(source:ParameterSource):String {
    return switch source {
      case Authored: "Authored";
      case Inherited(id): 'Inherited (#$id)';
      case SchemaDefault: "Default";
    };
  }

  public static function sourceKindLabel(kind:ComponentSourceKind):String {
    return switch kind {
      case HxonPart: "HXON Part";
      case PinnedAsset: "Pinned Asset";
      case Code: "Coded";
      case Assembly: "Assembly";
    };
  }

  public static function boundsSummary(param:AssemblyParameterState,
      system:DisplayUnitSystem = Metric):Null<String> {
    return BlueprintQuantityInput.formatBounds(param, system);
  }

  public static function formatValue(value:Value, ?unit:String, system:DisplayUnitSystem = Metric):String {
    return BlueprintQuantityInput.formatValue(value, system, unit);
  }

  static function appendTargetHeader(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      target:TargetHeaderTarget, enabled:Bool, onRetry:Null<() -> Void>, style:InspectorStyle,
      rows:Array<Keyed>):Void {
    final resolved = target.resolved;
    final unresolved = target.unresolved;
    final variant = target.variant;
    final tokens = style.tokens;
    final caption = style.caption;
    if (resolved != null) {
      rows.push(Keyed("header",
        buildHeader(resolved.label, '#${resolved.id} · ${resolved.componentId}@${resolved.version}',
        sourceKindLabel(resolved.sourceKind), tokens.accent, tokens)));
      if (resolved.variantId != null) {
        final vId = resolved.variantId;
        final nextVariantId = freshVariantId(assembly, vId);
        rows.push(Keyed("variant-bar",
          Row([Keyed("variant-label", Text('Variant #$vId', null, tokens.textSecondary, caption)),
          Keyed("make-unique", Button("Make unique", null, () -> {
            _ = session.makeUnique(resolved.id, nextVariantId, resolved.label + " Custom");
          }, enabled, ButtonVariant.Secondary))], rowStyle(6.0))));
      }
    } else if (unresolved != null) {
      final pkgLabel = unresolved.componentId ?? unresolved.alias;
      final verSuffix = (unresolved.version != null && unresolved.version != "") ? ("@" + unresolved.version) : "";
      rows.push(Keyed("header",
        buildHeader(unresolved.label, '#${unresolved.id} · $pkgLabel$verSuffix', "Unresolved", tokens.warning,
        tokens)));
      rows.push(Keyed("unresolved-banner", buildUnresolvedBanner(unresolved.componentId ?? unresolved.alias,
        unresolved.version, unresolved.diagnostic.message, enabled, onRetry, style)));
    } else if (variant != null) {
      rows.push(Keyed("header",
        buildHeader(variant.label, 'Variant #${variant.id} · alias "${variant.alias}"', "Variant", tokens.info,
        tokens)));
    }
  }

  static function appendHostInputs(session:BlueprintAssemblySession,
      resolved:materia.project.authoring.ComponentAssembly.ResolvedOccurrence, enabled:Bool, tokens:ThemeTokens,
      wrap:TextStyleOverride, rows:Array<Keyed>):Void {
    if (resolved.descriptor.hostInputs.length == 0) return;
    final unitSystem = session.displayUnitSystem;
    rows.push(Keyed("host-divider", divider(tokens)));
    rows.push(Keyed("host-heading", Text("Host Context", null, tokens.textPrimary)));
    for (hostSpec in resolved.descriptor.hostInputs) {
      final currentVal = resolved.resolvedHost.get(hostSpec.name);
      final hostAuthored = resolved.hostInputs.get(hostSpec.name);
      final locked = hostAuthored != null && hostAuthored.formula;
      final dim = BlueprintQuantityInput.dimensionOfType(hostSpec.type);
      final unit = dim == null ? "" : BlueprintQuantityInput.displayUnit(dim, unitSystem);
      final display = currentVal == null ? "" : BlueprintQuantityInput.formatEditable(currentVal, unitSystem);
      final hostErr = session.parameterError(resolved.id, "host:" + hostSpec.name);
      final hostChildren:Array<Keyed> = [Keyed("label", Row([
        Keyed("name", Text(hostSpec.name + (hostSpec.required ? " *" : ""), null, tokens.textPrimary)),
        Keyed("badge", badge(if (locked) "fx · Locked" else if (hostAuthored != null) "Host" else "Unset",
          locked ? tokens.warning : tokens.info, tokens))
      ], rowStyle(6.0))),
        Keyed("input", TextField(display, nextText -> {
          if (!enabled || locked) return;
          _ = session.setHostParameterFromText(resolved.id, hostSpec.name, nextText);
        }, fieldStyle(), label: unit == "" ? hostSpec.name : '${hostSpec.name} ($unit)',
          readOnly: !enabled || locked))];
      if (hostErr != null) {
        hostChildren.push(Keyed("error", Text(hostErr, null, tokens.danger, wrap)));
      }
      rows.push(Keyed("host-" + hostSpec.name, Column(hostChildren, compactColumnStyle(3.0))));
    }
  }

  static function appendResolvedDetails(session:BlueprintAssemblySession,
      resolved:materia.project.authoring.ComponentAssembly.ResolvedOccurrence, tokens:ThemeTokens,
      wrap:TextStyleOverride,
      caption:TextStyleOverride, rows:Array<Keyed>):Void {
    if (resolved.diagnostics.length > 0) {
      rows.push(Keyed("diag-divider", divider(tokens)));
      rows.push(Keyed("diag-heading", Text("Diagnostics", null, tokens.textPrimary)));
      for (i in 0...resolved.diagnostics.length) {
        final d = resolved.diagnostics[i];
        final color = switch d.severity {
          case Error: tokens.danger;
          case Warning: tokens.warning;
        };
        rows.push(Keyed('diag-$i', Text('[${d.code}] ${d.message}', null, color, wrap)));
      }
    }
    final preview = session.previewMesh(resolved.id);
    final ports = session.compiled(resolved.id)?.ports;
    rows.push(Keyed("compile-divider", divider(tokens)));
    if (preview != null) {
      rows.push(Keyed("compile-status",
        Text('Fast Preview (Manifold) · ${preview.triangleCount} triangles', null, tokens.info, wrap)));
    } else if (ports != null) {
      final portNames = [for (k in ports.keys()) k];
      portNames.sort((a, b) -> std.Comparison.compare(a, b));
      final portList = portNames.length == 0 ? "none" : portNames.join(", ");
      rows.push(Keyed("compile-status",
        Text('Compiled · ${portNames.length} ports ($portList)', null, tokens.textSecondary, wrap)));
    } else {
      rows.push(Keyed("compile-status", Text("Not compiled", null, tokens.textSecondary, caption)));
    }
    final facets:Null<ReadonlyArray<BlueprintFacet>> = resolved.blueprint?.facets;
    if (facets != null && facets.length > 0) {
      rows.push(Keyed("facets-divider", divider(tokens)));
      rows.push(Keyed("facets-heading", Text('Facets (${facets.length})', null, tokens.textPrimary)));
      for (i in 0...facets.length) rows.push(Keyed('facet-$i', buildFacetCard(facets[i], tokens, wrap, caption)));
    }
  }

  public static function driftKindLabel(kind:LockDriftKind):String {
    return switch kind {
      case UnpinnedPackage: "Unpinned";
      case VersionMismatch: "Version";
      case BlueprintDrift: "Drift";
      case AssetHashMismatch: "Asset Hash";
      case MissingLockedOccurrence: "Missing";
      case UnresolvedOccurrence: "Unresolved";
    };
  }

  public static function build(session:BlueprintAssemblySession, targetId:String, context:BuildContext,
      enabled:Bool = true, ?onRetry:() -> Void, ?onExport:(BlueprintExportKind) -> Void):View {
    // Subscribe reactively to session mutations, unit toggle, validation errors, joint/parameter preview, integrity, and exports.
    _ = session.revision;
    _ = session.integrityRevision;
    _ = session.jointPreviewRevision;
    _ = session.liveJointClashCheck;
    _ = session.parameterPreviewRevision;
    _ = session.fastPreviewActive;
    _ = session.parameterErrorRevision;
    _ = session.authoringToolRevision;
    _ = session.exportRevision;
    _ = session.displayUnitSystem;
    final tokens = context.theme.tokens;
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
    final assembly = session.evaluated();
    if (session.closed || assembly == null) {
      rows.push(Keyed("empty", Text("No blueprint assembly open.", null, tokens.textSecondary, wrap)));
      return Column(rows, panelStyle);
    }

    final resolved = session.occurrence(targetId);
    final unresolved = session.unresolvedOccurrence(targetId);
    final variant = session.variant(targetId);
    if (resolved == null && unresolved == null && variant == null) {
      rows.push(Keyed("missing-target",
        Text('Select a component or variant (unknown target #$targetId).', null, tokens.textSecondary, wrap)));
      return Column(rows, panelStyle);
    }

    final style:InspectorStyle = {tokens: tokens, wrap: wrap, caption: caption};
    appendTargetHeader(session, assembly, {resolved: resolved, unresolved: unresolved, variant: variant}, enabled,
      onRetry, style, rows);
    if (resolved != null) {
      rows.push(Keyed("pose-mode",
        BlueprintInspectorSections.buildPoseModeRow(session, resolved, enabled, tokens, caption)));
    }
    rows.push(Keyed("display-units",
      BlueprintInspectorSections.buildDisplayUnitBar(session, enabled, tokens, caption)));
    if (session.lastError != null)
      rows.push(Keyed("last-error", Text(session.lastError ?? "", null, tokens.danger, wrap)));

    final params = switch session.inspect(targetId) {
      case Ok(list): list;
      case Err(reason):
        rows.push(Keyed("inspect-error", Text(reason, null, tokens.danger, wrap)));
        [];
    };
    rows.push(Keyed("params-divider", divider(tokens)));
    final paramsHeaderItems:Array<Keyed> = [
      Keyed("title", Text("Parameters", null, tokens.textPrimary))
    ];
    if (session.fastPreviewActive) {
      paramsHeaderItems.push(Keyed("fast-preview", badge("Fast Preview (Manifold)", tokens.info, tokens)));
    }
    rows.push(Keyed("params-heading", Row(paramsHeaderItems, rowStyle(6.0))));
    var visibleCount = 0;
    for (param in params) {
      if (!param.control.visible) continue;
      visibleCount++;
      rows.push(Keyed("param-" + param.spec.name,
        buildParameterRow(session, targetId, param, enabled, tokens, wrap, caption)));
    }
    if (visibleCount == 0)
      rows.push(Keyed("no-params", Text("No exposed parameters.", null, tokens.textSecondary, caption)));

    if (resolved != null) {
      appendHostInputs(session, resolved, enabled, tokens, wrap, rows);
      appendResolvedDetails(session, resolved, tokens, wrap, caption, rows);
    }

    // Assembly-level Joints, Mates, Lockfile, BOM, Production Export, and Physical Integrity sections
    appendAssemblySections(rows, session, assembly, enabled, onExport, style);

    final viewportStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.grow(),
      background = tokens.surface
    };
    return ScrollView(Column(rows, panelStyle), viewportStyle, ScrollAxis.Vertical);
  }

  /** Assembly-level overview panel shown when an ADR-006 assembly is open with no single target selected. */
  public static function buildAssemblyOverview(session:BlueprintAssemblySession, context:BuildContext,
      enabled:Bool = true, ?onRetry:() -> Void, ?onExport:(BlueprintExportKind) -> Void):View {
    _ = session.revision;
    _ = session.integrityRevision;
    _ = session.jointPreviewRevision;
    _ = session.liveJointClashCheck;
    _ = session.parameterPreviewRevision;
    _ = session.fastPreviewActive;
    _ = session.parameterErrorRevision;
    _ = session.authoringToolRevision;
    _ = session.exportRevision;
    _ = session.displayUnitSystem;
    final tokens = context.theme.tokens;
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
    final assembly = session.evaluated();
    if (session.closed || assembly == null) {
      rows.push(Keyed("empty", Text("No blueprint assembly open.", null, tokens.textSecondary, wrap)));
      return Column(rows, panelStyle);
    }

    final total = assembly.resolved.length + assembly.unresolved.length;
    final subtitle = assembly.unresolved.length > 0
      ? '$total components · ${assembly.unresolved.length} unresolved · ${assembly.mates.length} mates'
      : '$total components · ${assembly.mates.length} mates · ${assembly.connections.length} connections';
    rows.push(Keyed("header", buildHeader(assembly.name, subtitle, "Assembly", tokens.accent, tokens)));
    if (session.fastPreviewActive) {
      rows.push(Keyed("fast-preview-bar",
        Row([Keyed("badge", badge("Fast Preview (Manifold)", tokens.info, tokens))], rowStyle(6.0))));
    }
    rows.push(Keyed("display-units",
      BlueprintInspectorSections.buildDisplayUnitBar(session, enabled, tokens, caption)));
    rows.push(Keyed("hint",
      Text("Select a component or variant to inspect its parameters.", null, tokens.textSecondary, caption)));
    if (assembly.unresolved.length > 0 && onRetry != null) {
      rows.push(Keyed("retry-all",
        Button("Retry registry", null, onRetry, enabled, ButtonVariant.Secondary)));
    }
    if (session.lastError != null) {
      rows.push(Keyed("last-error", Text(session.lastError ?? "", null, tokens.danger, wrap)));
    }

    appendAssemblySections(rows, session, assembly, enabled, onExport, {tokens: tokens, wrap: wrap, caption: caption});

    final viewportStyle = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.grow(),
      background = tokens.surface
    };
    return ScrollView(Column(rows, panelStyle), viewportStyle, ScrollAxis.Vertical);
  }

  static function appendAssemblySections(rows:Array<Keyed>, session:BlueprintAssemblySession,
      assembly:EvaluatedAssembly, enabled:Bool, onExport:Null<(BlueprintExportKind) -> Void>,
      style:InspectorStyle):Void {
    final tokens = style.tokens;
    final wrap = style.wrap;
    final caption = style.caption;
    final jointsSection = BlueprintInspectorSections.buildJointsSection(session, enabled, tokens, caption);
    if (jointsSection != null) {
      rows.push(Keyed("joints-divider", divider(tokens)));
      rows.push(Keyed("joints-section", jointsSection));
    }
    rows.push(Keyed("mates-divider", divider(tokens)));
    rows.push(Keyed("mates-section",
      BlueprintInspectorSections.buildMatesSection(session, assembly, enabled, tokens, wrap, caption)));
    final patternsSection = BlueprintInspectorSections.buildPatternsSection(session, assembly, enabled, tokens, wrap,
      caption);
    if (patternsSection != null) {
      rows.push(Keyed("patterns-divider", divider(tokens)));
      rows.push(Keyed("patterns-section", patternsSection));
    }
    rows.push(Keyed("lockfile-divider", divider(tokens)));
    rows.push(Keyed("lockfile-section", buildLockfileSection(session, enabled, tokens, wrap, caption)));
    rows.push(Keyed("bom-divider", divider(tokens)));
    rows.push(Keyed("bom-section", buildBomSection(assembly, tokens, wrap, caption)));
    rows.push(Keyed("export-divider", divider(tokens)));
    rows.push(Keyed("export-section",
      BlueprintInspectorSections.buildExportSection(session, enabled, onExport, tokens, wrap, caption)));
    rows.push(Keyed("integrity-divider", divider(tokens)));
    rows.push(Keyed("integrity-section",
      BlueprintInspectorSections.buildIntegritySection(session, enabled, tokens, wrap, caption)));
    final library = session.availableComponents();
    if (library.length > 0) {
      rows.push(Keyed("library-divider", divider(tokens)));
      rows.push(Keyed("library-section", buildLibrarySection(session, library, enabled, tokens, caption)));
    }
  }

  static function buildLibrarySection(session:BlueprintAssemblySession, descriptors:Array<ComponentDescriptor>,
      enabled:Bool, tokens:ThemeTokens, caption:TextStyleOverride):View {
    final sectionRows:Array<Keyed> = [
      Keyed("lib-header", Row([
        Keyed("heading", Text("Component Library", null, tokens.textPrimary)),
        Keyed("count", badge('${descriptors.length}', tokens.info, tokens))
      ], rowStyle(6.0)))
    ];
    for (i in 0...descriptors.length) {
      final desc = descriptors[i];
      final host = BlueprintAssemblySession.defaultHostInputs(desc);
      sectionRows.push(Keyed('lib-$i-${desc.id}', Row([Keyed("info", Column([
        Keyed("label", Text(desc.label, null, tokens.textPrimary)),
        Keyed("id", Text('${desc.id}@${desc.version} · ${sourceKindLabel(desc.sourceKind)}', null,
          tokens.textSecondary, caption))
      ], LayoutStyle {
        width = LayoutAxis.grow(),
        height = LayoutAxis.fit(),
        childGap = 1.0
      })),
        Keyed("insert", Button("Insert", null, () -> {
          if (host != null) {
            _ = session.insertComponent(desc.id, desc.label, InsertComponentOptions(host:));
          } else {
            _ = session.insertComponent(desc.id, desc.label);
          }
        }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Insert ${desc.label}'))], rowStyle(6.0))));
    }
    return Column(sectionRows, compactColumnStyle(4.0));
  }

  static function buildLockfileSection(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final status = session.lockfileStatus();
    final lockError = session.lockfileError;
    final hasLock = session.lockfileSource != null;

    final statusLabel = if (!hasLock) "Missing"
      else if (lockError != null || status == null) "Invalid"
      else if (status.clean) "Pinned"
      else "Drifted";
    final statusColor = if (!hasLock) tokens.warning
      else if (lockError != null || status == null) tokens.danger
      else if (status.clean) tokens.success
      else tokens.warning;

    final sectionRows:Array<Keyed> = [
      Keyed("lock-header", Row([
        Keyed("heading", Text("Lockfile", null, tokens.textPrimary)),
        Keyed("badge", badge(statusLabel, statusColor, tokens))
      ], rowStyle(6.0)))
    ];

    if (!hasLock) {
      sectionRows.push(Keyed("lock-detail",
        Text("No materia.lock.hxon attached.", null, tokens.textSecondary, caption)));
      sectionRows.push(Keyed("lock-actions",
        Row([Keyed("capture", Button("Capture Lockfile", null, () -> {
          _ = session.captureLockfile();
        }, enabled, ButtonVariant.Secondary))], rowStyle(6.0))));
    } else if (lockError != null || status == null) {
      sectionRows.push(Keyed("lock-error",
        Text(lockError ?? "Could not verify lockfile.", null, tokens.danger, wrap)));
      sectionRows.push(Keyed("lock-actions",
        Row([Keyed("capture", Button("Capture Lockfile", null, () -> {
          _ = session.captureLockfile();
        }, enabled, ButtonVariant.Secondary))], rowStyle(6.0))));
    } else if (status.clean) {
      sectionRows.push(Keyed("lock-detail",
        Text('${status.lockfile.packages.length} packages · ${status.lockfile.occurrences.length} occurrences pinned',
        null, tokens.textSecondary, caption)));
      if (session.canRollbackLockfile()) {
        sectionRows.push(Keyed("lock-actions", Row([Keyed("rollback", Button("Rollback", null, () -> {
          _ = session.rollbackLockfile();
        }, enabled, ButtonVariant.Secondary))], rowStyle(6.0))));
      }
    } else {
      sectionRows.push(Keyed("lock-detail",
        Text('${status.findings.length} drift finding(s)', null, tokens.warning, caption)));
      final shown = status.findings.length > 6 ? 6 : status.findings.length;
      for (i in 0...shown) {
        final f = status.findings[i];
        sectionRows.push(Keyed('lock-finding-$i',
          Text('[${driftKindLabel(f.kind)}] ${f.message}', null, tokens.textSecondary, wrap)));
      }
      if (status.findings.length > shown) {
        sectionRows.push(Keyed("lock-more",
          Text('... and ${status.findings.length - shown} more', null, tokens.textSecondary, caption)));
      }
      final actionButtons:Array<Keyed> = [Keyed("upgrade", Button("Upgrade", null, () -> {
        _ = session.upgradeLockfile();
      }, enabled, ButtonVariant.Secondary))];
      if (session.canRollbackLockfile()) {
        actionButtons.push(Keyed("rollback", Button("Rollback", null, () -> {
          _ = session.rollbackLockfile();
        }, enabled, ButtonVariant.Secondary)));
      }
      sectionRows.push(Keyed("lock-actions", Row(actionButtons, rowStyle(6.0))));
    }

    return Column(sectionRows, compactColumnStyle(4.0));
  }

  static function buildBomSection(assembly:EvaluatedAssembly, tokens:ThemeTokens, wrap:TextStyleOverride,
      caption:TextStyleOverride):View {
    final bomLines = assembly.billOfMaterials();
    final sectionRows:Array<Keyed> = [
      Keyed("bom-header", Row([
        Keyed("heading", Text("Bill of Materials", null, tokens.textPrimary)),
        Keyed("count", badge('${bomLines.length} lines', tokens.info, tokens))
      ], rowStyle(6.0))),
      Keyed("bom-summary",
        Text('${assembly.resolved.length} components · ${assembly.connections.length} connections · '
        + '${assembly.bomItems.length} consumables', null, tokens.textSecondary, caption))
    ];

    if (bomLines.length == 0 && assembly.connections.length == 0) {
      sectionRows.push(Keyed("bom-empty",
        Text("No purchasing facets, connections, or consumables.", null, tokens.textSecondary, caption)));
    } else {
      for (i in 0...bomLines.length) {
        final line = bomLines[i];
        final mfg = (line.manufacturer != null && line.manufacturer != "") ? (' · ' + line.manufacturer) : "";
        sectionRows.push(Keyed('bom-line-$i', Column([
          Keyed("title", Text('${line.partNumber} · ${line.description}', null, tokens.textPrimary, wrap)),
          Keyed("meta",
            Text('${formatFloat(line.quantity)} ${line.unit} · ${line.category}$mfg', null, tokens.textSecondary,
            caption))
        ], LayoutStyle {
          width = LayoutAxis.stretch(),
          height = LayoutAxis.fit(),
          padding = Insets(6.0, 5.0, 6.0, 5.0),
          childGap = 2.0,
          background = tokens.surfaceRaised,
          radius = CornerRadii.all(tokens.radiusSmall)
        })));
      }
      if (assembly.connections.length > 0) {
        sectionRows.push(Keyed("bom-conn-heading",
          Text('Connections (${assembly.connections.length})', null, tokens.textPrimary, caption)));
        for (i in 0...assembly.connections.length) {
          final conn = assembly.connections[i];
          final lenText = conn.length != null ? (' · ${formatFloat(conn.length)} mm') : "";
          final specText = (conn.spec != null && conn.spec != "") ? (' · ' + conn.spec) : "";
          sectionRows.push(Keyed('bom-conn-$i',
            Text('${conn.label} (${conn.kind}) · ${conn.from} -> ${conn.to}$lenText$specText', null,
            tokens.textSecondary, wrap)));
        }
      }
    }

    return Column(sectionRows, compactColumnStyle(4.0));
  }

  static function buildHeader(title:String, subtitle:String, kindText:String, badgeColor:Color,
      tokens:ThemeTokens):View {
    return Column([
      Keyed("title-row", Row([
        Keyed("title", Text(title, null, tokens.textPrimary)),
        Keyed("kind", badge(kindText, badgeColor, tokens))
      ], rowStyle(6.0))),
      Keyed("subtitle", Text(subtitle, null, tokens.textSecondary, TextStyleOverride.text(Length.px(11.0))))
    ], compactColumnStyle(3.0));
  }

  static function buildUnresolvedBanner(componentId:String, version:Null<String>, message:String, enabled:Bool,
      onRetry:Null<() -> Void>, style:InspectorStyle):View {
    final tokens = style.tokens;
    final wrap = style.wrap;
    final caption = style.caption;
    final verText = (version != null && version != "") ? ("@" + version) : "";
    final bannerRows:Array<Keyed> = [
      Keyed("title", Text('Unresolved package: $componentId$verText', null, tokens.warning, wrap)),
      Keyed("detail", Text(message, null, tokens.textSecondary, wrap)),
      Keyed("hint", Text("Authored inputs are preserved. Install the package and retry.", null,
        tokens.textSecondary, caption))
    ];
    if (onRetry != null) {
      bannerRows.push(Keyed("retry",
        Button("Retry registry", null, onRetry, enabled, ButtonVariant.Secondary)));
    }
    return Row([
      Keyed("accent", Box(LayoutAxis.fixed(3.0), LayoutAxis.stretch(), tokens.warning, 1.5)),
      Keyed("body", Column(bannerRows, LayoutStyle {
        width = LayoutAxis.grow(),
        height = LayoutAxis.fit(),
        padding = Insets(8.0, 8.0, 8.0, 8.0),
        childGap = 4.0,
        background = tokens.surfaceRaised,
        radius = CornerRadii.all(tokens.radiusMedium)
      }))
    ], rowStyle(0.0));
  }

  static function buildParameterRow(session:BlueprintAssemblySession, targetId:String, param:AssemblyParameterState,
      enabled:Bool, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final editable = enabled && param.control.enabled && !param.formula;
    final originColor = switch param.source {
      case Authored: tokens.accent;
      case Inherited(_): tokens.info;
      case SchemaDefault: tokens.border;
    };

    final unitSystem = session.displayUnitSystem;
    final unitBadge = BlueprintQuantityInput.unitSuffix(param, unitSystem);
    final metaItems:Array<Keyed> = [
      Keyed("name", Text(param.spec.name, null, tokens.textPrimary)),
      Keyed("origin", badge(originLabel(param.source), originColor, tokens))
    ];
    if (unitBadge != "") {
      metaItems.push(Keyed("unit", badge(unitBadge, tokens.border, tokens)));
    }
    if (param.formula) {
      metaItems.push(Keyed("formula-lock", badge("fx · Locked", tokens.warning, tokens)));
    }
    if (param.control.hints.catalog) {
      metaItems.push(Keyed("catalog", badge("Catalog", tokens.info, tokens)));
    }

    final rowChildren:Array<Keyed> = [
      Keyed("meta", Row(metaItems, LayoutStyle {
        width = LayoutAxis.stretch(),
        height = LayoutAxis.fit(),
        childGap = 4.0,
        rowGap = 3.0,
        wrapMode = LayoutWrapMode.Wrap
      }))
    ];

    // Secondary detail line: formatted quantity value, inherited source, formula expression, or dynamic bounds
    final details:Array<String> = [];
    if (BlueprintQuantityInput.dimensionOfParam(param) != null) {
      details.push(BlueprintQuantityInput.formatValue(param.value, unitSystem, param.spec.unit));
    }
    if (param.source is Inherited(varId)) details.push('from #$varId');
    if (param.formula && param.expression != null) details.push('= ${param.expression}');
    final bounds = boundsSummary(param, unitSystem);
    if (bounds != null) details.push('range $bounds');
    if (details.length > 0) {
      rowChildren.push(Keyed("details", Text(details.join(" · "), null, tokens.textSecondary, caption)));
    }

    // Value editor + Reset button
    final editorRow:Array<Keyed> = [
      Keyed("editor", buildValueControl(session, targetId, param, editable))
    ];
    if (param.canReset && !param.formula) {
      editorRow.push(Keyed("reset", Button("Reset", null, () -> {
        session.clearParameterError(targetId, param.spec.name);
        _ = session.setInput(targetId, param.spec.name, null);
      }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Reset ${param.spec.name}')));
    }
    rowChildren.push(Keyed("control", Row(editorRow, rowStyle(6.0))));
    final slider = BlueprintInspectorSections.buildParameterSlider(session, targetId, param, editable);
    if (slider != null) {
      rowChildren.push(Keyed("slider", slider));
    }

    final inlineError = session.parameterError(targetId, param.spec.name);
    if (inlineError != null) {
      rowChildren.push(Keyed("inline-error", Text(inlineError, null, tokens.danger, wrap)));
    }

    if (param.spec.description != "") {
      rowChildren.push(Keyed("doc", Text(param.spec.description, null, tokens.textSecondary, wrap)));
    }

    return Column(rowChildren, LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(6.0, 6.0, 6.0, 6.0),
      childGap = 4.0,
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    });
  }

  static function buildValueControl(session:BlueprintAssemblySession, targetId:String, param:AssemblyParameterState,
      editable:Bool):View {
    final choices = param.control.hints.choices;
    if (choices.length > 0) {
      final current = switch param.value {
        case Text(s): s;
        default: choices[0];
      };
      final options = [for (c in choices) SelectOption<String>(c, c, c)];
      if (!choices.contains(current)) options.unshift(SelectOption<String>("current:" + current, current, current));
      return Select<String>(options, current, next -> {
        if (editable) _ = session.setInput(targetId, param.spec.name, Text(next));
      }, LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(30.0)}, editable,
        accessibilityLabel: param.spec.name);
    }

    if (param.spec.type == "Bool" || param.value.match(Boolean(_))) {
      final checked = switch param.value {
        case Boolean(b): b;
        default: false;
      };
      return Checkbox(param.spec.name, checked, next -> {
        if (editable) _ = session.setInput(targetId, param.spec.name, Boolean(next));
      }, enabled: editable);
    }

    final unitSystem = session.displayUnitSystem;
    final unit = BlueprintQuantityInput.unitSuffix(param, unitSystem);
    final label = unit == "" ? param.spec.name : '${param.spec.name} ($unit)';
    final text = BlueprintQuantityInput.formatEditable(param.value, unitSystem, param.spec.unit);
    return TextField(text, nextText -> {
      if (!editable) return;
      _ = session.setParameterFromText(targetId, param.spec.name, nextText);
    }, fieldStyle(), label:, readOnly: !editable);
  }

  static function buildFacetCard(facet:BlueprintFacet, tokens:ThemeTokens, wrap:TextStyleOverride,
      caption:TextStyleOverride):View {
    final keys = [for (k in facet.fields.keys()) k];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    final pairs = [for (k in keys) {
      final v = facet.fields.get(k);
      '$k = ${v == null ? "null" : formatValue(v)}';
    }];
    return Column([
      Keyed("kind", Text(facet.kind, null, tokens.textPrimary, caption)),
      Keyed("fields", Text(pairs.join(" · "), null, tokens.textSecondary, wrap))
    ], LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(6.0, 6.0, 6.0, 6.0),
      childGap = 2.0,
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

  static function divider(tokens:ThemeTokens):View {
    return Box(LayoutAxis.stretch(), LayoutAxis.fixed(1.0), tokens.border);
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

  static function fieldStyle():LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(30.0)
    };
  }

  static function freshVariantId(assembly:EvaluatedAssembly,
      baseId:String):String {
    var index = 1;
    while (assembly.document.byId('${baseId}_u$index') != null) index++;
    return '${baseId}_u$index';
  }

  static function formatFloat(n:Float):String {
    return BlueprintQuantityInput.formatNumber(n);
  }
}
