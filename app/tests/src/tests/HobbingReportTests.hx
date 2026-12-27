package tests;

import app.editor.machine.HobbingGearReport;
import app.editor.machine.HobbingReportData;
import gearkit.GearInspection;
import gearkit.GearMeasurement;
import gearkit.GearSpec;
import gearkit.GearTrace;
import gearkit.Involute;
import haxeon.ui.Canvas;
import haxeon.ui.DisplayList;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiApplication;
import haxeon.ui.host.UiApplication.UiDiagnosticsProvider;
import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;
import std.text.StringBuilder;
import tests.UiQuery.PaintMark;

@:access(gearkit.GearMeasurement) @:access(haxeon.ui.core.RenderNode) class HobbingReportTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  /** Synthetic traces exercise the UI without running or claiming a qualified cut. */
  public static function fixture():HobbingReportData {
    var data = new HobbingReportData(), spec = new GearSpec(1, 40, 10, new Involute(20 * Math.PI / 180));
    var measured = new GearMeasurement(spec, new GearInspection(spec, spec.pitchRadius()));
    for (tooth in 0...2) {
      for (flank in 0...2) {
        var x = [for (i in 0...40) i / 4.0], y = [for (i in 0...40) 5 + flank * 2 + Math.sin(i / 6.0) + tooth];
        measured.profiles.push(new GearTrace(tooth, flank, x, y, 0, 0, 9.75, 9.75));
        measured.helices.push(new GearTrace(tooth,
          flank,
          x,
          [for (i in 0...40) 12 + flank * 9 - i / 2.0 + Math.cos(i / 3.0)],
          0,
          0,
          9.75,
          9.75));
      }
    }
    measured.warnings.push("Profile source spacing does not resolve filter cutoff");
    measured.warnings.push("Face endpoints not sampled; end excess material unchecked");
    measured.warnings
      .push("Coarse app diagnostic: profile inspected from pitch to tip only; full active profile unchecked");
    measured.extrapolation.push("Outside reference diameter scope");
    data.measurement = measured;
    var telemetry = data.telemetry;
    telemetry.complete = true;
    telemetry.status = "Cycle complete";
    telemetry.seconds = 6.003;
    telemetry.syncArcsec = 0.004;
    telemetry.windows = 982;
    telemetry.poses = 421515;
    telemetry.buffered = 619;
    telemetry.stockKiB = 946;
    telemetry.cutting = 573;
    telemetry.radial = 209;
    telemetry.power = 2865;
    telemetry.hobTorque = 9.167;
    telemetry.tableTorque = 12.194;
    telemetry.materialBasis = "Assumed kc1.1=2400 N/mm², mc=0.25";
    data.telemetry = telemetry;
    return data;
  }

  static function find(root:RenderNode, label:String):Null<RenderNode> {
    var result:Null<RenderNode> = null;
    root.walk(node -> {
      if (node.semantics != null && node.semantics.label == label) result = node;
    });
    return result;
  }
  static function words(root:RenderNode):String {
    var out = new StringBuilder();
    root.walk(node -> {
      if (node.text != "") {
        out.append(node.text);
        out.append("\n");
      }
    });
    return out.toString();
  }
  static function charts(root:RenderNode):Array<RenderNode> {
    var out:Array<RenderNode> = [];
    root.walk(node -> {
      var semantics = node.semantics;
      var label = semantics?.label;
      if (label != null && label.endsWith("filtered deviations")) out.push(node);
    });
    return out;
  }
  static function activate(ui:UiContext, root:RenderNode, label:String):Void {
    var node = find(root, label);
    if (node == null) throw "Missing control " + label;
    ui.focusWidget(node.id);
    ui.key(UiEventKind.KeyDown, UiKey.Enter);
    ui.key(UiEventKind.KeyUp, UiKey.Enter);
  }

  public static function main():Int {
    if (std.process.Environment.arguments().contains("--preview")) {
      var options = new UiHostOptions {
        title = "Hobbing report preview",
        width = std.process.Environment.arguments().contains("--wide") ? 1050 : 507,
        height = 900
      };
      options.diagnostics.capture =
        new haxeon.ui.host.UiHostOptions.Capture(std.process.Environment.arguments().contains("--wide")
        ? "/tmp/hobbing-report-wide" : "/tmp/hobbing-report-narrow",
        std.process.Environment.arguments().contains("--interactive")
        ? haxeon.ui.host.UiHostOptions.CaptureTrigger.After(6.0) : null);
      UiHost.run(host -> new ReportPreview(host.fonts, fixture()), options);
      return 0;
    }
    var data = fixture();
    check(data.quality().contains("ISO class not qualified"), "incomplete measurement never claims ISO class");
    check(data.quality().contains("incomplete or worse than 11"), "ambiguous grade retains both possible meanings");
    var warnings = data.warnings();
    var sampling = warnings.get("Sampling"),
      coverage = warnings.get("Coverage"),
      assessment = warnings.get("Assessment");
    check(sampling != null && sampling.length == 1, "filter sampling warning classified");
    check(coverage != null && coverage.length == 2, "face endpoints and partial profile classified as coverage");
    check(assessment != null && assessment.length == 1, "scope warning retained");
    var csv = data.csv().split("\n");
    check(csv.length == 322, "CSV includes all 320 samples plus header and terminal newline");
    check(csv[0] == "trace,tooth,flank,position_mm,raw_um,filtered_um", "CSV labels raw and filtered units");
    check(data.csv().contains("lead,1,1,"), "CSV includes teeth beyond plot preview");
    var fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    var ui = new UiContext(null, fonts), frame = new LayoutFrame(507, 900);
    defer {
      ui.dispose();
      fonts.dispose();
    }
    var root = ui.submit(new HobbingGearReport(data), frame), text = words(root), plots = charts(root);
    check(text.contains("Estimated cutting load  573 N"), "estimated load visible without opening details");
    check(!text.contains("source spacing"), "warning bodies collapsed by default");
    check(!text.contains("effective edge width"), "load assumptions collapsed by default");
    check(!text.contains("raw "), "raw table collapsed by default");
    check(plots.length == 2, "profile and lead charts exist");
    check(plots[0].globalBounds().width > 400 && plots[0].globalBounds().height == 160,
      "chart has useful nonzero size");
    check(plots[1].globalBounds().y > plots[0].globalBounds().y + 160, "narrow charts stack");
    for (plot in plots) {
      var canvas = new Canvas();
      check(plot.paintContent(canvas), "chart records paint commands");
      var display = DisplayList.create();
      canvas.update(display);
      check(display.info().commandCount >= 5,
        "chart paints background, grid and traces: " + display.info().commandCount);
      display.dispose();
      canvas.reset();
    }
    activate(ui, root, "Expand Sampling (1)");
    root = ui.submit(new HobbingGearReport(data), frame);
    check(words(root).contains("Profile source spacing"), "keyboard expands diagnostic group");
    activate(ui, root, "Collapse Sampling (1)");
    root = ui.submit(new HobbingGearReport(data), frame);
    check(!words(root).contains("Profile source spacing"), "keyboard collapses diagnostic group");
    activate(ui, root, "Expand Raw samples");
    root = ui.submit(new HobbingGearReport(data), frame);
    check(words(root).contains("Page 1 / 7"), "raw preview is paginated");
    activate(ui, root, "Next");
    root = ui.submit(new HobbingGearReport(data), frame);
    check(words(root).contains("Page 2 / 7"), "next page changes samples");
    frame = new LayoutFrame(1050, 900);
    root = ui.submit(new HobbingGearReport(data), frame);
    root = ui.submit(new HobbingGearReport(data), frame);
    plots = charts(root);
    check(Math.abs(plots[0].globalBounds().y - plots[1].globalBounds().y) < 1, "wide charts are side by side");
    check(plots[1].globalBounds().x > plots[0].globalBounds().x + plots[0].globalBounds().width,
      "wide charts have gap");
    var oldPaint = new PaintMark(plots[0]);
    var replacement = fixture();
    root = ui.submit(new HobbingGearReport(replacement), frame);
    check(!new PaintMark(charts(root)[0]).same(oldPaint),
      "replacement inspection invalidates plot paint even with matching local revisions");
    root = ui.submit(new HobbingGearReport(replacement), frame);
    var stablePaint = new PaintMark(charts(root)[0]);
    root = ui.submit(new HobbingGearReport(replacement), frame);
    check(new PaintMark(charts(root)[0]).same(stablePaint), "unchanged inspection retains chart display lists");
    frame = new LayoutFrame(320, 500);
    root = ui.submit(new HobbingGearReport(data), frame);
    root = ui.submit(new HobbingGearReport(data), frame);
    plots = charts(root);
    check(plots[1].globalBounds().y > plots[0].globalBounds().y, "resizing back stacks charts");
    root.walk(node -> {
      if (node.hasPaintHandler()) {
        check(node.globalBounds().x + node.globalBounds().width <= 320,
          "chart fits narrow pane");
      }
    });
    var headingY = find(root, "Collapse Raw samples");
    if (headingY == null) headingY = find(root, "Expand Raw samples");
    if (headingY == null) throw "Missing raw samples toggle";
    var beforeScroll = headingY.globalBounds().y;
    ui.scroll(150, 300, 0, 500);
    root = ui.submit(new HobbingGearReport(data), frame);
    var afterScroll = find(root, "Collapse Raw samples");
    if (afterScroll == null) afterScroll = find(root, "Expand Raw samples");
    check(afterScroll != null && afterScroll.globalBounds().y < beforeScroll, "short panes scroll to details");
    var empty = new HobbingReportData();
    root = ui.submit(new HobbingGearReport(empty), frame);
    check(charts(root).length == 0 && words(root).contains("Inspection pending"),
      "running report has honest pending state");
    var emptyTelemetry = empty.telemetry;
    emptyTelemetry.complete = true;
    emptyTelemetry.inspectionFailure = "Missing tooth flank";
    empty.telemetry = emptyTelemetry;
    root = ui.submit(new HobbingGearReport(empty), frame);
    check(words(root).contains("Missing tooth flank"), "inspection failure stays visible");
    var measured = data.measurement;
    if (measured == null) throw "Missing test measurement";
    measured.overallGrade = 7;
    measured.isoClass = 7;
    check(data.quality() == "Candidate grade 7 · ISO class 7", "qualified result preserved");
    println('Hobbing report: $checks checks passed');
    return 0;
  }
}

private class ReportPreview implements UiApplication implements UiDiagnosticsProvider implements std.Disposable {
  final ui:UiContext;
  final data:HobbingReportData;
  public function new(fonts:FontCollection, data:HobbingReportData) {
    ui = new UiContext(null,
      fonts,
      std.process.Environment.arguments().contains("--dark")
      ? haxeon.ui.theme.Theme.dark() : haxeon.ui.theme.Theme.light());
    this.data = data;
  }
  public function context():UiContext return ui;
  public function submit(frame:LayoutFrame):RenderNode return ui.submit(new HobbingGearReport(data), frame);
  public function diagnosticState():std.json.JsonValue
    return std.json.JsonValue.Object(std.json.JsonObject.of([new std.json.JsonField("preview",
      std.json.JsonValue.Text("synthetic hobbing inspection"))]));
  public function dispose():Void ui.dispose();
}
