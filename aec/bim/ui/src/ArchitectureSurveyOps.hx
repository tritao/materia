package materia.bim.ui;

/** Internal terrain, survey, platform, parcel, and drainage editing helpers for `ArchitectureSession`. */
class ArchitectureSurveyOps {
  public static function showControls(session:ArchitectureSession, data:Null<materia.arch.SurveyImport>):Void {
    if (data != null && (data.before != session.plan || data.check == null)) return;
    session.beginSurveyPath(-2);
    session.surveyReview = null;
    session.controlData = data;
    session.controlIndex = -1;
    session.showFloor(0);
    session.fit();
  }

  public static function locateControl(session:ArchitectureSession, index:Int):Void {
    final report = session.controlData?.check;
    if (report == null || index < 0 || index >= report.samples.length) return;
    session.controlIndex = index;
    final p = report.samples[index];
    session.camera.locate(p.x, p.y);
  }

  public static function beginPlatform(session:ArchitectureSession):Void {
    session.beginSurveyPath(-2);
    final site = session.plan.binding.value.terrain[0];
    session.platformName = "Platform " + (site.platform.length + 2);
    session.platformLevel = '${site.gradeLevel.amount}';
    session.addingPlatform = true;
    session.ringIndex = 0;
  }

  public static function beginParcel(session:ArchitectureSession):Void {
    session.beginSurveyPath(-2);
    session.editingParcel = true;
    session.ringIndex = 0;
    final plot = session.plan.building.terrain?.parcel;
    if (plot != null) session.ringDraft = plot.boundary.rings[0].copy();
  }

  public static function beginRing(session:ArchitectureSession, index:Int):Void {
    session.beginSurveyPath(-2);
    final shape = session.activeOutline();
    session.ringIndex = index;
    if (shape != null && index < shape.rings.length) session.ringDraft = shape.rings[index].copy();
  }

  public static function beginDrainage(session:ArchitectureSession, index:Int):Void {
    if (session.draft != session.accepted) {
      session.setStatus("Resolve or revert the text in Code first.");
      return;
    }
    session.beginSurveyPath(-2);
    session.platformId = "";
    session.showFloor(0);
    session.previewDrainage(materia.arch.DrainageEdit.begin(session.plan, index));
  }

  public static function beginSurveyPath(session:ArchitectureSession, index:Int, exclusion:Bool = false):Void {
    session.setDrainEdit(null);
    if (session.drainageIssue >= 0) session.fit();
    final site = session.plan.building.terrain;
    session.addingPlatform = false;
    session.editingEdges = false;
    session.pickedEdge = -1;
    session.wholeRing = false;
    session.ringIndex = -1;
    session.ringDraft = [];
    session.editingParcel = false;
    session.editingExclusion = exclusion;
    session.lineIndex = index;
    session.lineDraft = if (site == null) [] else if (index == -1) site.boundary.copy() else if (exclusion)
      (if (index >= 0 && index < site.exclusions.length) site.exclusions[index].copy() else [])
      else if (index >= 0 && index < site.breaklines.length) site.breaklines[index].copy() else [];
    session.surveyPoint = "";
    session.setStatus("");
  }

  public static function applyDrainage(session:ArchitectureSession, remove:Bool = false):Void {
    final edit = session.drainEdit;
    if (edit == null || edit.base != session.plan) return;
    if (remove) {
      switch edit.clear() {
        case Err(problem): session.setStatus(problem);
        case Ok(empty): session.create(Ok(empty.preview));
      }
    } else if (edit.index >= 0 && edit.ids.length < 2) session.setStatus("Choose at least two channel points");
    else if (edit.preview.binding.document.source == session.accepted) session.beginSurveyPath(-2);
    else session.create(Ok(edit.preview));
  }

  public static function saveSurveyPath(session:ArchitectureSession, remove:Bool = false):Void {
    final plan = session.plan;
    final site = plan.building.terrain;
    if (session.ringIndex >= 0) {
      if (!remove && session.ringDraft.length < 3) session.setStatus("Choose at least three corners");
      else if (session.editingParcel)
        session.create(materia.arch.Survey.setParcel(plan, remove ? [] : session.ringDraft));
      else if (session.addingPlatform) {
        final z = (switch Int.parse(session.platformLevel.trim()) {
          case Ok(n): n;
          case Err(_): null;
        });
        if (z == null || '${z}' != session.platformLevel.trim())
          session.setStatus("Use a whole number of millimetres for grade Z");
        else if (session.create(materia.arch.Survey.addPlatform(plan, session.platformName, z, session.ringDraft))) {
          final pads = session.plan.binding.value.terrain[0].platform;
          session.platformId = pads[pads.length - 1].header.id ?? "";
        }
      } else {
        session.create(materia.arch.Survey.setPlatformRing(plan, session.ringIndex, remove ? [] : session.ringDraft,
          session.platformId));
      }
      return;
    }
    if (site == null || session.lineIndex < -1) return;
    if (!remove && session.lineDraft.length < (session.editingExclusion || session.lineIndex == -1 ? 3 : 2)) {
      session.setStatus(if (session.editingExclusion) "Choose at least three exclusion points"
        else if (session.lineIndex == -1) "Choose at least three boundary points"
        else "Choose at least two breakline points");
      return;
    }
    session.create(materia.arch.Survey.setPath(plan, session.lineIndex,
      remove ? [] : [for (i in session.lineDraft) site.points[i].id], session.editingExclusion));
  }
}
