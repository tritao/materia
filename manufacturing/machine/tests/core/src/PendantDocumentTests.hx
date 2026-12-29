import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.TimelineModel;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.hmi.pendant.PendantCaseDocument;
import materia.machine.hmi.pendant.ReferencePendant;
import materia.project.SceneArtifact;
import materia.project.SceneSourceMap;

class PendantDocumentTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw message;

  static function compare(name:String, recorded:Document):Void {
    final result = recorded.result();
    final groups = Map<String, Int>();
    var unlabelled = 0;
    for (i in 0...recorded.featureCount()) {
      final f = recorded.featureAt(i);
      groups.set(f.group, (groups.exists(f.group) ? groups.get(f.group) : 0) + 1);
      if (f.label == "") unlabelled++;
    }
    final summary = [for (g in groups.keys()) g + " " + groups.get(g)];
    println(name + ": " + recorded.featureCount() + " features (" + summary.join(", ") + "), volume "
      + result.volume());
    check(result.volume() > 0, name + ": the recording makes a solid");
    check(unlabelled == 0, name + ": " + unlabelled + " features have no label");

    // Every output face belongs to exactly one step, and a step's faces come from its own group.
    final rows = TimelineModel.of(recorded);
    check(rows.length == recorded.featureCount(), name + ": one timeline row per feature");
    final faceCount = result.subshapeCount(CadKit.ShapeKind.Face);
    final seen = Map<Int, Bool>();
    var owned = 0;
    for (row in rows) {
      for (face in row.faces) {
        check(!seen.exists(face), name + ": face " + face + " is owned twice");
        seen.set(face, true);
        owned++;
      }
    }
    check(owned == faceCount, name + ": " + owned + " of " + faceCount + " faces are owned by a step");
    for (row in rows) {
      check(row.parent < 0 || row.faces.length == 0,
        name + ": '" + row.label + "' is part of another step but owns faces");
    }
    final perGroup = Map<String, Int>();
    for (row in rows) {
      var count = 0;
      if (perGroup.exists(row.group)) count = perGroup.get(row.group);
      perGroup.set(row.group, count + row.faces.length);
    }
    println("  faces by group: " + [for (g in perGroup.keys()) g + " " + perGroup.get(g)].join(", "));

    // Labels, groups and the rounded profile survive a save and load.
    final reloaded = DocumentCodec.decode(DocumentCodec.encode(recorded));
    check(reloaded.featureCount() == recorded.featureCount(), name + ": reload feature count");
    for (i in 0...recorded.featureCount()) {
      check(reloaded.featureAt(i).label == recorded.featureAt(i).label
        && reloaded.featureAt(i).group == recorded.featureAt(i).group,
        name + ": label and group survive a reload at " + i);
    }
    reloaded.recompute();
    check(Math.abs(reloaded.result().volume() - result.volume()) < 1e-3, name + ": reloaded volume");
    reloaded.close();
  }

  public static function run():Void {
    final pendantCase = ReferencePendant.pendantCase();
    for (entry in [
      {name: "shell", d: PendantCaseDocument.shell(pendantCase)},
      {name: "plate", d: PendantCaseDocument.plate(pendantCase)},
      {name: "board", d: PendantCaseDocument.board(pendantCase)}
    ]) {
      compare(entry.name, entry.d.document);
      entry.d.document.close();
    }
    sceneSources();
    println("Pendant recordings ok");
  }

  /** The scene is built from the recorded steps, so the source map's face numbers are the scene's face numbers. */
  static function sceneSources():Void {
    final pendantCase = ReferencePendant.pendantCase();
    final scene = AssemblyPreview.scene(ReferencePendant.assembly(pendantCase), "pendant");
    final documents = {
      plate: PendantCaseDocument.plate(pendantCase),
      shell: PendantCaseDocument.shell(pendantCase),
      board: PendantCaseDocument.board(pendantCase)
    };
    final decoded = SceneArtifact.decode(SceneArtifact.encode(scene));
    final expected = ["case/plate" => documents.plate, "case/shell" => documents.shell,
      "case/board" => documents.board];
    final project = decoded.project;
    if (project == null) throw "The project record survives the scene round trip";
    final sources = project.sources;
    if (sources == null) throw "The source map survives the scene round trip";
    SceneSourceMaps.validate(sources, decoded);
    final histories = project.histories;
    if (histories == null) throw "The artifact carries the recorded histories";
    // Every recorded part of the pendant carries its history; the case's three are compared with their own recordings.
    var cases = 0;
    for (history in histories) {
      final part = expected.get(history.occurrence);
      final reloaded = DocumentCodec.decode(history.document);
      if (part == null) {
        check(reloaded.featureCount() > 0, history.occurrence + ": the history has steps");
      }
      else {
        cases++;
        check(reloaded.featureCount() == part.document.featureCount(),
          history.occurrence + ": the history keeps every step");
      }
      reloaded.close();
    }
    check(cases == 3, "The plate, shell and board each carry one history, not " + cases);
    for (part in decoded.parts) {
      if (expected.exists(part.id)) {
        final faces = expected.get(part.id).document.result().subshapeCount(CadKit.ShapeKind.Face);
        check(part.faceRanges.length == faces,
          part.id + ": scene has " + part.faceRanges.length + " faces, the recording " + faces);
      }
    }
    var steps = 0;
    var withFaces = 0;
    for (feature in sources.features) {
      steps++;
      if (feature.faces.length > 0) withFaces++;
    }
    println("scene sources: " + steps + " steps, " + withFaces + " with faces");
    check(steps > 0 && withFaces > 0, "The source map lists steps with faces");
    for (d in [documents.plate, documents.shell, documents.board]) d.document.close();
  }

  public static function main():Void run();
}
