package app.editor.machine;

import gearkit.GearMeasurement;
import gearkit.GearTrace;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.plotting.PlotModel;
import haxeon.ui.plotting.PlotModel.PlotPoint;
import haxeon.ui.plotting.PlotModel.PlotRange;
import haxeon.ui.plotting.PlotModel.PlotSeries;
import haxeon.ui.plotting.PlotView;
import haxeon.ui.style.StyleType;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import std.Observable;

/** What a mounted report remembers: its width class, the details that are open, and the raw-sample view. */
class HobbingReportState implements Observable {
  /** Whether the last layout gave room for the plots side by side. */
  public var wide:Bool = false;
  /** The ids of the open disclosures. */
  public var expanded:Array<String> = [];
  public var samplesExpanded:Bool = false;
  public var page:Int = 0;
  public var copied:Bool = false;
  /** The measurement the sample page and the copy notice are about. */
  @:unobservable public var source:Null<GearMeasurement>;

  public function new(source:Null<GearMeasurement>) this.source = source;

  public function isExpanded(id:String):Bool return expanded.contains(id);

  public function toggle(id:String):Void
    expanded = isExpanded(id) ? [for (open in expanded) if (open != id) open] : expanded.concat([id]);
}

/** Scrollable report with progressive disclosure; opening details never reruns the cut. */
struct HobbingGearReport implements Stateful<HobbingReportState> {
  /** The kind of every report. */
  public static final Kind = new StyleType("hobbing-report");

  final data:HobbingReportData;
  public function new(data:HobbingReportData) this.data = data;

  public function kind():StyleType
    return Kind;

  public function createState(context:BuildContext):HobbingReportState
    return new HobbingReportState(data.measurement);

  /** A new measurement starts the samples on their first page, not yet copied. */
  public function updateState(state:HobbingReportState):Void {
    if (state.source == data.measurement) return;
    state.source = data.measurement;
    state.copied = false;
    state.page = 0;
  }

  public function body(context:BuildContext, state:HobbingReportState):ViewRoot {
    var tokens = context.theme.tokens;
    var groups = data.warnings(), warningCount = 0;
    for (group in groups) warningCount += group.length;
    var rows:Array<Keyed> = [];
    rows.push(text("heading", "HOBBING · GEAR REPORT", tokens.textSecondary));
    rows.push(text("status", data.telemetry.status,
      data.telemetry.failure == null ? tokens.textPrimary : tokens.danger));
    if (data.telemetry.failure != null) rows.push(text("failure", data.telemetry.failure, tokens.danger));
    var summary:Array<Keyed> = [
      text("cycle", 'Cycle  ${n(data.telemetry.seconds)} s', tokens.textPrimary),
      text("sync", 'Sync error  ${n(data.telemetry.syncArcsec)} arcsec', tokens.textPrimary),
      text("contacts", 'Fixture contacts  ${data.telemetry.contacts}',
        data.telemetry.contacts > 0 ? tokens.danger : tokens.textPrimary),
      text("load",
        'Estimated cutting load  ${Math.round(data.telemetry.cutting)} N · ${Math.round(data.telemetry.power)} W',
        tokens.textSecondary)
    ];
    rows.push(new Keyed("summary", new Column(summary, card(tokens))));
    rows.push(new Keyed("quality",
      new Column([
        text("qualification", data.quality(), tokens.textPrimary),
        text("reason",
          data.measurement == null ? (data.telemetry.inspectionFailure ?? (data.telemetry.complete
          ? "No inspection traces available." : "Profile and lead inspection runs when the cycle finishes."))
          : '$warningCount inspection warnings · qualification depends on sampling, coverage and assessment scope.',
          tokens.textSecondary)
      ],
      card(tokens))));
    var measured = data.measurement;
    if (measured != null) {
      var plots = [
        new Keyed("profile",
          plot("Profile", "Roll [mm]", measured.profiles, tokens)),
        new Keyed("lead",
          plot("Lead", "Axial position [mm]", measured.helices, tokens))
      ];
      var plotsStyle = flow();
      plotsStyle.childGap = 12;
      rows.push(new Keyed("plots",
        state.wide ? new Row(plots, plotsStyle) : new Column(plots, plotsStyle)));
      rows.push(text("warning-count",
        warningCount == 0 ? "No inspection warnings" : '$warningCount inspection warnings',
        tokens.textSecondary));
      for (name in ["Sampling", "Coverage", "Assessment"]) {
        var warnings = groups.get(name);
        if (warnings != null && warnings.length > 0) {
          disclosure(state,
            rows,
            name,
            '$name (${warnings.length})',
            [for (i in 0...warnings.length) text('warning-$i', "• " + warnings[i], tokens.textPrimary)],
            tokens);
        }
      }
    }
    disclosure(state,
      rows,
      "loads",
      "Load assumptions · estimated",
      [
        text("forces",
          '${Math.round(data.telemetry.cutting)} N cutting · ${Math.round(data.telemetry.radial)} N radial · ${Math.round(data.telemetry.power)} W',
          tokens.textPrimary),
        text("torques",
          'B torque ${n(data.telemetry.hobTorque)} Nm · C torque bound ${n(data.telemetry.tableTorque)} Nm',
          tokens.textPrimary),
        text("basis",
          data.telemetry.materialBasis, tokens.textSecondary),
        text("limits",
          "Kienzle window estimates; effective edge width 1 mm assumed. Overlap summed; instantaneous peaks unresolved. Requires cutting-test calibration at the stated hardness.",
          tokens.textSecondary)
      ],
      tokens);
    disclosure(state,
      rows,
      "run-details",
      "Run details",
      [
        text("windows", '${data.telemetry.windows} gash windows · ${data.telemetry.poses} poses', tokens.textPrimary),
        text("memory",
          'Peak ${data.telemetry.buffered} buffered samples · ${data.telemetry.stockKiB} KiB retained stock and force data',
          tokens.textSecondary)
      ],
      tokens);
    if (measured != null) samples(context, state, rows, tokens);
    var content = flow();
    content.padding = new Insets(12, 12, 28, 12);
    content.childGap = 10;
    content.background = tokens.surface;
    var viewport = flow();
    viewport.height = LayoutAxis.grow();
    viewport.background = tokens.surface;
    return new RootModifier().onResolved(bounds -> {
      var next = bounds.width >= 760;
      // Layout runs once a frame now; the next frame builds the wide or narrow report.
      if (next != state.wide) state.wide = next;
    }).modify(new ScrollView(new Column(rows, content), viewport)).build(context);
  }

  function disclosure(state:HobbingReportState,
      rows:Array<Keyed>,
      id:String,
      label:String,
      children:Array<Keyed>,
      tokens:ThemeTokens):Void {
    var expanded = state.isExpanded(id);
    var toggle = new ReportDisclosure(label,
      expanded,
      flow(),
      () -> state.toggle(id));
    rows.push(new Keyed("toggle-" + id, toggle));
    if (expanded) rows.push(new Keyed("details-" + id, new Column(children, card(tokens))));
  }

  function samples(context:BuildContext, state:HobbingReportState, rows:Array<Keyed>, tokens:ThemeTokens):Void {
    rows.push(new Keyed("toggle-samples",
      new ReportDisclosure("Raw samples",
      state.samplesExpanded,
      flow(),
      () -> state.samplesExpanded = !state.samplesExpanded)));
    if (!state.samplesExpanded) return;
    var children:Array<Keyed> = [];
    children.push(new Keyed("copy", new Button(state.copied ? "Copied CSV" : "Copy all samples as CSV",
      flow(), () -> {
        context.clipboard.writeText(data.csv());
        state.copied = true;
      })));
    children.push(text("scope",
      "Preview: first tooth, both flanks. CSV includes all inspected teeth. Positions in mm; deviations in µm.",
      tokens.textSecondary));
    var measured = data.measurement;
    if (measured == null) return;
    var records:Array<{kind:String, trace:GearTrace, index:Int}> = [];
    for (kind in ["Profile", "Lead"]) {
      for (trace in (kind == "Profile" ? measured.profiles : measured.helices).slice(0,
        2)) {
        for (i in 0...trace.x.length) {
          records.push({
            kind: kind,
            trace: trace,
            index: i
          });
        }
      }
    }
    var pages = Math.max(1,
      Math.ceil(records.length / 24)).toInt(),
      current = Math.min(state.page, pages - 1).toInt();
    children.push(text("page-label",
      'Page ${current+1} / $pages · ${records.length} preview samples',
      tokens.textSecondary));
    children.push(new Keyed("table-header",
      sampleRow(["x [mm]", "Raw [µm]", "Filtered [µm]"], tokens.textSecondary)));
    var lastTrace = "";
    for (r in records.slice(current * 24, (current + 1) * 24)) {
      var t = r.trace, i = r.index, traceLabel = '${r.kind} · tooth ${t.tooth} · flank ${t.flank}';
      if (traceLabel != lastTrace) {
        children.push(text('trace-${r.kind}-${t.tooth}-${t.flank}', traceLabel, flankColor(t.flank, tokens)));
        lastTrace = traceLabel;
      }
      children.push(new Keyed('sample-${r.kind}-${t.tooth}-${t.flank}-$i',
        sampleRow([n(t.x[i]), n(t.raw[i]), n(t.filtered[i])], tokens.textPrimary)));
    }
    var previous = new Button("Previous", null, () -> state.page = current - 1, current > 0);
    var next = new Button("Next", null, () -> state.page = current + 1, current < pages - 1);
    children.push(new Keyed("pagination",
      new Row([new Keyed("previous", previous), new Keyed("next", next)], flow())));
    rows.push(new Keyed("samples", new Column(children, card(tokens))));
  }

  static function sampleRow(cells:Array<String>, color:Color):View {
    return new Row([for (i in 0...cells.length) text('cell-$i', cells[i], color)], flow());
  }

  static function plot(title:String,
      xLabel:String,
      traces:Array<GearTrace>,
      tokens:ThemeTokens):View {
    var children = [text("title", title, tokens.textPrimary)];
    var selected = traces.slice(0, 2);
    if (selected.length == 0) {
      children.push(text("empty", "No traces available for this inspection.", tokens.textSecondary));
      return new Column(children, card(tokens));
    }
    var range = traceRange(selected);
    var pad = Math.max(0.5, (range.maximumY - range.minimumY) * 0.08);
    children.push(text("y-range",
      'Deviation [µm] · ${n(range.minimumY-pad)} … ${n(range.maximumY+pad)}',
      tokens.textSecondary));
    var plotStyle = flow();
    plotStyle.height = LayoutAxis.fixed(160);
    children.push(new Keyed("chart", new ReportPlot(selected, range.minimumY - pad, range.maximumY + pad,
      plotStyle, title + " filtered deviations", tokens)));
    children.push(text("x-range", '$xLabel · ${n(range.minimumX)} … ${n(range.maximumX)}', tokens.textSecondary));
    for (t in selected) {
      children.push(text('legend-${t.tooth}-${t.flank}',
        'Tooth ${t.tooth} · flank ${t.flank} · total ${n(t.total)} µm',
        flankColor(t.flank, tokens)));
    }
    return new Column(children, card(tokens));
  }

  /** The extent of the traces' filtered deviations. Throws when they have no samples. */
  static function traceRange(traces:Array<GearTrace>):PlotRange {
    var minimumX = Math.POSITIVE_INFINITY, maximumX = Math.NEGATIVE_INFINITY;
    var minimumY = Math.POSITIVE_INFINITY, maximumY = Math.NEGATIVE_INFINITY;
    for (t in traces) {
      for (i in 0...t.x.length) {
        minimumX = Math.min(minimumX, t.x[i]);
        maximumX = Math.max(maximumX, t.x[i]);
        minimumY = Math.min(minimumY, t.filtered[i]);
        maximumY = Math.max(maximumY, t.filtered[i]);
      }
    }
    if (minimumX > maximumX) throw "Gear trace has no plotting range";
    return new PlotRange(minimumX, maximumX, minimumY, maximumY);
  }

  @:allow(app.editor.machine) static function flankColor(flank:Int,
      tokens:ThemeTokens):Color return flank == 0 ? tokens.accent : tokens.surface.red > 0.5 ? Color.rgba(0.05,
    0.42,
    0.27,
    1) : tokens.success;
  static function n(value:Float):String return HobbingReportData.number(value);
  static function text(key:String, value:String, color:Color):Keyed {
    var style = flow();
    return new Keyed(key, new Text(value, style, color, TextStyleOverride.text(Length.px(12))));
  }
  static function flow():LayoutStyle {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    return style;
  }
  static function card(tokens:ThemeTokens):LayoutStyle {
    var style = flow();
    style.childGap = 6;
    style.padding = new Insets(10, 10, 10, 10);
    style.background = tokens.surfaceRaised;
    style.radius = haxeon.ui.CornerRadii.all(6);
    return style;
  }
}

/**
 * A small diagnostic chart of an inspection's traces. It is a component: while it is described with the same traces and theme
 * it keeps its plot model, so the chart's cached paint is reused; another inspection's traces build a new model.
 */
private struct ReportPlot implements Component implements Equatable {
  public static final Kind = new StyleType("hobbing-report-plot");

  final traces:Array<GearTrace>;
  final minimumY:Float;
  final maximumY:Float;
  final style:LayoutStyle;
  final label:String;
  final tokens:ThemeTokens;

  public function new(traces:Array<GearTrace>, minimumY:Float, maximumY:Float, style:LayoutStyle, label:String,
      tokens:ThemeTokens) {
    this.traces = traces;
    this.minimumY = minimumY;
    this.maximumY = maximumY;
    this.style = style;
    this.label = label;
    this.tokens = tokens;
  }

  public function kind():StyleType
    return Kind;

  public function equals(other:ReportPlot):Bool {
    if (label != other.label || tokens != other.tokens || minimumY != other.minimumY
      || maximumY != other.maximumY || style != other.style || traces.length != other.traces.length) {
      return false;
    }
    for (i in 0...traces.length) {
      if (traces[i] != other.traces[i]) return false;
    }
    return true;
  }

  public function body(context:BuildContext):ViewRoot {
    var model = new PlotModel();
    for (t in traces) {
      var series = new PlotSeries('tooth-${t.tooth}-flank-${t.flank}', 'Tooth ${t.tooth}, flank ${t.flank}',
        HobbingGearReport.flankColor(t.flank, tokens), 2);
      series.setPoints([for (i in 0...t.x.length) new PlotPoint(t.x[i], t.filtered[i])]);
      model.addSeries(series);
    }
    model.setRange(null, null, minimumY, maximumY);
    var plot = new PlotView(model, style, label,
      appearance: new haxeon.ui.plotting.PlotView.PlotAppearance(tokens.surfaceSunken, tokens.border,
      tokens.textSecondary, 4, 10));
    return context.build(plot);
  }
}

/** Native accessibility announces disclosure state along with its action. */
private struct ReportDisclosure implements View {
  final button:Button;
  public function new(label:String, expanded:Bool, style:LayoutStyle, onClick:() -> Void) {
    var semantics = new haxeon.ui.semantics.Semantics(haxeon.ui.semantics.Semantics.AccessibilityRole.Button,
      label: (expanded ? "Collapse " : "Expand ") + label,
      states: expanded ? haxeon.ui.semantics.Semantics.AccessibilityState.Expanded
      : haxeon.ui.semantics.Semantics.AccessibilityState.empty(),
      actions: haxeon.ui.semantics.Semantics.AccessibilityAction.Activate);
    button = new Button(label, style, onClick, null, null, null, null, expanded ? haxeon.ui.icons.IconName.ChevronDown
      : haxeon.ui.icons.IconName.ChevronRight, null, null, null, null, null, null, null, null, semantics);
  }
  public function build(context:BuildContext):ViewRoot return button.build(context);
}
