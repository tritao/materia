package materia.bim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.project.FileAccess;
import std.Exception;

/** The context strip of the site tools: building placement, survey paths, platforms and drainage. */
internal class PlanSiteToolbar {
  public static function placeControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final site = state.plan.building.terrain;
    if (site != null) {
      final pose = site.placement;
      controls.push(Keyed("pose", Text("Place building · " + pose.degrees + "°")));
      controls.push(Keyed("turn", Button("Rotate 90°", null, () -> {
        final next = pose.degrees + 90;
        state.create(materia.arch.Survey.place(state.plan, angle: next > 180 ? next - 360 : next));
      })));
      controls.push(Keyed("resetXY",
        Button("Reset position", null, () -> state.create(materia.arch.Survey.place(state.plan, 0, 0, 0)))));
    }
    controls.push(Keyed("finish", Button("Done", null, () -> state.setTool("Terrain"))));
    return controls;
  }

  public static function terrainControls(state:ArchitectureSession, session:DocumentSessionSurface,
      files:Null<SceneFileDialogs>):Array<Keyed> {
    final site = state.plan.building.terrain;
    final shape = state.addingPlatform ? null : state.activeOutline();
    final drain = state.drainEdit;
    final controlData = state.controlData;
    final report = controlData?.check;
    if (controlData != null && report != null) return surveyCheckControls(state, controlData, report);
    if (drain != null) return drainageControls(state, drain);
    if (shape != null && state.editingEdges) return platformEdgeControls(state, shape);
    if (site != null && (state.lineIndex != -2 || state.ringIndex >= 0)) return surveyPathControls(state, site, shape);
    return siteControls(state, session, files, site, shape);
  }

  static function surveyCheckControls(state:ArchitectureSession, controlData:materia.arch.SurveyImport,
      report:materia.arch.SurveyCheck):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final choices = [for (i in 0...report.samples.length) SelectOption<String>('${i}',
      report.samples[i].label + " · " + materia.arch.SurveyCheck.difference(report.samples[i].delta), '${i}')];
    choices.unshift(SelectOption<String>("-1", "All controls", "-1"));
    controls.push(Keyed("stats", Text(report.summary())));
    controls.push(Keyed("selectControl", Select<String>(choices, '${state.controlIndex}', v -> {
      final index = Int.parse(v).unwrapOr(-1);
      if (index < 0) state.showControls(controlData);
      else state.locateControl(index);
    }, PlanToolbars.selectStyle(182.0), accessibilityLabel: "Locate control")));
    controls.push(Keyed("reviewControls", Button("Review", null, () -> {
      state.showControls(null);
      state.surveyReview = controlData;
    })));
    controls.push(Keyed("clearControls", Button("Done", null, () -> state.showControls(null))));
    return controls;
  }

  static function drainageControls(state:ArchitectureSession, drain:materia.arch.DrainageEdit):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final count = drain.ids.length;
    final outlets = drain.index < 0;
    controls.push(Keyed("drainTitle",
      Text((outlets ? "Outlets" : "Channel " + (drain.index + 1)) + " · " + count)));
    if (!outlets) {
      controls.push(Keyed("drainBack",
        Button("Back", null, () -> state.previewDrainage(drain.back()), count > 0)));
    }
    controls.push(Keyed("drainClear",
      Button(outlets ? "Clear" : "Restart", null, () -> state.previewDrainage(drain.clear()), count > 0)));
    if (drain.existing) {
      controls.push(Keyed("drainRemove",
        Button("Remove", null, () -> state.applyDrainage(true))));
    }
    controls.push(Keyed("drainCancel", Button("Cancel", null, () -> state.beginSurveyPath(-2))));
    controls.push(Keyed("drainApply", Button("Apply", null, () -> state.applyDrainage(),
      outlets || count >= 2, ButtonVariant.Primary)));
    return controls;
  }

  static function platformEdgeControls(state:ArchitectureSession, shape:materia.terrain.GradeFootprint):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final pick = state.pickedEdge;
    if (pick < 0 || pick >= shape.edges.length) {
      controls.push(Keyed("pickEdge",
        Text("Click a platform or exclusion edge")));
    }
    else {
      final owner = shape.owners[pick];
      final fallback = state.activeEdge();
      controls.push(Keyed("edgeOwner", Text(owner == 0 ? "Platform" : "Exclusion " + owner)));
      controls.push(Keyed("edgeScope", Select<String>([
        SelectOption<String>("single", "This edge", "single"),
        SelectOption<String>("all", "Whole ring", "all")
      ], state.wholeRing ? "all" : "single",
        value -> state.wholeRing = value == "all", PlanToolbars.selectStyle(120.0), accessibilityLabel: "Edge scope")));
      var mixed = false;
      if (state.wholeRing) {
        for (i in 0...shape.edges.length) {
          if (shape.owners[i] == owner && shape.treatments[i] != shape.treatments[pick]) mixed = true;
        }
      }
      final modes = [
        SelectOption<String>("auto", "Default (" + fallback + ")", ""),
        SelectOption<String>("vertical", "Vertical", "vertical"),
        SelectOption<String>("batter", "Batter", "batter"),
        SelectOption<String>("retained", "Retained", "retained")
      ];
      if (mixed) modes.push(SelectOption<String>("mixed", "Mixed", "mixed", false));
      controls.push(Keyed("edgeMode", Select<String>(modes, mixed ? "mixed" : shape.treatments[pick],
        value -> {
          state.create(materia.arch.Survey.setPlatformEdge(state.plan, pick, value, state.wholeRing, state.platformId));
        },
          PlanToolbars.selectStyle(183.0), accessibilityLabel: "Edge treatment")));
    }
    controls.push(Keyed("finishEdges", Button("Done", null, () -> state.beginSurveyPath(-2))));
    return controls;
  }

  /** Tracing a boundary, breakline, property line, platform or exclusion. */
  static function surveyPathControls(state:ArchitectureSession, site:materia.terrain.Terrain,
      shape:Null<materia.terrain.GradeFootprint>):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final ring = state.ringIndex;
    final index = state.lineIndex;
    final count = ring >= 0 ? state.ringDraft.length : state.lineDraft.length;
    final name = if (state.editingExclusion) "Survey hole " + (index + 1) else if (state.editingParcel) "Property line"
      else if (ring == 0) "Platform" else if (ring > 0) "Exclusion "
      + ring else if (index == -1) "Boundary" else "Breakline " + (index + 1);
    if (state.addingPlatform) {
      controls.push(Keyed("padName",
        TextField(state.platformName, value -> state.platformName = value,
        PlanToolbars.selectStyle(128.0), "Platform name", placeholder: "Name")));
      controls.push(Keyed("padZLabel", Text("Z (mm)")));
      controls.push(Keyed("padZ",
        TextField(state.platformLevel, value -> state.platformLevel = value,
        PlanToolbars.selectStyle(80.0), "Southwest grade in mm", placeholder: "Z")));
    } else {
      controls.push(Keyed("trace", Text(name + " · " + count + " points")));
    }
    // Keep the plan at the same height when placing the first property corner.
    if (state.editingParcel || state.editingExclusion || count > 0) {
      controls.push(Keyed("back", Button("Back", null, () -> {
        if (ring >= 0) state.ringDraft = state.ringDraft.slice(0, count - 1);
        else state.lineDraft = state.lineDraft.slice(0, count - 1);
        state.reportPreviewError("");
      }, count > 0)));
      controls.push(Keyed("restart", Button("Restart", null, () -> {
        state.ringDraft = [];
        state.lineDraft = [];
        state.reportPreviewError("");
      }, count > 0)));
    }
    if (state.editingParcel && site.boundary.length > 0) {
      controls.push(Keyed("copySurvey", Button("Use survey outline", null, () -> {
        state.ringDraft = materia.arch.Survey.propertyOutline(site);
        state.reportPreviewError("");
      })));
    }
    if (if (state.editingExclusion) index < site.exclusions.length else if (state.editingParcel) site.parcel != null
    else !(ring == 0 && state.platformId != "") && (if (ring >= 0) shape != null && ring < shape.rings.length && (ring
      > 0 || shape.rings.length == 1) else if (index == -1) site.boundary.length > 0 else index
      < site.breaklines.length)) {
      controls.push(Keyed("removePath", Button((ring == 0
        && !state.editingParcel) ? "Rectangle" : "Remove", null, () -> state.saveSurveyPath(true))));
    }
    controls.push(Keyed("cancelPath", Button("Cancel", null, () -> state.beginSurveyPath(-2))));
    controls.push(Keyed("applyPath", Button("Apply", null, () -> state.saveSurveyPath(),
      count >= (state.editingExclusion || index < 0 ? 3 : 2), ButtonVariant.Primary)));
    return controls;
  }

  static function siteControls(state:ArchitectureSession, session:DocumentSessionSurface, files:Null<SceneFileDialogs>,
      site:Null<materia.terrain.Terrain>, shape:Null<materia.terrain.GradeFootprint>):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (site == null) {
      controls.push(Keyed("flat", Button("New flat site", null, () -> {
        if (state.create(materia.arch.Survey.flat(state.plan))) state.fit();
      })));
    }
    function chooseSurvey(checkOnly:Bool):Void {
      if (files == null) return;
      final before = state.plan;
      files?.chooseImport(checkOnly ? "Control points · CSV, TXT or XYZ" : "Survey · CSV, TXT, XYZ, DXF or LandXML",
        (path, error) -> {
          if (error != null) {
            state.reportPreviewError(error);
            return;
          }
          if (path == null) return;
          if (session.documentOwner != state || state.plan != before || state.tool != "Terrain") {
            state.reportPreviewError("Project changed. Choose the survey again.");
            return;
          }
          try {
            switch materia.arch.SurveyImport.read(before, FileAccess.readText(path), path, checkOnly) {
              case Err(problem): state.reportPreviewError(problem);
              case Ok(imported):
                imported.refresh();
                state.surveyReview = imported;
            }
          } catch (e:Exception) state.reportPreviewError("Survey import failed: " + '${e}');
        });
    }
    if (files != null) {
      controls.push(Keyed("import",
        Button(if (site == null) "Import survey" else if (state.plan.binding.value.terrain[0].importDXF.length > 0
        || state.plan.binding.value.terrain[0].importLandXML.length > 0) "Reimport survey" else "Replace survey", null,
        () -> chooseSurvey(false))));
    }
    if (files != null && site != null)
      controls.push(Keyed("controls", Button("Check controls", null, () -> chooseSurvey(true))));
    if (site != null) {
      if (state.drainageIssue >= 0 && state.plan.building.drainageIssues[state.drainageIssue].volumes.length > 0) {
        controls.push(Keyed("channelSection",
          Button("Show section", null, state.showChannelSection)));
      }
      final picked = site.points.find(p -> p.id == state.surveyPoint);
      final settings = state.plan.binding.value.terrain[0];
      final targets = [SelectOption<String>("", "Site", "")];
      if (settings.gradeSite && settings.boundedGrade) {
        for (pad in settings.platform) {
          final id = pad.header.id ?? "";
          targets.push(SelectOption<String>(id, pad.header.labels[0], id));
        }
      }
      for (point in site.points) targets.push(SelectOption<String>(point.id, point.label, point.id));
      controls.push(Keyed("surveyTarget", Select<String>(targets,
        picked == null ? state.platformId : picked.id, id -> {
          state.platformId = settings.platform.exists(p -> p.header.id == id) ? id : "";
          state.surveyPoint = state.platformId == "" ? id : "";
        }, PlanToolbars.selectStyle(132.0), accessibilityLabel: "Site, platform or survey point")));
      controls.push(Keyed("placeBuilding", Button("Place building", null, () -> {
        state.showFloor(0);
        state.setTool("Place");
        state.fit();
      })));
      final paths = [
        SelectOption<String>("points", "Survey lines", "points"),
        SelectOption<String>("parcel", site.parcel == null ? "Draw property" : "Edit property", "parcel"),
        SelectOption<String>("-1", site.boundary.length == 0 ? "Set survey limit" : "Edit survey limit", "-1"),
        SelectOption<String>("new", "Add breakline", "new"),
        SelectOption<String>("hole", "Add survey hole", "hole" + site.exclusions.length)
      ];
      for (i in 0...site.exclusions.length)
        paths.push(SelectOption<String>("hole" + i, "Edit survey hole " + (i + 1), "hole" + i));
      if (settings.showRunoff) {
        final channels = materia.arch.DrainageEdit.channels(state.plan);
        paths.push(SelectOption<String>("outlets", "Pick outlets", "outlets"));
        paths.push(SelectOption<String>("channel", "Draw channel", "channel" + channels.length));
        for (i in 0...channels.length)
          paths.push(SelectOption<String>("channel" + i, "Edit channel " + (i + 1), "channel" + i));
      }
      for (i in 0...site.breaklines.length) {
        paths.push(SelectOption<String>('${i}', "Edit breakline " + (i + 1),
          '${i}'));
      }
      if (settings.gradeSite && settings.boundedGrade) {
        paths.push(SelectOption<String>("platform", "Add platform", "platform"));
        paths.push(SelectOption<String>("r0", shape == null ? "Draw platform" : "Edit platform", "r0"));
        if (shape != null) {
          paths.push(SelectOption<String>("edges", "Edge treatments", "edges"));
          paths.push(SelectOption<String>("add", "Add exclusion", "r" + shape.rings.length));
          for (i in 1...shape.rings.length) {
            paths.push(SelectOption<String>("r" + i, "Edit exclusion " + i,
              "r" + i));
          }
        }
      }
      controls.push(Keyed("paths", Select<String>(paths, "points", value -> {
        if (value == "outlets") state.beginDrainage(-1);
        else if (value.startsWith("channel")) state.beginDrainage(Int.parse(value.removePrefix("channel")).unwrapOr(0));
        else if (value.startsWith("hole")) {
          state.beginSurveyPath(Int.parse(value.removePrefix("hole")).unwrapOr(0),
            true);
        }
        else if (value == "parcel") state.beginParcel();
        else if (value == "platform") state.beginPlatform();
        else if (value == "edges") {
          state.beginSurveyPath(-2);
          state.editingEdges = true;
        } else if (value.startsWith("r")) state.beginRing(Int.parse(value.removePrefix("r")).unwrapOr(0));
        else state.beginSurveyPath(value == "new" ? site.breaklines.length : (Int.parse(value).unwrapOr(-2)));
      }, PlanToolbars.selectStyle(147.0), accessibilityLabel: "Edit survey lines")));
      if (state.platformId != "") {
        controls.push(Keyed("deletePad",
          Button("Remove platform", null, () -> {
            state.create(materia.arch.Survey.remove(state.plan, state.platformId));
          })));
      }
      else if (picked != null) {
        controls.push(Keyed("deletePoint",
          Button("Remove point", null, () -> {
            if (state.create(materia.arch.Survey.remove(state.plan, picked.id))) state.surveyPoint = "";
          })));
      }
      else {
        controls.push(Keyed("deleteSite", Button("Remove site", null, () -> {
          if (state.create(materia.arch.Survey.remove(state.plan, site.id))) state.fit();
        })));
      }
    }
    controls.push(PlanToolbars.finish(state));
    return controls;
  }
}
