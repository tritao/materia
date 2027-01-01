package materia.bim.ui;

import app.core.ui.StudioPanel;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.text.Text;

/**
 * The review of a survey file before it is imported or checked: how its columns, layers and units are read, where it
 * sits on the project grid, and the terrain or control differences that result. It takes the place of the plan while
 * `ArchitectureSession.surveyReview` is set.
 */
class SurveyReviewPanel {
  public static function build(state:ArchitectureSession, data:materia.arch.SurveyImport, tokens:ThemeTokens,
      style:LayoutStyle):View {
    final rows:Array<Keyed> = [];
    function row(key:String, cells:Array<Keyed>):Void {
      rows.push(Keyed(key, Row(cells, PlanToolbars.contextBarStyle(tokens))));
    }
    function label(id:String, text:String):Keyed return Keyed(id,
      Text(text, null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0))));
    function menu(id:String, title:String, options:Array<String>, names:Array<String>, value:String, width:Float,
        change:(String) -> Void):Keyed {
      final choices = [for (i in 0...options.length) SelectOption<String>(options[i], names[i], options[i])];
      return Keyed(id, Select<String>(choices, value, v -> {
        change(v);
        data.refresh();
      }, PlanToolbars.selectStyle(width), accessibilityLabel: title));
    }
    final fresh = data.before.building.terrain == null;
    final stale = state.plan != data.before;
    final actions = [
      Keyed("title", Text(data.controlsOnly ? "Check controls" : "Review survey")),
      Keyed("gap", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1))),
      Keyed("cancel", Button("Cancel", null, () -> state.surveyReview = null))
    ];
    final report = data.check;
    if (!stale && report != null) {
      actions.push(Keyed("show",
        Button("Show in plan", null, () -> state.showControls(data), null, ButtonVariant.Primary)));
    }
    final candidate = data.candidate;
    if (!stale && candidate != null) {
      actions.push(Keyed("apply",
        Button(fresh ? "Import" : "Replace survey", null, () -> {
          if (state.plan != data.before || data.candidate != candidate) return;
          if (state.create(Ok(candidate))) {
            state.surveyReview = null;
            state.surveyPoint = "";
            state.fit();
          } else {
            data.error = state.message;
          }
        }, null, ButtonVariant.Primary)));
    }
    final header = Row(actions, PlanToolbars.contextBarStyle(tokens));
    if (stale || data.error != "") {
      rows.push(Keyed("problem",
        Text(stale ? "Project changed. Cancel and reopen the survey." : data.error,
        null, tokens.danger, TextStyleOverride.paragraph(TextWrap.Word))));
    }
    for (i in 0...data.warnings.length) {
      rows.push(Keyed("warning" + i,
        Text(data.warnings[i], null, tokens.danger, TextStyleOverride.paragraph(TextWrap.Word))));
    }
    rows.push(Keyed("divider", PlanToolbars.dividerH(tokens)));
    final settings = [
      label("format", data.format + " · " + data.rows.length + " points"),
      label("unit", "Units"),
      menu("units", "Source units", ["m", "mm", "cm", "ft"], ["Metres", "Millimetres", "Centimetres", "Feet"],
        data.units, 128, v -> data.units = v)
    ];
    if (data.controlsOnly) settings.push(label("mode", "Read only"));
    else if (data.faces.length == 0) {
      settings.push(menu("duplicates", "Duplicate IDs or positions", ["stop", "skip"],
        ["Reject duplicates", "Keep first"], data.skipDuplicates ? "skip" : "stop", 162,
        v -> data.skipDuplicates = v == "skip"));
    }
    else {
      settings.push(label("faces", (data.faces.length / 3).toInt() + " supplied triangles"));
    }
    row("settings", settings);
    if (data.surfaces.length > 0) {
      final names = [for (s in data.surfaces) s.name == "" ? "Unnamed surface" : s.name];
      final keys = [for (i in 0...names.length) '${i}'];
      final selected = data.surface;
      var index = -1;
      if (selected != null) {
        for (i in 0...data.surfaces.length) {
          if (data.surfaces[i].name == selected.name) index = i;
        }
      }
      if (index < 0) {
        names.unshift("Choose surface");
        keys.unshift("-1");
      }
      row("surface", [label("file", data.file), menu("surface", "LandXML surface", keys, names, '${index}', 205, v -> {
        final i = Int.parse(v).unwrapOr(-1);
        if (i >= 0) data.chooseSurface(data.surfaces[i].name);
      })]);
      for (i in 0...data.surfaces.length) {
        final s = data.surfaces[i];
        rows.push(Keyed("surface" + i, StudioPanel.card([
          label("name", (i == index ? "✓ " : "") + (s.name == "" ? "Unnamed surface" : s.name)),
          label("count", s.count + " points"),
          label("range", "Z " + s.range + " " + data.units)
        ], childGap: 2.0, selected: i == index)));
      }
    }
    final drawing = data.drawing;
    if (drawing != null) {
      row("source", [label("file", drawing.file), label("note", "Layer mappings are saved in HXON")]);
      for (i in 0...drawing.layers.length) {
        final item = drawing.layers[i];
        final counts = item.points + " points · " + item.lines + " lines";
        row("layer" + i, [menu("role", item.name, materia.arch.DxfSurvey.roles.copy(),
          ["Ignore", "Points", "Boundary", "Breaklines", "Contours"], item.role, 136, v -> {
            item.role = v;
            data.anchor = "";
            data.axis = "";
          }), label("name", item.name), label("count", counts)]);
      }
    }
    if (data.format == "Table") {
      final fields = ["Point ID", "Easting", "Northing", "Elevation", "Code"];
      final controls:Array<Keyed> = [];
      for (i in 0...5) {
        final optional = i == 0 || i == 4;
        final ids = [for (j in 0...data.columns.length) '${j}'];
        final names = data.columns.copy();
        if (optional) {
          ids.unshift("-1");
          names.unshift(i == 0 ? "Row ID" : "None");
        }
        final pick = menu("column", fields[i], ids, names, '${data.mapping[i]}', 112, v -> {
          data.mapping[i] = Int.parse(v).unwrapOr(-1);
          data.anchor = "";
          data.axis = "";
        });
        controls.push(Keyed("field" + i, Column([label("title", fields[i]), pick])));
      }
      row("mapping", controls);
      if (!data.controlsOnly && data.mapping[0] < 0) {
        row("warning",
          [label("ids", "Row IDs depend on file order. Use a stable ID column for replacement.")]);
      }
    }
    final placement:Array<Keyed> = [];
    if (fresh) {
      final names = [for (i in 0...data.rows.length) data.mapping[0] < 0
        ? "P" + (i + 1) : data.rows[i][data.mapping[0]]];
      placement.push(label("origin", "Local zero"));
      placement.push(menu("anchor", "Point at project origin", [""].concat(names), ["Auto centre"].concat(names),
        data.anchor, 140, v -> {
          data.anchor = v;
          data.axis = "";
        }));
      if (data.anchor != "") {
        final others = [for (name in names) if (name != data.anchor) name];
        placement.push(label("direction", "Local X"));
        placement.push(menu("axis", "Point along local X", [""].concat(others), ["Grid east"].concat(others), data.axis,
          120, v -> data.axis = v));
      }
      placement.push(label("system", "Grid"));
      placement.push(menu("crs", "Coordinate system", ["", "EPSG:3763"], ["Local grid", "Portugal TM06 · 3763"],
        data.crs, 194, v -> data.crs = v));
    } else {
      placement.push(label("frame",
        "Keep project origin and datum · " + (data.crs == "" ? "Local grid" : data.crs)));
    }
    row("placement", placement);
    row("note", [label("note", "Coordinates must already use this grid. No reprojection is applied.")]);
    final site = candidate?.building?.terrain;
    if (report != null) {
      row("summary", [Keyed("stats", Text(report.summary()))]);
      row("sign", [label("text", "Δ = existing terrain − control · Uncovered points excluded")]);
      final checks:Array<Keyed> = [];
      for (i in 0...report.samples.length) {
        final point = report.samples[i];
        final z = point.surface;
        checks.push(Keyed("check" + i, Row([
          label("name", point.label),
          label("measured", "Control " + point.measured / 1000 + " m"),
          label("surface", z == null ? "—" : "Terrain " + Math.fround(z * 10) / 10000 + " m"),
          Keyed("delta", Text(materia.arch.SurveyCheck.difference(point.delta), null,
            i == report.worst && (report.maximum ?? 0) > 0 ? tokens.danger : tokens.textPrimary))
        ], PlanToolbars.contextBarStyle(tokens))));
      }
      rows.push(Keyed("checks", StudioPanel.card(checks)));
    } else if (site != null) {
      row("summary", [Keyed("changes", Text(data.status))]);
      row("frame", [
        Keyed("east", ArchKitPanel.metricCard("Origin east", site.frame.easting / 1000 + " m", tokens)),
        Keyed("north", ArchKitPanel.metricCard("Origin north", site.frame.northing / 1000 + " m", tokens)),
        Keyed("datum", ArchKitPanel.metricCard("Building datum", site.frame.datum / 1000 + " m", tokens))
      ]);
      final samples:Array<Keyed> = [];
      function sample(key:String, values:Array<String>, heading:Bool):Void {
        final cells:Array<Keyed> = [];
        for (i in 0...values.length) {
          final cell = LayoutStyle();
          cell.width = LayoutAxis.grow();
          cells.push(Keyed("col" + i, Text(values[i], cell, heading ? tokens.textSecondary : tokens.textPrimary,
            TextStyleOverride.text(haxeon.ui.Length.px(heading ? 12.0 : 13.0)))));
        }
        samples.push(Keyed(key, Row(cells, PlanToolbars.contextBarStyle(tokens))));
      }
      sample("sample", ["Point ID", "East (m)", "North (m)", "Elevation (m)", "Code"], true);
      for (i in 0...site.points.length.min(4)) {
        final p = site.points[i];
        sample("point" + i, [
          p.label,
          '${p.easting/1000}',
          '${p.northing/1000}',
          '${p.elevation/1000}',
          candidate == null ? "" : candidate.binding.value.terrain[0].surveyPoint[i].code
        ], false);
      }
      rows.push(Keyed("samples", StudioPanel.card(samples)));
    } else {
      for (i in 0...data.rows.length.min(3)) row("raw" + i, [label("raw", data.rows[i].join("   "))]);
    }
    final viewport = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return Column([
      Keyed("actions", header),
      Keyed("review",
        haxeon.ui.widgets.scroll.ScrollView(Column(rows), viewport))
    ], style);
  }
}
