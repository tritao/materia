package app.editor;

import app.BlueprintAssemblySession;
import componentkit.Blueprint.BlueprintFacet;
import componentkit.ComponentContract.ParameterSource;
import componentkit.ComponentDescriptor.ComponentSourceKind;
import componentkit.ComponentDiagnostic;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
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
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import std.collections.ReadonlyArray;
import std.expression.Value;

/**
 * Compact inspector panel for ADR-006 fixed-grammar `ComponentAssembly` targets driven by
 * `BlueprintAssemblySession`. Renders uniform parameter rows across all component kinds
 * (`HxonPart`, `PinnedAsset`, `Code`, `Assembly`), unresolved occurrences, and shared variants:
 * origin badges (`Authored` / `Inherited` / `Default`), formula lock indicators, Reset buttons,
 * dynamic `FieldControl` bounds/choices, unresolved-package banners, and facet summaries.
 */
class BlueprintInspectorPanel {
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

  public static function boundsSummary(param:AssemblyParameterState):Null<String> {
    final hints = param.control.hints;
    if (hints.minimum == null && hints.maximum == null) return null;
    final unit = unitSuffix(param);
    final suffix = unit == "" ? "" : (" " + unit);
    if (hints.minimum != null && hints.maximum != null)
      return '${formatFloat(hints.minimum)}..${formatFloat(hints.maximum)}$suffix';
    if (hints.minimum != null) return 'min ${formatFloat(hints.minimum)}$suffix';
    final maxVal = hints.maximum ?? 0.0;
    return 'max ${formatFloat(maxVal)}$suffix';
  }

  public static function formatValue(value:Value, ?unit:String):String {
    return switch value {
      case Number(n, dim):
        final suffix = (unit != null && unit != "") ? unit : (ComponentAssembly.canonicalUnit(dim) ?? "");
        suffix == "" ? formatFloat(n) : (formatFloat(n) + " " + suffix);
      case Text(s): s;
      case Boolean(b): b ? "true" : "false";
      case Nil: "null";
      case List(items): "[" + [for (item in items) formatValue(item)].join(", ") + "]";
      case Record(fields):
        final keys = [for (k in fields.keys()) k];
        keys.sort((a, b) -> std.Comparison.compare(a, b));
        "{" + [for (k in keys) {
          final v = fields.get(k);
          '$k: ${v == null ? "null" : formatValue(v)}';
        }].join(", ") + "}";
    };
  }

  static function appendTargetHeader(session:BlueprintAssemblySession,
      assembly:projectkit.authoring.ComponentAssembly.EvaluatedAssembly,
      resolved:Null<projectkit.authoring.ComponentAssembly.ResolvedOccurrence>,
      unresolved:Null<projectkit.authoring.ComponentAssembly.UnresolvedOccurrence>,
      variant:Null<projectkit.authoring.ComponentAssembly.AssemblyVariant>, enabled:Bool, onRetry:Null<Void->Void>,
      tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride, rows:Array<Keyed>):Void {
    if (resolved != null) {
      rows.push(new Keyed("header",
        buildHeader(resolved.label, '#${resolved.id} · ${resolved.componentId}@${resolved.version}',
        sourceKindLabel(resolved.sourceKind), tokens.accent, tokens)));
      if (resolved.variantId != null) {
        final vId = resolved.variantId;
        final nextVariantId = freshVariantId(assembly, vId);
        rows.push(new Keyed("variant-bar",
          new Row([new Keyed("variant-label", new Text('Variant #$vId', null, tokens.textSecondary, caption)),
          new Keyed("make-unique", new Button("Make unique", null, () -> {
            _ = session.makeUnique(resolved.id, nextVariantId, resolved.label + " Custom");
          }, enabled, ButtonVariant.Secondary))], rowStyle(6.0))));
      }
    } else if (unresolved != null) {
      final pkgLabel = unresolved.componentId ?? unresolved.alias;
      final verSuffix = (unresolved.version != null && unresolved.version != "") ? ("@" + unresolved.version) : "";
      rows.push(new Keyed("header",
        buildHeader(unresolved.label, '#${unresolved.id} · $pkgLabel$verSuffix', "Unresolved", tokens.warning,
        tokens)));
      rows.push(new Keyed("unresolved-banner", buildUnresolvedBanner(unresolved.componentId ?? unresolved.alias,
        unresolved.version, unresolved.diagnostic.message, enabled, onRetry, tokens, wrap, caption)));
    } else if (variant != null) {
      rows.push(new Keyed("header",
        buildHeader(variant.label, 'Variant #${variant.id} · alias "${variant.alias}"', "Variant", tokens.info,
        tokens)));
    }
  }

  static function appendHostInputs(session:BlueprintAssemblySession,
      resolved:projectkit.authoring.ComponentAssembly.ResolvedOccurrence, enabled:Bool, tokens:ThemeTokens,
      rows:Array<Keyed>):Void {
    if (resolved.descriptor.hostInputs.length == 0) return;
    rows.push(new Keyed("host-divider", divider(tokens)));
    rows.push(new Keyed("host-heading", new Text("Host Context", null, tokens.textPrimary)));
    for (hostSpec in resolved.descriptor.hostInputs) {
      final currentVal = resolved.resolvedHost.get(hostSpec.name);
      final hostAuthored = resolved.hostInputs.get(hostSpec.name);
      final locked = hostAuthored != null && hostAuthored.formula;
      final unit = hostSpec.type.startsWith("quantity:")
        ? (ComponentAssembly.canonicalUnit(hostSpec.type.substr("quantity:".length)) ?? "") : "";
      final display = currentVal == null ? "" : editableText(currentVal);
      rows.push(new Keyed("host-" + hostSpec.name, new Column([new Keyed("label", new Row([
        new Keyed("name", new Text(hostSpec.name + (hostSpec.required ? " *" : ""), null, tokens.textPrimary)),
        new Keyed("badge", badge(locked ? "fx · Locked" : (hostAuthored != null ? "Host" : "Unset"),
          locked ? tokens.warning : tokens.info, tokens))
      ], rowStyle(6.0))),
        new Keyed("input", new TextField(display, nextText -> {
          if (!enabled || locked) return;
          final parsed = parseInputValue(nextText, hostSpec.type, currentVal);
          if (parsed != null) _ = session.setHostInput(resolved.id, hostSpec.name, parsed);
        }, fieldStyle(), label: unit == "" ? hostSpec.name : '${hostSpec.name} ($unit)',
          readOnly: !enabled || locked))], compactColumnStyle(3.0))));
    }
  }

  static function appendResolvedDetails(session:BlueprintAssemblySession,
      resolved:projectkit.authoring.ComponentAssembly.ResolvedOccurrence, tokens:ThemeTokens, wrap:TextStyleOverride,
      caption:TextStyleOverride, rows:Array<Keyed>):Void {
    if (resolved.diagnostics.length > 0) {
      rows.push(new Keyed("diag-divider", divider(tokens)));
      rows.push(new Keyed("diag-heading", new Text("Diagnostics", null, tokens.textPrimary)));
      for (i in 0...resolved.diagnostics.length) {
        final d = resolved.diagnostics[i];
        final color = switch d.severity {
          case Error: tokens.danger;
          case Warning: tokens.warning;
        };
        rows.push(new Keyed('diag-$i', new Text('[${d.code}] ${d.message}', null, color, wrap)));
      }
    }
    final ports = session.compiled(resolved.id)?.ports;
    rows.push(new Keyed("compile-divider", divider(tokens)));
    if (ports != null) {
      final portNames = [for (k in ports.keys()) k];
      portNames.sort((a, b) -> std.Comparison.compare(a, b));
      final portList = portNames.length == 0 ? "none" : portNames.join(", ");
      rows.push(new Keyed("compile-status",
        new Text('Compiled · ${portNames.length} ports ($portList)', null, tokens.textSecondary, wrap)));
    } else {
      rows.push(new Keyed("compile-status", new Text("Not compiled", null, tokens.textSecondary, caption)));
    }
    final facets:Null<ReadonlyArray<BlueprintFacet>> = resolved.blueprint?.facets;
    if (facets != null && facets.length > 0) {
      rows.push(new Keyed("facets-divider", divider(tokens)));
      rows.push(new Keyed("facets-heading", new Text('Facets (${facets.length})', null, tokens.textPrimary)));
      for (i in 0...facets.length) rows.push(new Keyed('facet-$i', buildFacetCard(facets[i], tokens, wrap, caption)));
    }
  }

  public static function build(session:BlueprintAssemblySession, targetId:String, context:BuildContext,
      enabled:Bool = true, ?onRetry:Void->Void):View {
    // Subscribe reactively to session mutations.
    _ = session.revision;
    final tokens = context.theme.tokens;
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
    final assembly = session.assembly;
    if (session.closed || assembly == null) {
      rows.push(new Keyed("empty", new Text("No blueprint assembly open.", null, tokens.textSecondary, wrap)));
      return new Column(rows, panelStyle);
    }

    final resolved = session.occurrence(targetId);
    final unresolved = session.unresolvedOccurrence(targetId);
    final variant = session.variant(targetId);
    if (resolved == null && unresolved == null && variant == null) {
      rows.push(new Keyed("missing-target",
        new Text('Select a component or variant (unknown target #$targetId).', null, tokens.textSecondary, wrap)));
      return new Column(rows, panelStyle);
    }

    appendTargetHeader(session, assembly, resolved, unresolved, variant, enabled, onRetry, tokens, wrap, caption, rows);
    if (session.lastError != null)
      rows.push(new Keyed("last-error", new Text(session.lastError ?? "", null, tokens.danger, wrap)));

    final params = switch session.inspect(targetId) {
      case Ok(list): list;
      case Err(reason):
        rows.push(new Keyed("inspect-error", new Text(reason, null, tokens.danger, wrap)));
        [];
    };
    rows.push(new Keyed("params-divider", divider(tokens)));
    rows.push(new Keyed("params-heading", new Text("Parameters", null, tokens.textPrimary)));
    var visibleCount = 0;
    for (param in params) {
      if (!param.control.visible) continue;
      visibleCount++;
      rows.push(new Keyed("param-" + param.spec.name,
        buildParameterRow(session, targetId, param, enabled, tokens, wrap, caption)));
    }
    if (visibleCount == 0)
      rows.push(new Keyed("no-params", new Text("No exposed parameters.", null, tokens.textSecondary, caption)));

    if (resolved != null) {
      appendHostInputs(session, resolved, enabled, tokens, rows);
      appendResolvedDetails(session, resolved, tokens, wrap, caption, rows);
    }

    final viewportStyle = new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.grow(),
      background = tokens.surface
    };
    return new ScrollView(new Column(rows, panelStyle), viewportStyle, ScrollAxis.Vertical);
  }

  static function buildHeader(title:String, subtitle:String, kindText:String, badgeColor:Color,
      tokens:ThemeTokens):View {
    return new Column([
      new Keyed("title-row", new Row([
        new Keyed("title", new Text(title, null, tokens.textPrimary)),
        new Keyed("kind", badge(kindText, badgeColor, tokens))
      ], rowStyle(6.0))),
      new Keyed("subtitle", new Text(subtitle, null, tokens.textSecondary, TextStyleOverride.text(Length.px(11.0))))
    ], compactColumnStyle(3.0));
  }

  static function buildUnresolvedBanner(componentId:String, version:Null<String>, message:String, enabled:Bool,
      onRetry:Null<Void->Void>, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final verText = (version != null && version != "") ? ("@" + version) : "";
    final bannerRows:Array<Keyed> = [
      new Keyed("title", new Text('Unresolved package: $componentId$verText', null, tokens.warning, wrap)),
      new Keyed("detail", new Text(message, null, tokens.textSecondary, wrap)),
      new Keyed("hint", new Text("Authored inputs are preserved. Install the package and retry.", null,
        tokens.textSecondary, caption))
    ];
    if (onRetry != null) {
      bannerRows.push(new Keyed("retry",
        new Button("Retry registry", null, onRetry, enabled, ButtonVariant.Secondary)));
    }
    return new Row([
      new Keyed("accent", new StyledBox(LayoutAxis.fixed(3.0), LayoutAxis.stretch(), tokens.warning, 1.5)),
      new Keyed("body", new Column(bannerRows, new LayoutStyle {
        width = LayoutAxis.grow(),
        height = LayoutAxis.fit(),
        padding = new Insets(8.0, 8.0, 8.0, 8.0),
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

    final metaItems:Array<Keyed> = [
      new Keyed("name", new Text(param.spec.name, null, tokens.textPrimary)),
      new Keyed("origin", badge(originLabel(param.source), originColor, tokens))
    ];
    if (param.formula) {
      metaItems.push(new Keyed("formula-lock", badge("fx · Locked", tokens.warning, tokens)));
    }
    if (param.control.hints.catalog) {
      metaItems.push(new Keyed("catalog", badge("Catalog", tokens.info, tokens)));
    }

    final rowChildren:Array<Keyed> = [
      new Keyed("meta", new Row(metaItems, rowStyle(4.0)))
    ];

    // Secondary detail line: inherited source, formula expression, or dynamic bounds
    final details:Array<String> = [];
    if (param.source is Inherited(varId)) details.push('from #$varId');
    if (param.formula && param.expression != null) details.push('= ${param.expression}');
    final bounds = boundsSummary(param);
    if (bounds != null) details.push('range $bounds');
    if (details.length > 0) {
      rowChildren.push(new Keyed("details", new Text(details.join(" · "), null, tokens.textSecondary, caption)));
    }

    // Value editor + Reset button
    final editorRow:Array<Keyed> = [
      new Keyed("editor", buildValueControl(session, targetId, param, editable))
    ];
    if (param.canReset && !param.formula) {
      editorRow.push(new Keyed("reset", new Button("Reset", null, () -> {
        _ = session.setInput(targetId, param.spec.name, null);
      }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Reset ${param.spec.name}')));
    }
    rowChildren.push(new Keyed("control", new Row(editorRow, rowStyle(6.0))));

    if (param.spec.description != "") {
      rowChildren.push(new Keyed("doc", new Text(param.spec.description, null, tokens.textSecondary, wrap)));
    }

    return new Column(rowChildren, new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = new Insets(6.0, 6.0, 6.0, 6.0),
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
      final options = [for (c in choices) new SelectOption<String>(c, c, c)];
      if (!choices.contains(current)) options.unshift(new SelectOption<String>("current:" + current, current, current));
      return new Select<String>(options, current, next -> {
        if (editable) _ = session.setInput(targetId, param.spec.name, Text(next));
      }, new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(30.0)}, editable,
        accessibilityLabel: param.spec.name);
    }

    if (param.spec.type == "Bool" || param.value.match(Boolean(_))) {
      final checked = switch param.value {
        case Boolean(b): b;
        default: false;
      };
      return new Checkbox(param.spec.name, checked, next -> {
        if (editable) _ = session.setInput(targetId, param.spec.name, Boolean(next));
      }, enabled: editable);
    }

    final unit = unitSuffix(param);
    final label = unit == "" ? param.spec.name : '${param.spec.name} ($unit)';
    final text = editableText(param.value);
    return new TextField(text, nextText -> {
      if (!editable) return;
      final parsed = parseInputValue(nextText, param.spec.type, param.value);
      if (parsed != null) _ = session.setInput(targetId, param.spec.name, parsed);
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
    return new Column([
      new Keyed("kind", new Text(facet.kind, null, tokens.textPrimary, caption)),
      new Keyed("fields", new Text(pairs.join(" · "), null, tokens.textSecondary, wrap))
    ], new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = new Insets(6.0, 6.0, 6.0, 6.0),
      childGap = 2.0,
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

  static function divider(tokens:ThemeTokens):View {
    return new StyledBox(LayoutAxis.stretch(), LayoutAxis.fixed(1.0), tokens.border);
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

  static function fieldStyle():LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(30.0)
    };
  }

  static function unitSuffix(param:AssemblyParameterState):String {
    if (param.spec.unit != null && param.spec.unit != "") return param.spec.unit;
    return switch param.value {
      case Number(_, dim): ComponentAssembly.canonicalUnit(dim) ?? "";
      default:
        param.spec.type.startsWith("quantity:")
          ? (ComponentAssembly.canonicalUnit(param.spec.type.substr("quantity:".length)) ?? "") : "";
    };
  }

  static function editableText(value:Value):String {
    return switch value {
      case Number(n, _): formatFloat(n);
      case Text(s): s;
      case Boolean(b): b ? "true" : "false";
      case Nil: "";
      default: formatValue(value);
    };
  }

  static function parseInputValue(raw:String, typeName:String, current:Null<Value>):Null<Value> {
    final trimmed = raw.trim();
    if (typeName.startsWith("Null<") && (trimmed == "" || trimmed == "null")) return Value.Nil;
    final baseType = typeName.startsWith("Null<") && typeName.endsWith(">")
      ? typeName.substr(5, typeName.length - 6) : typeName;
    if (baseType.startsWith("quantity:")) {
      final dim = baseType.substr("quantity:".length);
      return switch Float.parse(trimmed) {
        case Ok(n) if (Math.isFinite(n)): Number(n, dim);
        default: null;
      };
    }
    return switch baseType {
      case "Float":
        switch Float.parse(trimmed) {
          case Ok(n) if (Math.isFinite(n)): Number(n, "");
          default: null;
        }
      case "Int":
        switch Int.parse(trimmed) {
          case Ok(i): Number(i, "");
          default: null;
        }
      case "Bool":
        switch trimmed.toLowerCase() {
          case "true", "1", "yes": Boolean(true);
          case "false", "0", "no": Boolean(false);
          default: null;
        }
      case "String":
        Text(raw);
      default:
        switch current {
          case Number(_, dim):
            switch Float.parse(trimmed) {
              case Ok(n) if (Math.isFinite(n)): Number(n, dim);
              default: null;
            }
          case Boolean(_):
            switch trimmed.toLowerCase() {
              case "true": Boolean(true);
              case "false": Boolean(false);
              default: null;
            }
          default:
            Text(raw);
        }
    };
  }

  static function freshVariantId(assembly:projectkit.authoring.ComponentAssembly.EvaluatedAssembly,
      baseId:String):String {
    var index = 1;
    while (assembly.document.byId('${baseId}_u$index') != null) index++;
    return '${baseId}_u$index';
  }

  static function formatFloat(n:Float):String {
    final clean = n == 0.0 ? 0.0 : n;
    final rounded = Math.round(clean);
    if (Math.abs(clean - rounded) < 1e-9) return '${rounded}';
    return '${clean}';
  }
}
