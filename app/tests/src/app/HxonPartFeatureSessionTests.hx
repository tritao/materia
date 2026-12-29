package app;

import app.HxonDocumentSessionTests.check;
import app.HxonDocumentSessionTests.drawProfile;
import app.HxonDocumentSessionTests.near;
import app.HxonDocumentSessionTests.pickTool;
import app.HxonDocumentSessionTests.publishSketch;
import app.HxonDocumentSessionTests.sketchClick;
import app.project.ProjectDocumentSession;
import materia.cad.ui.CadRenderContributor;
import materia.cad.ui.HxonDocumentSession;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.PartHoleDraft;
import materia.cad.ui.PartSolidDraft;
import materia.cad.ui.SceneCadAdapter;
import std.expression.Units;
import std.fs.Files;

/** Parametric part feature, timeline, reference repair, and projection tests for `materia.cad.ui.HxonDocumentSession`. */
class HxonPartFeatureSessionTests {
  public static function pickProjectedEdge(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    final source = part.current.source;
    check(part.beginSketch() && !SceneCadAdapter.of(scene).sketchSupportsTool("project-edge"),
      "no upstream solid for outline");
    part.cancelSketch();
    check(part.selectSketch("a2"), "choose downstream sketch");
    function pick(x:Float, y:Float):Void {
      pickTool(part, "project-edge");
      final tool = SceneCadAdapter.of(scene).sketchProjectionTool() ?? throw Exception("Missing projection tool");
      tool.pick(x, y,
        v -> app.core.ui.PerspectiveCamera.PerspectiveScreenPoint((v.x + v.z * 0.5) * 10000, v.y * 10000, 1 - v.z));
      sketchClick(part, x / 10, y / 10, 0.1);
    }
    pick(-800, 0);
    check(SceneCadAdapter.of(scene).sketchToolName() == "project-edge" && !SceneCadAdapter.of(scene).sketchUndo(),
      "miss leaves picker active");
    pick(-570, 200);
    check(SceneCadAdapter.of(scene).sketchToolName() == "project-edge" && !SceneCadAdapter.of(scene).sketchUndo(),
      "perpendicular edge leaves draft intact");
    pick(-540, 0);
    check(SceneCadAdapter.of(scene).sketchToolName() == "select" && part.current.source == source,
      "project into draft only");
    near(SceneCadAdapter.of(scene).sketchDraftSolution()?.x("e0.a") ?? 0, -60, "projected X");
    check(SceneCadAdapter.of(scene).sketchUndo() && !part.applySketch().unwrap() && part.current.source == source,
      "undo leaves no selector");
    pick(-540, 0);
    check(SceneCadAdapter.of(scene).sketchUndo() && SceneCadAdapter.of(scene).sketchRedo(), "restore draft projection");
    pick(-540, 0);
    check(SceneCadAdapter.of(scene).sketchToolName() == "project-edge", "reject duplicate projection");
    publishSketch(part);
    final after = part.current.source;
    check(after.split("projectEdge #").length == 2 && after.contains('source = "b1" edge_geometry = "line"')
      && after.contains('edge_name = "E(') && !after.contains("ext.") && !after.contains("point #e0."),
      "write only a selector");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == after,
      "project edge is a single document edit");
    check(part.focusStep(2) && part.beginReferenceRepair("e0"), "choose projected edge " + part.sketchMessage);
    final replacement = part.featureDraft?.replacement ?? throw Exception("Missing edge replacement");
    replacement.index = 3;
    check(part.previewFeature() && part.applyFeature().unwrap(), "replace projected edge " + part.sketchMessage);
    check(part.current.source != after && session.document.undo() && part.current.source == after,
      "undo projected edge replacement");
    check(part.edit("41", "length", Units.lengthMm(70), part.revision).unwrap(), "resize with picked projection");
    check(part.selectSketch("a2") && part.beginSketch(), "reopen picked projection");
    near(SceneCadAdapter.of(scene).sketchDraftSolution()?.x("e0.a") ?? 0, -70, "picked edge follows body");
    part.cancelSketch();
  }

  @:access(app.scene.EditorScene)
  public static function timelineFaces(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    final source = part.current.source;
    final original = scene.records()[0].meshSnapshot;
    check(scene.selectAtRay(-0.02, 0, 1, 0, 0, -1) == part.objectId && part.focusedStep?.id == "b1",
      "top face selects original body");
    final top = scene.pickedFace ?? throw Exception("Missing top pick");
    check(top.name != null && SceneCadAdapter.of(scene).canCreateFaceSketch()
      && part.highlightedFaces.contains(top.index),
      "retain exact named face as sketch target");
    scene.prepareFrame();
    check(CadRenderContributor.of(scene.renderContributors).sourceFaces.active.length == part.highlightedFaces.length
      && scene.items().length == 1,
      "display overlays belong to the same part");
    check(part.focusStep(4) && scene.pickedFace == null && !SceneCadAdapter.of(scene).canCreateFaceSketch(),
      "timeline focus invalidates stale face picks");
    final cut = part.highlightedFaces;
    check(cut.length > 0 && !cut.contains(top.index), "cut owns its wall only");
    check(part.focusStep(-1) && scene.selectedId == "scene" && part.highlightedFaces.length == 0,
      "deselect feature without leaving a whole-part tint");
    check(part.focusStep(4) && scene.selectTreeKey(part.objectId) && part.focusedStep == null
      && scene.selectedId == part.objectId, "hierarchy selects the whole object explicitly");
    check(part.focusStep(3) && part.highlightedFaces.join(",") == cut.join(","), "cutter shows its contribution");
    scene.prepareFrame();
    check(scene.selectAtRay(-0.046, 0, 0.006, 1, 0, 0) == part.objectId && part.focusedStep?.id == "b3",
      "a drilled wall selects its consuming cut");
    scene.selectAtRay(1, 1, 1, 0, 0, -1);
    scene.prepareFrame();
    check(part.focusedStep == null && CadRenderContributor.of(scene.renderContributors).sourceFaces.active.length == 0,
      "empty viewport clears timeline and highlight");
    check(part.showStep(3) && part.highlightedFaces.length > 0, "rolled-back tool owns its own faces");
    scene.selectAtRay(-0.046, 0, 1, 0, 0, -1);
    check(part.focusedStep?.id == "b2" && part.showStep(4) && scene.selectedId == "scene",
      "rollback excludes future owners");
    check(part.focusStep(1) && part.highlightedFaces.contains(top.index) && scene.records()[0].meshSnapshot == original
      && part.current.source == source && !session.document.canUndo && !session.isDirty(),
      "selection only changes presentation");
    check(part.beginFeature(1) && part.highlightedFaces.length == 0, "trial mesh ignores committed face indices");
    part.cancelFeature();
    check(part.highlightedFaces.contains(top.index), "cancel restores highlight");
  }

  public static function holeFeatures():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("hole-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source =
      'part "Plate" #aa { output = "b1"
      // offset mesh
      block "Base" #b1 { x = 40mm y = 30mm z = 10mm align = ["min", "min", "min"] }
    }';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    function set(hole:PartHoleDraft, key:String, value:String):Void {
      final field = hole.fields.find(f -> f.key == key) ?? throw Exception("Missing " + key);
      field.text = value;
    }
    for (style in ["plain", "blind", "counterbore", "countersink"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final scene = session.scene;
      final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
      final initial = scene.records()[0].meshSnapshot;
      check(!part.beginHole() && scene.selectAtRay(0.026, 0.012, 1, 0, 0, -1) == part.objectId && part.beginHole(),
        "pick a point on the top face " + part.sketchMessage);
      final draft = part.featureDraft ?? throw Exception("Missing trial");
      final hole = draft.hole ?? throw Exception("Missing hole");
      check(draft.validSource != null && !session.document.canUndo && part.current.source == source,
        "unpublished through preview " + part.sketchMessage);
      final valid = scene.records()[0].meshSnapshot;
      set(hole, "x", "100");
      check(!part.previewFeature() && part.applyFeature().isErr() && scene.records()[0].meshSnapshot == valid,
        "a hole missing the stock retains the last valid preview");
      part.cancelFeature();
      check(!session.isDirty() && scene.records()[0].meshSnapshot == initial, "cancel hole");
      scene.selectAtRay(0.026, 0.012, 1, 0, 0, -1);
      check(part.beginHole(), "restart hole");
      final next = part.featureDraft ?? throw Exception("Missing new trial");
      final input = next.hole ?? throw Exception("Missing hole parameters");
      input.style = style == "blind" ? "plain" : style;
      if (style == "blind") input.mode = "blind";
      set(input, "diameter", "0.4 cm");
      set(input, "recess_diameter", "8");
      next.queue(0);
      check(part.applyFeature().unwrap() && part.focusedStep?.kind == "hole" && part.highlightedFaces.length > 0,
        "apply " + style + " and select the authored hole");
      final model = part.current.partDocument ?? throw Exception("Missing part model");
      final tool = model.holeByBlockId("b2") ?? throw Exception("Missing tool");
      near(tool.x.value, 6, "face X", 0.001);
      near(tool.y.value, -3, "face Y", 0.001);
      final removed = switch style {
        case "blind": 20.0;
        case "counterbore": 64.0;
        case "countersink": 32.0 + 56.0 / 3;
        default: 40.0;
      };
      final expected = 12000 - Math.PI * removed;
      near(model.result().volume(), expected, "volume " + style);
      check(part.current.source.contains("// offset mesh") && session.document.undo() && !session.document.canUndo
        && part.current.source == source && session.document.redo(), "one undo restores source");
      session.save();
      session.open(path);
      final reopened = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened part");
      final saved = reopened.current.partDocument ?? throw Exception("Missing saved model");
      near(saved.result().volume(), expected, "reopen " + style);
      check(reopened.beginFeature(1), "edit " + style);
      final edit = reopened.featureDraft?.hole ?? throw Exception("Missing reopened input");
      set(edit, "diameter", "3 mm");
      check(reopened.previewFeature() && reopened.applyFeature().unwrap(),
        "resize " + style + " " + reopened.sketchMessage);
      final updated = reopened.current.partDocument ?? throw Exception("Missing edited model");
      check(updated.result().volume() > expected, "smaller bore removes less material");
      if (style == "plain") {
        check(reopened.edit("b2", "x", Units.lengthMm(100), reopened.revision).isErr(),
          "inspector rejects missed bore");
        check(reopened.edit("b1", "x", Units.lengthMm(50), reopened.revision).unwrap(), "resize supporting plate");
        final resized = reopened.current.partDocument ?? throw Exception("Missing resized plate");
        near(resized.result().volume(), 15000 - 22.5 * Math.PI, "width edit retains bore diameter");
        session.scene.selectAtRay(0.031, 0.012, 1, 0, 0, -1);
        check(session.scene.pickedFace == null, "through hole follows the changed face centre");
        session.scene.selectAtRay(0.026, 0.012, 1, 0, 0, -1);
        check(session.scene.pickedFace != null, "previous location is solid again");
      }
    }
    final driven = source.replace('output = "b1"', 'output = "b2"').replace('// offset mesh',
      'param "Bore" #f1 { value = 4mm }').replace('    }',
      '    hole "Drill" #b2 { target = "b1" diameter = param.bore.value }
    }');
    Files.writeText(path, driven).unwrap();
    session.open(path);
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing driven part");
    check(part.beginFeature(1), "edit a hole driven by a parameter");
    final drill = part.featureDraft?.hole ?? throw Exception("Missing driven hole");
    check(drill.fields.find(f -> f.key == "diameter")?.editable == false, "formula stays read-only");
    drill.mode = "blind";
    drill.style = "counterbore";
    set(drill, "recess_depth", "6");
    check(!part.previewFeature(), "reject recess deeper than blind hole");
    set(drill, "recess_depth", "1.5");
    check(part.previewFeature() && part.applyFeature().unwrap()
      && part.current.source.contains("diameter = param.bore.value")
      && part.current.source.contains("recess_depth = 1.5mm"), "changing style preserves driving formula");
    trace("HXON hole creation and editing passed");
  }

  @:access(app.scene.EditorScene)
  public static function edgeSets():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("sets-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = 'part "Block" #aa { output = "b1"
  block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    for (kind in ["fillet", "chamfer"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part");
      check(!part.beginEdgeSet(kind, []) && !part.beginEdgeSet(kind, [0, 0]), "reject empty and duplicate selections");
      check(part.beginEdgeSet(kind, [0, 4]) && part.previewLength("2mm", false) && part.applyFeature().unwrap(),
        "finish two edges " + part.sketchMessage);
      final saved = part.current.source;
      final doc = part.current.partDocument ?? throw Exception("Missing CAD");
      final loss = kind == "fillet" ? 10 * (4 - Math.PI) : 20.0;
      near(doc.result().volume(), 8000 - 2 * loss, "both edges finished");
      check(saved.contains("expected_count = 2") && saved.split("edge #").length == 3 && part.timeline.length == 2,
        "one set feature");
      final nativeCopy =
        materia.cad.parametric.DocumentCodec
        .decodeBytes(materia.cad.parametric.DocumentCodec.encodeBytes(doc.document));
      defer nativeCopy.close();
      near(nativeCopy.result().volume(), doc.result().volume(), "native set round trip");
      check(materia.cad.parametric.DocumentHxon.parse(saved.replace("expected_count = 2", "expected_count = 3")).isErr()
        && materia.cad.parametric.DocumentHxon.parse(saved.replace("box.+x", "box.-x")).isErr(),
        "reject changed cardinality and duplicate names");
      check(session.document.undo() && part.current.source == source && session.document.redo(),
        "one undo for both edges");
      session.save();
      session.open(path);
      final reopened = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened set");
      check(reopened.focusStep(1) && reopened.referenceTargets().length == 2 && reopened.beginReferenceRepair("e1"),
        "individual picks");
      final input = reopened.featureDraft?.replacement ?? throw Exception("Missing repair");
      input.index = 0;
      check(!reopened.previewFeature() && reopened.applyFeature().isErr(), "cannot repair onto the other member");
      input.index = 2;
      check(reopened.previewFeature() && reopened.applyFeature().unwrap() && reopened.current.source.contains("box.+y")
        && reopened.current.source.contains("box.-y") && session.document.undo() && reopened.current.source == saved,
        "replace only second member");
      check(reopened.beginFeature(1) && reopened.editEdges() && session.scene.partEdgeIndices.length == 2
        && reopened.applyFeature().isErr(), "edit edges on input solid");
      session.scene.showPartEdges(reopened.objectId, []);
      check(!reopened.previewEdges() && reopened.pickingEdges, "empty picks cannot apply");
      session.scene.showPartEdges(reopened.objectId, [4]);
      check(reopened.previewEdges() && reopened.applyFeature().unwrap(), "remove an edge " + reopened.sketchMessage);
      check(reopened.current.source.contains("edge #e1") && !reopened.current.source.contains("edge #e0"),
        "survivor keeps ID");
      near((reopened.current.partDocument ?? throw Exception("Missing result")).result().volume(), 8000 - loss,
        "one remaining edge");
      check(reopened.beginFeature(1) && reopened.editEdges(), "add another edge");
      session.scene.showPartEdges(reopened.objectId, [4, 2]);
      check(reopened.previewEdges() && reopened.previewLength("1", false) && reopened.applyFeature().unwrap(),
        "change selection and size together " + reopened.sketchMessage);
      check(reopened.current.source.contains("expected_count = 2") && reopened.current.source.contains("edge #e1"),
        "keep first edge on addition");

      Files.writeText(path, saved.replace("hxon-b1:box.", "hxon-dead:box.")).unwrap();
      session.open(path);
      final damaged = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing edge recovery");
      check(damaged.recovering && damaged.brokenPicks.length == 2, "identify both members of one set");
      check(damaged.beginReferenceRepair("e0"), "choose first member");
      session.scene.showPartEdges(damaged.objectId, [0]);
      check(damaged.previewReplacement() && damaged.brokenPicks.length == 1 && damaged.applyFeature().isErr(),
        "one broken member still blocks the entire feature");
      check(damaged.beginReferenceRepair("e1"), "choose second member");
      session.scene.showPartEdges(damaged.objectId, [4]);
      check(damaged.previewReplacement() && damaged.applyFeature().unwrap() && damaged.current.source == saved,
        "regenerate after replacing both members");
    }
  }

  public static function faceFinishes():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("tray-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = 'part "Tray" #aa { output = "b1"
  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing blank");
    function input(p:HxonPartProject):PartSolidDraft return p.featureDraft?.solid
      ?? throw Exception("Missing trial");
    function volume(p:HxonPartProject):Float return (p.current.partDocument
      ?? throw Exception("Missing CAD")).result().volume();
    check(!part.beginSolid("draft") && !part.beginSolid("shell"), "require a selected face");
    scene.selectAtRay(1, 0, 0.01, -1, 0, 0);
    check(part.beginSolid("draft") && part.featureDraft?.validSource != null,
      "draft picked wall " + part.sketchMessage);
    final draft = input(part);
    draft.choices[0].value = "[1, 0, 0]";
    check(!part.previewFeature() && part.applyFeature().isErr(), "reject pull normal to wall");
    draft.choices[0].value = "[0, 0, 1]";
    for (angle in ["0", "90deg", "-96"]) {
      draft.dimensions[0].text = angle;
      check(!part.previewFeature() && part.current.source == source, "invalid draft angle");
    }
    draft.dimensions[0].text = "8";
    check(part.previewFeature() && part.applyFeature().unwrap(), "commit draft " + part.sketchMessage);
    final tapered = part.current.source;
    check(tapered.contains('face_name = "hxon-b1:box.+x"'), "save named wall");
    near(volume(part), 48000 - 8000 * Math.tan(8 * Math.PI / 180), "tapered blank");
    scene.selectAtRay(0, 0, 1, 0, 0, -1);
    check(part.beginSolid("shell"), "shell draft " + part.sketchMessage);
    input(part).dimensions[0].text = "0";
    check(!part.previewFeature() && part.applyFeature().isErr(), "reject zero wall thickness");
    input(part).dimensions[0].text = "-2mm";
    check(part.previewFeature() && part.applyFeature().unwrap(), "shell tapered blank " + part.sketchMessage);
    final tray = part.current.source;
    check(tray.contains('face_name = "hxon-b1:box.+z"') && tray.contains('thickness = -2mm'),
      "persist opening and signed thickness");
    near(volume(part), 11602.185, "open tray");
    check(session.document.undo() && part.current.source == tapered && session.document.redo()
      && part.current.source == tray, "one undo for shell");
    session.save();
    session.open(path);
    final reopened = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing tray");
    check(reopened.beginFeature(2), "edit signed shell " + reopened.sketchMessage);
    input(reopened).dimensions[0].text = "-1";
    check(reopened.previewFeature() && reopened.applyFeature().unwrap() && volume(reopened) < 11602,
      "thin shell " + reopened.sketchMessage);
    check(reopened.beginReferenceRepair("b3"), "replace opening");
    session.scene.selectAtRay(0, 0, -1, 0, 0, 1);
    check(reopened.previewReplacement() && reopened.applyFeature().unwrap()
      && reopened.current.source.contains("hxon-b1:box.-z"),
      "open opposite side " + reopened.sketchMessage);
    check(session.document.undo() && session.document.undo() && reopened.current.source == tray, "restore tray");
    check(reopened.beginFeature(1), "edit historical draft");
    input(reopened).dimensions[0].text = "-4";
    check(reopened.previewFeature() && reopened.applyFeature().unwrap(),
      "reverse taper through shell " + reopened.sketchMessage);
    check(reopened.toggleStep("b3", reopened.revision).unwrap(), "suppress shell");
    near(volume(reopened), 48000 + 8000 * Math.tan(4 * Math.PI / 180), "expanded blank");
  }

  @:access(app.scene.EditorScene)
  public static function profileOperations(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("profiles-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source =
      Files.readText(root + "/cad/examples/transition.part.hxon").unwrap().split('  loft "Transition"')[0]
      + '  block "Seed" #b1 { x = 10mm y = 6mm z = 4mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    function open(file:String):HxonPartProject {
      session.open(file);
      return SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing profiles");
    }
    function volume(p:HxonPartProject):Float
      return (p.current.partDocument ?? throw Exception("Missing part")).result().volume();
    final part = open(path);
    check(part.beginSolid("loft"), "start loft");
    final loft = part.featureDraft?.solid ?? throw Exception("Missing loft");
    final sections = loft.sections ?? throw Exception("Missing sections");
    sections.add();
    sections.choose(0, "a3");
    check(sections.values[2] == "a1", "swap existing sections");
    sections.choose(0, "a1");
    loft.choices[0].value = "true";
    check(part.previewFeature() && part.applyFeature().unwrap(), "apply loft " + part.sketchMessage);
    final expected = Math.PI / 3 * (14 * (625 + 525 + 441) + 36 * (441 + 252 + 144));
    near(volume(part), expected, "ruled reducer volume");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "one loft transaction");
    session.save();
    final saved = open(path);
    check(saved.beginFeature(4), "edit saved loft");
    final edit = saved.featureDraft?.solid ?? throw Exception("Missing saved loft");
    edit.sections?.remove(2);
    check(saved.previewFeature() && saved.applyFeature().unwrap(), "remove last section");
    near(volume(saved), Math.PI / 3 * 14 * 1591, "shortened reducer");
    check(session.document.undo(), "restore reducer");
    check(saved.edit("a3", "z", Units.lengthMm(60), saved.revision).unwrap(), "lengthen reducer");
    session.save();
    near(volume(open(path)), expected + Math.PI / 3 * 10 * 837, "reopen lengthened reducer");
    final ring = open(root + "/cad/examples/swept-ring.part.hxon");
    check(ring.beginFeature(2), "edit ring");
    final sweep = ring.featureDraft?.solid ?? throw Exception("Missing sweep");
    sweep.choices[1].value = "a1";
    check(!ring.previewFeature() && ring.applyFeature().isErr(), "reject self sweep");
    ring.cancelFeature();
    check(ring.edit("a1", "width", Units.lengthMm(5), ring.revision).unwrap(), "resize ring");
    near(volume(ring), 2 * Math.PI * Math.PI * 26 * 25, "ring rebuild");
    check(session.document.undo(), "restore ring");
    Files.writeText(path,
      'part "Rod" #aa { output = "b1"
      sketch "Section" #a1 { profile = "circle" width = 2mm x = -20mm y = -10mm }
      block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
    }')
      .unwrap();
    final rod = open(path);
    session.scene.showPartEdges(rod.objectId, [0]);
    check(rod.beginSolid("sweep") && rod.previewFeature() && rod.applyFeature().unwrap(),
      "edge sweep " + rod.sketchMessage);
    check(rod.current.source.contains("edge_name"), "persist named path");
    session.save();
    final reopened = open(path);
    near(volume(reopened), 40 * Math.PI, "edge sweep reopened");
    check(reopened.edit("b1", "z", Units.lengthMm(14), reopened.revision).unwrap(), "lengthen path");
    near(volume(reopened), 56 * Math.PI, "named path rebuild");
  }

  @:access(app.scene.EditorScene)
  @:access(materia.cad.ui.HxonPartProject)
  public static function recoverElbow(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("recover-elbow-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = Files.readText(root + "/cad/examples/tube-elbow.part.hxon").unwrap();
    final broken = source.replace("hxon-b1:side", "hxon-dead:side");
    Files.writeText(path, broken).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Recovery scene missing");
    function blocked():Void {
      var refused = false;
      try session.save() catch (_:Exception) refused = true;
      check(refused && Files.readText(path).unwrap() == broken, "never save a support or partial repair");
    }
    function pick(id:String):Void {
      check(part.beginReferenceRepair(id), "open repair " + id + " " + part.sketchMessage);
      final input = part.featureDraft?.replacement ?? throw Exception("Missing reference draft");
      final guide = input.repair.support.result();
      var index = -1;
      for (i in 0...guide.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = guide.subshape(CadKit.ShapeKind.Edge, i);
        defer edge.close();
        if (edge.curveKind() == CadKit.CurveKind.Circle
          && source.contains(edge.elementName(CadKit.ShapeKind.Edge, 0))) {
          index = i;
        }
      }
      check(index >= 0, "find the original arc");
      session.scene.showPartEdges(part.objectId, [index]);
      check(part.previewReplacement() && !part.pickingReference, "stage pick " + id + " " + part.sketchMessage);
    }
    check(part.recovering && !session.isDirty() && part.timeline.length == 7 && part.referenceTargets().length == 2,
      "open broken elbow on support");
    blocked();
    pick("b3");
    check(part.referenceTargets().length == 1 && part.applyFeature().isErr(), "partial preview in reverse order");
    blocked();
    part.cancelFeature();
    check(part.recovering && part.referenceTargets().length == 2 && !session.isDirty(), "cancel back to recovery");
    pick("b2");
    part.repickReference();
    check(part.pickingReference && part.applyFeature().isErr(), "repick clears the staged trial");
    part.cancelFeature();
    pick("b2");
    pick("b3");
    check(part.featureDraft?.validSource == source && part.current.source == broken,
      "complete preview stays unpublished");
    check(part.applyFeature().unwrap() && !part.recovering && part.current.source == source, "commit both picks");
    check(session.document.undo() && !session.document.canUndo && part.recovering && part.current.source == broken,
      "undo restores the recoverable original");
    check(session.document.redo() && !part.recovering && part.current.source == source, "redo complete repair");
    session.save();
    check(Files.readText(path).unwrap() == source, "save only after full rebuild");

    // A failed change to an already open model retains its output and the unpublished upstream dimension.
    final edited = broken.replace("30mm", "40mm");
    final before = part.current;
    check(part.publish("Change guide", edited).isErr() && part.current == before && part.referenceTargets().length == 2,
      "failed upstream edit preserves the last good model");
    pick("b2");
    pick("b3");
    check(part.applyFeature().unwrap() && part.current.source == source.replace("30mm", "40mm"),
      "keep the upstream edit");
    check(session.document.undo() && part.current.source == source && !part.recovering,
      "one undo restores the good model");
    session.open(path);
    check(SceneCadAdapter.of(session.scene).part?.recovering == false, "saved document opens normally");
  }

  public static function openGuide(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("guide-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/cad/examples/bent-tube.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    function open():HxonPartProject {
      session.open(path);
      return SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing tube");
    }
    function volume(part:HxonPartProject):Float
      return (part.current.partDocument ?? throw Exception("Missing tube document")).result().volume();
    final part = open();
    check(part.timeline.length == 3 && part.canAddSolid("sweep") && !part.canAddSolid("loft"),
      "guide only available as a path");
    check(part.showStep(1) && Present.of(part.overlaySketch?.profileLines(0.01)).length == 3 && part.showStep(2),
      "wire history overlay");
    check(part.beginFeature(1) && part.activeSketch?.openPath == true, "edit path in shared sketcher");
    part.cancelFeature();
    check(part.beginFeature(2), "edit a sweep on an open guide");
    final sweep = part.featureDraft?.solid ?? throw Exception("Missing sweep");
    check(sweep.choices[0].options.length == 1 && sweep.choices[1].value == "a2", "separate section and guide choices");
    part.cancelFeature();
    check(part.edit("45", "length", Units.lengthMm(70), part.revision).unwrap(), "extend outlet");
    near(volume(part), 20 * Math.PI * (110 + 15 * Math.PI), "edited guide length");
    check(session.document.undo() && part.current.source == source, "restore curved guide");
    check(part.beginPath("XY") && part.applySketch().isErr() && part.editingSketch, "empty path stays editable");
    drawProfile(part, "line", 0, 0, 30, 0, {ctrl: true});
    publishSketch(part);
    check(part.activeSketch?.openPath == true && part.activeSketch?.onOutput == false, "save path without a face");
    check(part.beginSolid("sweep"), "start sweep on new guide");
    final next = part.featureDraft?.solid ?? throw Exception("Missing straight sweep");
    check(next.choices[1].value == "f1" && part.applyFeature().unwrap(),
      "prefer active open path " + part.sketchMessage);
    near(volume(part), 20 * Math.PI * 30, "straight tube");
    session.save();
    final reopened = open();
    near(volume(reopened), 20 * Math.PI * 30, "tube after reopen");
    check(reopened.beginFeature(3) && reopened.activeSketch?.openPath == true, "reopen guide in editor");
    reopened.cancelFeature();
  }

  public static function tubeElbow(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("elbow-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/cad/examples/tube-elbow.part.hxon").unwrap();
    // Simulate losing the same named arc in both operations. A partial fix must not load as a valid elbow.
    var trial = source.replace("hxon-b1:side", "hxon-dead:side");
    check(materia.cad.parametric.DocumentHxon.parse(trial).isErr(), "missing elbow guide");
    for (id in ["b2", "b3"]) {
      final repair = materia.cad.parametric.HxonReferenceRepair.open(trial, id, id).unwrap();
      defer repair.close();
      final guide = repair.support.result();
      var index = -1;
      for (i in 0...guide.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = guide.subshape(CadKit.ShapeKind.Edge, i);
        defer edge.close();
        if (edge.curveKind() == CadKit.CurveKind.Circle
          && source.contains(edge.elementName(CadKit.ShapeKind.Edge, 0))) {
          index = i;
        }
      }
      check(index >= 0, "locate guide on rebuilt support");
      trial = repair.replace(index).unwrap();
      if (id == "b2") check(materia.cad.parametric.DocumentHxon.parse(trial).isErr(), "still missing bore guide");
    }
    check(trial == source, "repair restores only the two lost references");
    Files.writeText(path, trial).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    function open():HxonPartProject {
      session.open(path);
      return SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing elbow");
    }
    function verify(part:HxonPartProject, radius:Float, wall:Float):Void {
      final doc = part.current.partDocument ?? throw Exception("Missing tube");
      final bore = 6 - wall;
      near(doc.result().volume(), Math.PI * (36 - bore * bore) * Math.PI * radius / 2, "hollow quarter bend");
    }
    final part = open();
    verify(part, 30, 1);
    check(part.beginFeature(4) && part.featureDraft?.solid?.pathLabel == "Bend guide #b1",
      "identify named edge producer");
    part.cancelFeature();
    check(part.edit("a3", "width", Units.lengthMm(2), part.revision).isErr(), "protect bore expression");
    check(part.edit("c1", "value", Units.lengthMm(40), part.revision).unwrap(), "change bend radius");
    verify(part, 40, 1);
    check(part.edit("c3", "value", Units.lengthMm(2), part.revision).unwrap(), "change wall");
    verify(part, 40, 2);
    check(session.document.undo(), "undo wall");
    verify(part, 40, 1);
    check(session.document.redo(), "redo wall");
    session.save();
    verify(open(), 40, 2);
  }

  public static function solidPatterns(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("copies-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = 'part "Plate" #aa { output = "b1"
  block "Seed" #b1 { x = 10mm y = 6mm z = 4mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    function model(p:HxonPartProject):materia.cad.parametric.DocumentHxon
      return p.current.partDocument ?? throw Exception("Missing patterned solid");
    function input(p:HxonPartProject):PartSolidDraft return p.featureDraft?.solid
      ?? throw Exception("Missing pattern");
    for (kind in ["linearPattern", "circularPattern", "mirror"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing seed");
      check(part.beginSolid(kind) && part.featureDraft?.validSource != null,
        "preview " + kind + " " + part.sketchMessage);
      final draft = input(part);
      if (kind == "mirror") {
        draft.dimensions[0].text = "10mm";
      } else {
        for (bad in ["1", "2.5", "4mm"]) {
          draft.dimensions[0].text = bad;
          check(!part.previewFeature() && part.applyFeature().isErr(), "reject invalid count " + bad);
        }
        draft.dimensions[0].text = kind == "linearPattern" ? "3" : "4";
        draft.dimensions[1].text = "2cm";
        if (kind == "circularPattern") {
          draft.dimensions[3].text = "0";
          check(!part.previewFeature(), "reject overlapping endpoints");
          draft.dimensions[3].text = "360deg";
        }
      }
      check(part.previewFeature() && part.applyFeature().unwrap(), "apply " + kind + " " + part.sketchMessage);
      final shape = model(part).result();
      final count = if (kind == "mirror") 2 else if (kind == "linearPattern") 3 else 4;
      check(shape.subshapeCount(CadKit.ShapeKind.Solid) == count && part.timeline.length == 2,
        "one feature for all copies");
      near(shape.volume(), 240 * count, "combined volume");
      near(shape.bounds().get_max().get_x(), 25, "extent of " + kind);
      if (kind == "linearPattern") near(shape.bounds().get_min().get_x(), -25, "centered line");
      if (kind == "circularPattern") near(shape.bounds().get_max().get_y(), 25, "quarter turn rotates the section");
      final copy =
        materia.cad.parametric.DocumentCodec
        .decodeBytes(materia.cad.parametric.DocumentCodec.encodeBytes(model(part).document));
      defer copy.close();
      near(copy.result().volume(), shape.volume(), "native round trip " + kind);
      final saved = part.current.source;
      check(session.document.undo() && part.current.source == source && session.document.redo(), "undo all copies");
      check(part.toggleStep("b2", part.revision).unwrap(), "suppress " + kind);
      near(model(part).result().volume(), 240, "suppression shows seed");
      check(session.document.undo() && part.current.source == saved, "restore pattern");
      session.save();
      session.open(path);
      final reopened = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing pattern");
      check(reopened.beginFeature(1), "edit " + kind + " " + reopened.sketchMessage);
      switch kind {
        case "mirror":
          final edit = reopened.mirrorDraft ?? throw Exception("Missing mirror draft");
          edit.merge = false;
        case "linearPattern":
          input(reopened).choices[1].value = "[0, 1, 0]";
        case "circularPattern":
          final edit = input(reopened);
          edit.choices[2].value = "false";
          edit.dimensions[3].text = "180";
        default:
      }
      check(reopened.previewFeature() && reopened.applyFeature().unwrap(),
        "update " + kind + " " + reopened.sketchMessage);
      final updated = model(reopened).result();
      switch kind {
        case "mirror": near(updated.bounds().get_min().get_x(), 15, "copy only");
        case "linearPattern": near(updated.bounds().get_max().get_y(), 23, "line along Y");
        case "circularPattern": near(updated.bounds().get_max().get_y(), 20 * Math.sin(Math.PI / 3) + 3,
          "partial arc with fixed orientation");
        default:
      }
    }
    session.open(root + "/cad/examples/bolt-circle.part.hxon");
    final flange = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing flange");
    near(model(flange).result().volume(), Math.PI * 8 * (36 * 36 - 6 * 9), "six patterned cuts");
    check(flange.beginFeature(2), "edit patterned tool");
    input(flange).dimensions[0].text = "8";
    check(flange.previewFeature() && flange.applyFeature().unwrap(), "change tool count");
    near(model(flange).result().volume(), Math.PI * 8 * (36 * 36 - 8 * 9), "eight patterned cuts");
    check(session.document.undo(), "undo patterned cut");
  }

  public static function solidFeatures(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("turn-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/cad/examples/turning-blank.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing blank");
    function volume(p:HxonPartProject):Float return (p.current.partDocument
      ?? throw Exception("Missing solid")).result().volume();
    function input(p:HxonPartProject):PartSolidDraft return p.featureDraft?.solid
      ?? throw Exception("Missing trial");
    check(part.beginSolid("boolean") && part.current.source == source, "start boolean");
    final cut = input(part);
    check(cut.choices[0].value == "b1" && cut.choices[1].value == "b2", "select target and tool");
    cut.choices[1].value = "b1";
    check(!part.previewFeature() && part.applyFeature().isErr(), "reject same solid");
    cut.choices[1].value = "b2";
    check(part.previewFeature() && part.applyFeature().unwrap(), "cut blank " + part.sketchMessage);
    near(volume(part), 37500 - 15 * 144 * Math.PI, "cut volume");
    for (mode in ["common", "fuse"]) {
      check(part.beginFeature(3), "edit boolean " + part.sketchMessage);
      final edit = input(part);
      check(edit.choices[0].options.length == 2, "exclude self and later steps");
      edit.choices[2].value = mode;
      check(part.previewFeature() && part.applyFeature().unwrap(), "switch boolean " + part.sketchMessage);
      near(volume(part), mode == "common" ? 15 * 144 * Math.PI : 37500 + 2 * 144 * Math.PI, "boolean " + mode);
    }
    check(session.document.undo() && session.document.undo() && session.document.undo()
      && part.current.source == source, "undo boolean history");
    check(part.beginSolid("revolve") && part.featureDraft?.validSource != null,
      "preview full turn " + part.sketchMessage);
    final turn = input(part);
    for (bad in ["0", "361deg", "5mm"]) {
      turn.dimensions[0].text = bad;
      check(!part.previewFeature() && part.applyFeature().isErr(), "reject invalid turn " + bad);
    }
    turn.dimensions[0].text = "300";
    check(part.previewFeature() && part.featureDraft?.validSource?.contains("angle = 300deg") == true,
      "clean angle literal");
    turn.dimensions[0].text = "180deg";
    check(part.previewFeature() && part.applyFeature().unwrap(), "half turn " + part.sketchMessage);
    near(volume(part), 2250 * Math.PI, "half sleeve");
    final half = part.current.source;
    check(half.contains('source = "a1"') && half.contains('output = "b3"'), "stable profile and output");
    session.save();
    session.open(path);
    final reopened = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing sleeve");
    check(reopened.beginFeature(3), "edit revolve");
    input(reopened).dimensions[0].text = "360";
    check(reopened.previewFeature() && reopened.applyFeature().unwrap(), "full sleeve " + reopened.sketchMessage);
    near(volume(reopened), 4500 * Math.PI, "full sleeve");
    check(reopened.beginFeature(3), "edit axis origin");
    input(reopened).dimensions[1].text = "0.5cm";
    check(reopened.previewFeature(), "offset axis " + reopened.sketchMessage);
    reopened.cancelFeature();
    near(volume(reopened), 4500 * Math.PI, "cancel offset");
    check(session.document.undo() && reopened.current.source == half, "one undo restores partial turn");
    final row = materia.cad.ui.PartInspector.rows(reopened).find(r -> r.id == "part.b3.angle")
      ?? throw Exception("Missing turn angle");
    final commit = row.commit ?? throw Exception("Missing angle edit");
    final context = haxeon.ui.core.Command.CommandContext(session.document);
    check(!commit(context, Float(400), null).isApplied() && commit(context, Float(90), null).isApplied(),
      "inspector angle in degrees");
    near(volume(reopened), 1125 * Math.PI, "quarter sleeve");
    check(session.document.undo(), "undo angle");
    final computed = half.replace("angle = 180deg", "angle = 90deg * 2");
    check(computed != half, "literal half turn");
    Files.writeText(path, computed).unwrap();
    session.open(path);
    final driven = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing driven sleeve");
    check(driven.beginFeature(3) && !input(driven).dimensions[0].editable, "protect angle formula");
    input(driven).dimensions[1].text = "2mm";
    check(driven.previewFeature() && driven.applyFeature().unwrap()
      && driven.current.source.contains("angle = 90deg * 2"),
      "retain angle expression when moving the axis");
    check(driven.beginSolid("boolean") && input(driven).choices[0].value == "b3", "use current output as target");
    input(driven).choices[1].value = "b1";
    check(!driven.previewFeature() && driven.applyFeature().isErr(), "reject an empty cut");
    driven.cancelFeature();
  }

  public static function edgeFeatures():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("edges-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = 'part "Block" #aa { output = "b1"
  block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    function volume(part:HxonPartProject):Float
      return (part.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    for (kind in ["fillet", "chamfer"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part");
      final original = session.scene.records()[0].meshSnapshot;
      check(!part.beginEdgeFeature(kind, 99) && !part.editingFeature, "reject stale edge");
      check(part.beginEdgeFeature(kind, 0) && part.current.source == source && session.isDirty()
        && !session.document.isDirty && !session.document.canUndo, "unpublished edge trial " + part.sketchMessage);
      part.cancelFeature();
      check(!part.editingFeature && !session.isDirty() && session.scene.records()[0].meshSnapshot == original,
        "cancel restores block");
      check(part.beginEdgeFeature(kind, 0) && part.previewLength("2mm", false),
        "preview " + kind + " " + part.sketchMessage);
      final good = session.scene.records()[0].meshSnapshot;
      check(!part.previewLength("-1", false) && part.applyFeature().isErr()
        && session.scene.records()[0].meshSnapshot == good, "invalid trial keeps good mesh");
      check(part.previewLength("2", false) && part.applyFeature().unwrap(), "commit " + kind);
      final result = volume(part);
      check(result < 8000 && part.current.source.contains('output = "b2"')
        && part.current.source.contains("expected_count = 1")
        && part.current.source.contains('edge_name = "E(hxon-b1:box.-x|hxon-b1:box.-y)"')
        && part.focusedStep?.kind == kind && part.highlightedFaces.length > 0, "persist selector and focus " + kind);
      check(session.document.undo() && part.current.source == source && !session.document.canUndo
        && session.document.redo(), "one undo restores block");
      check(part.beginReferenceRepair("b2"), "open original solid");
      final input = part.featureDraft?.replacement ?? throw Exception("Missing replacement");
      input.index = 0;
      check(!part.previewFeature() && part.applyFeature().isErr(), "reject unchanged pick");
      input.index = 4;
      check(part.previewFeature() && part.applyFeature().unwrap(), "replace " + kind + " " + part.sketchMessage);
      check(part.current.source.contains('edge_name = "E(hxon-b1:box.+x|hxon-b1:box.-y)"'), "save new edge");
      session.save();
      session.open(path);
      final reopened = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened part");
      near(volume(reopened), result, "reopen " + kind);
      check(reopened.beginFeature(1) && reopened.previewLength("1", false) && reopened.applyFeature().unwrap()
        && volume(reopened) > result, "reduce " + kind + " after reopening");
    }
  }

  public static function historicalEdits(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("feature-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = Files.readText(root + "/cad/examples/two-sketch-lug.part.hxon").unwrap()
      .replace('source = "a2" amount = 12mm', 'source = "a2" amount = 15mm - extrude.body.amount');
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    final original = scene.records()[0].meshSnapshot;
    check(!part.beginFeature(3) && part.lengthDraft == null, "protect formula depth");
    check(part.beginFeature(1) && part.lengthDraft?.canReverse == true && !part.showStep(0)
      && !part.beginSketch() && part.toggleStep("a2", 0).isErr(), "historical edit locks competing operations");
    check(part.previewLength("1 cm", false), "preview depth");
    near(scene.records()[0].depth, 0.010, "historical preview mesh", 0.00001);
    final valid = scene.records()[0].meshSnapshot;
    check(!part.previewLength("15", false) && part.failedStep == "b2" && part.affected.contains("b3"),
      "identify downstream failed extrusion and affected cut");
    check(scene.records()[0].meshSnapshot == valid && part.current.source == source && part.applyFeature().isErr()
      && !session.document.canUndo, "failed regeneration retains last valid preview and history");
    var refused = false;
    try session.save() catch (_:Exception) refused = true;
    check(refused && Files.readText(path).unwrap() == source, "cannot save a trial");
    check(part.previewLength("11", false) && part.failedStep == null && part.affected.length == 0,
      "repair failed trial");
    part.cancelFeature();
    check(part.current.source == source && scene.records()[0].meshSnapshot == original && !session.isDirty()
      && !session.document.canUndo, "cancel restores original part");
    check(part.beginFeature(1), "begin a fresh extrusion trial");
    final draft = part.featureDraft ?? throw Exception("Missing extrusion draft");
    final size = draft.length ?? throw Exception("Missing depth");
    size.setInput("1", false);
    draft.queue(0);
    size.setInput("10", false);
    draft.queue(0.2);
    check(!draft.ready(0.3) && draft.ready(0.5) && part.applyFeature().unwrap()
      && part.historyStep == null && part.lengthDraft == null && part.revision == 1, "apply extrusion once");
    check(part.current.source == source.replace("amount = 12mm", "amount = 10mm")
      && session.document.undo() && !session.document.canUndo && part.current.source == source,
      "one undo restores depth and formula");
    check(part.beginFeature(0) && part.editingSketch && part.historyStep?.id == "a1" && !scene.records()[0].visible,
      "draft replaces historical profile");
    check(SceneCadAdapter.of(scene).sketchBeginDimensionEdit("41"), "edit historical dimension");
    for (key in ["7", "0", "Enter"]) SceneCadAdapter.of(scene).sketchKey(key);
    check(SceneCadAdapter.of(scene).applySelectedSketchEdit() && part.current.source.contains("70mm")
      && part.historyStep == null
      && scene.records()[0].visible,
      "commit sketch through common draft");
    session.open(root + "/cad/examples/lug.part.hxon");
    final lug = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing lug");
    check(lug.beginFeature(1) && lug.previewLength("12", true) && lug.applyFeature().unwrap()
      && lug.current.source.contains("reversed = true"), "reverse independent extrusion");
  }

  public static function timelineDrag(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/face-sketch-lug.part.hxon");
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part");
    final doc = part.current.partDocument ?? throw Exception("Missing CAD");
    final source = part.current.source;
    final targets = doc.moveTargets("a2");
    check(targets[0] == null && targets[1] == null && targets[3] != null && targets[5] != null,
      "drag cannot jump over a consumer");
    check(part.moveStepTo("a2", 5, 0).isErr() && part.moveStepTo("a2", -1, 0).isErr()
      && !part.moveStepTo("a2", 2, 0).unwrap() && !session.document.canUndo && !session.isDirty(),
      "blocked and unchanged drops preserve history");
    check(part.moveStepTo("a2", 0, 0).unwrap() && part.focusedStep?.id == "a2"
      && part.timeline.map(step -> step.id).join(",") == "a2,a1,b1,b2,b3,f1", "drop earlier across two features");
    final moved = part.current.source;
    final movedKeep = moved.splitOnce("// Keep");
    check(movedKeep != null && movedKeep.after.contains('constrained "Outline"') && part.revision == 1
      && part.moveStepTo("a2", 2, 0).isErr(), "drag carries comments and rejects stale revision");
    check(session.document.undo() && !session.document.canUndo && part.current.source == source
      && session.document.redo() && part.current.source == moved, "one history operation for the entire drag");
    check(part.moveStepTo("a2", 2, part.revision).unwrap() && part.current.source == source,
      "drop later restores exact source");
    final linked = materia.cad.parametric.DocumentHxon.parse(source.replace('source = "a2" amount = 12mm',
      'source = "a2" amount = extrude.body.amount')).unwrap();
    defer linked.close();
    check(linked.moveTargets("b1")[3] != null && linked.moveTargets("b2")[1] != null,
      "formula blocks long moves in both directions");
  }

  public static function timelineEdits(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("history-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/face-sketch-lug.part.hxon");
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part");
    final source = part.current.source;
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    final base = volume(part);
    check(part.toggleStep("a1", 0).isErr() && part.moveStep("b1", -1, 0).isErr()
      && part.moveStep("b3", 1, 0).isErr() && part.current.source == source && !session.document.canUndo,
      "block suppression and moves across dependencies atomically");
    check(part.showStep(1) && part.toggleStep("f1", 0).isErr() && part.moveStep("a2", -1, 0).isErr()
      && part.showStep(5), "preview locks history edits");
    final movedStep = part.moveStep("a2", -1, 0).unwrap();
    final stepKeep = part.current.source.splitOnce("// Keep");
    check(movedStep && part.timeline[1].id == "a2"
      && stepKeep != null && stepKeep.after.contains('extrude "Body"'),
      "move independent sketch with comment");
    check(part.moveStep("a2", 1, 0).isErr(), "stale history edit");
    final moved = part.current.source;
    final linked = materia.cad.parametric.DocumentHxon.parse(moved.replace('source = "a2" amount = 12mm',
      'source = "a2" amount = extrude.body.amount')).unwrap();
    defer linked.close();
    check(linked.swapSource("b1", "b2").isErr(), "formula dependency protects feature order");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == moved, "undo and redo reorder");
    check(part.toggleStep("f1", part.revision).unwrap() && !part.timeline[5].active
      && part.focusStep(5) && !part.selectSketch("f1"), "suppressed sketch remains selectable for restore");
    check(part.toggleStep("f1", part.revision).unwrap() && part.selectSketch("f1"), "restore sketch");
    check(part.extrudeSketch("pad", "5").unwrap() && part.toggleStep("f1", part.revision).isErr(),
      "generated pad tool consumes face sketch");
    final padded = part.current.source;
    check(part.toggleStep("b4", part.revision).unwrap() && !part.timeline[6].active
      && part.current.source.contains('output = "b4"') && part.current.source.contains("active = false"),
      "persist suppression");
    near(volume(part), base, "suppression shows supporting solid");
    final suppressed = part.current.source;
    check(session.document.undo() && part.current.source == padded && session.document.redo()
      && part.current.source == suppressed, "undo and redo suppression");
    session.save(path);
    defer Files.delete(path).unwrap();
    final reopened = ProjectDocumentSession(false);
    defer reopened.dispose();
    reopened.open(path);
    final loaded = SceneCadAdapter.of(reopened.scene).part ?? throw Exception("Missing saved part");
    check(!loaded.timeline[6].active && loaded.timeline[1].id == "a2" && !reopened.isDirty(), "reopen saved timeline");
    near(volume(loaded), base, "reopen base solid");
    check(loaded.toggleStep("b4", 0).unwrap() && loaded.timeline[6].active, "restore pad");
    near(volume(loaded), base + 45 * Math.PI, "restore pad volume");
  }

  public static function partTimeline(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/face-sketch-lug.part.hxon");
    final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part");
    final doc = part.current.partDocument ?? throw Exception("Missing CAD");
    final source = part.current.source;
    final volume = doc.result().volume();
    check(part.timeline.map(step -> step.id).join(",") == "a1,b1,a2,b2,b3,f1", "authored timeline order");
    check(part.focusStep(1) && part.overlaySketch == null, "focus solid without sketch overlays");
    final rows = materia.cad.ui.PartInspector.rows(part);
    check(rows.length == 1 && rows[0].id == "part.b1.amount", "inspect focused extrusion");
    check(part.showStep(0) && part.rolledBack && part.activeSketch == null, "preview planar sketch");
    check(!part.focusStep(2) && !part.showStep(6) && part.shownIndex == 0,
      "reject future selection and invalid marker");
    check(part.showStep(1) && doc.document.displayedShape().volume() > volume, "solid before drilling");
    check(!part.beginSketch() && !part.beginFaceSketch(0) && !part.selectSketch("f1")
      && part.edit("b1", "amount", Units.lengthMm(16), part.revision).isErr(), "history is read only");
    for (index in 2...6) check(part.showStep(index), "step forward " + index);
    near(doc.document.displayedShape().volume(), volume, "restore explicit solid output after final sketch");
    check(!part.rolledBack && doc.document.rollbackIndex == -1 && part.current.source == source
      && part.revision == 0 && !session.isDirty() && !session.document.canUndo, "preview leaves document unchanged");
    check(part.focusStep(5) && part.activeSketch?.id == "f1" && part.beginSketch() && !part.showStep(0),
      "focused sketch opens and locks history during draft");
    part.cancelSketch();
    check(part.extrudeSketch("pad", "5").unwrap() && part.timeline.length == 7
      && part.timeline[6].kind == "pad" && part.timeline[6].nativeIndex == 7, "hide generated pad tool");
    check(part.showStep(4) && session.isDirty() && session.document.undo() && !part.rolledBack
      && part.timeline.length == 6 && session.document.redo() && part.shownIndex == 6,
      "undo and redo rebuild timeline");
  }

  public static function faceExtrusions(root:String):Void {
    final fixture = root + "/cad/examples/face-sketch-lug.part.hxon";
    final path = std.process.Environment.temporaryDirectory().join("extrude-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = Files.readText(fixture).unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw Exception("Missing CAD")).result().volume();
    for (operation in ["pad", "pocket"]) {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      session.open(fixture);
      final part = SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing part");
      final initial = volume(part);
      final area = (operation == "pad" ? 1 : -1) * Math.PI * 9;
      check(part.extrudeSketch(operation, "3").isErr(), "reject a freestanding sketch");
      check(part.selectSketch("f1") && part.extrudeSketch(operation, "-1").isErr()
        && part.extrudeSketch(operation, "0").isErr() && !session.document.canUndo, "reject nonpositive depth");
      check(part.extrudeSketch(operation, "0.5 cm").unwrap(), "apply " + operation);
      final after = part.current.source;
      check(part.focusStep(6) && part.highlightedFaces.length > 0, "authored faces of " + operation);
      check(part.timeline.length == 7 && part.timeline[6].kind == operation, "one authored step for " + operation);
      check(after.contains('output = "b4"') && after.contains('operation = "$operation"')
        && after.contains("amount = 5mm"),
        "persist extrusion and explicit output");
      near(volume(part), initial + area * 5, "signed volume");
      check(part.beginFeature(5) && session.scene.records()[0].visible, "face sketch shows support");
      near(session.scene.records()[0].depth, 0.012, "face sketch hides following operation", 0.00001);
      part.cancelFeature();
      check(part.beginFeature(6) && part.lengthDraft?.canReverse == false && !part.previewLength("3", true)
        && part.previewLength("3", false), "face direction stays fixed for " + operation);
      near(volume(part), initial + area * 5, "trial leaves committed geometry intact");
      part.cancelFeature();
      check(part.extrudeSketch(operation, "2").isErr() && part.current.source == after, "protect downstream solid");
      check(session.document.undo() && part.current.source == source && session.document.redo()
        && part.current.source == after,
        "undo and redo operation and output together");
      check(part.edit("b4", "amount", Units.lengthMm(2), part.revision).unwrap(), "edit extrusion depth");
      near(volume(part), initial + area * 2, "edited depth");
      check(part.edit("d3", "length", Units.lengthMm(4), part.revision).unwrap(), "edit profile");
      near(volume(part), initial + area * 32 / 9, "updated profile");
      session.save(path);
      session.open(path);
      near(volume(SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing reopened part")),
        initial + area * 32 / 9,
        "reopen " + operation);
      final side = after.replace("[0, 0, 1]", "[-1, 0, 0]").replace('  output = "b4"', "");
      final vertical = materia.cad.parametric.DocumentHxon.parse(side).unwrap();
      defer vertical.close();
      near(vertical.result().volume(), initial + area * 5, "side face " + operation);
      final changed = vertical.editField("b4", "amount", Units.lengthMm(3)).unwrap();
      defer changed.close();
      near(changed.result().volume(), initial + area * 3, "incremental depth");
      check(materia.cad.parametric.DocumentHxon.parse(after.replace("point #d0 { x = 0mm",
        "point #d0 { x = 500mm")).isErr(),
        "reject a disconnected pad or a pocket missing the solid");
    }
  }

  public static function referenceRepairs(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/stepped-plate.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing plate");
    scene.selectAtRay(0.015, 0, 1, 0, 0, -1);
    check(part.beginHole() && part.applyFeature().unwrap(), "drill boss");
    final before = part.current.source;
    for (cancel in [true, false]) {
      final result = part.edit("b2", "to", Units.lengthMm(9.5), part.revision);
      check(result.isErr() && part.failedStep == "b6" && part.current.source == before,
        "lost boss " + result + " " + part.failedStep);
      check(part.beginReferenceRepair("b6") && part.pickingReference, "open failed support " + part.sketchMessage);
      scene.selectAtRay(0, 0, 1, 0, 0, -1);
      check(part.previewReplacement() && !part.pickingReference && part.current.source == before,
        "preview new face " + part.sketchMessage);
      if (cancel) {
        part.cancelFeature();
        check(part.current.source == before && !part.editingFeature, "discard upstream edit and replacement");
      } else {
        part.repickReference();
        check(part.pickingReference && part.applyFeature().isErr(), "repick clears stale preview");
        scene.selectAtRay(0, 0, 1, 0, 0, -1);
        check(part.previewReplacement() && part.applyFeature().unwrap(), "apply repair");
      }
    }
    final after = part.current.source;
    check(after.contains('face_name = "hxon-b1:box.+z"') && after.contains("9.5mm"), "keep both edits " + after);
    check(session.document.undo() && part.current.source == before && session.document.redo()
      && part.current.source == after,
      "restore both edits together");
  }

  public static function namedSupports(root:String):Void {
    final fixture = root + "/cad/examples/stepped-plate.part.hxon";
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    for (floor in [false, true]) {
      session.open(fixture);
      final scene = session.scene;
      final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing stepped plate");
      final x = floor ? -0.015 : 0.0;
      final z = floor ? 6.0 : 10.0;
      final model = part.current.partDocument ?? throw Exception("Missing stepped model");
      final initial = model.result().volume();
      scene.selectAtRay(x, 0, 1, 0, 0, -1);
      final pick = scene.pickedFace ?? throw Exception("Missing stepped face");
      final name = pick.name ?? throw Exception("Missing topology name");
      check(part.beginHole(), "pick the plate below the boss or the recess floor " + part.sketchMessage);
      check(part.applyFeature().unwrap(), "commit the through hole");
      final cut = part.current.partDocument ?? throw Exception("Missing drilled plate");
      near(cut.result().volume(), initial - z * Math.PI * 6.25, "through hole starts at the selected level");
      check(part.current.source.contains('face_name = "$name"'), "save the picked identity");
      final tool = cut.holeByBlockId("b6") ?? throw Exception("Missing drill");
      near(tool.x.value, 0, "offset uses the original face centre", 0.001);
      final roundTrip =
        materia.cad.parametric.DocumentCodec
        .decodeBytes(materia.cad.parametric.DocumentCodec.encodeBytes(cut.document));
      defer roundTrip.close();
      near(roundTrip.result().volume(), cut.result().volume(), "named hole through the native document codec");
      check(session.document.undo() && !session.document.canUndo, "undo named hole");
      scene.selectAtRay(x, 0, 1, 0, 0, -1);
      check(SceneCadAdapter.of(scene).createFaceSketch(), "sketch on a stepped face " + part.sketchMessage);
      near((SceneCadAdapter.of(scene).sketchSpace() ?? throw Exception("Missing draft plane")).plane.origin.z, z,
        "correct picked level");
      drawProfile(part, "circle", 0, 0, 2, 0, {ctrl: true});
      publishSketch(part);
      final saved = part.current.source;
      check(saved.contains('face_name = "$name"'), "sketch and hole use the same persistent reference");
      final shifted = saved.replace('block "Plate"',
        'block "Unrelated" #cc { x = 1mm y = 1mm z = 1mm }\n  block "Renamed"')
        .replace("radius = 6mm", "radius = 9mm")
        .replace("to = 18mm", "to = 25mm").replace("from = 6mm", "from = 4mm");
      final reopened = materia.cad.parametric.DocumentHxon.parse(shifted).unwrap();
      defer reopened.close();
      final sketchStep = Present.of(reopened.featureByBlockId("f1"));
      final sketch = cast(sketchStep, materia.cad.parametric.features.ConstrainedSketchFeature);
      near(sketch.workplane().origin.z, floor ? 4 : 10, "identity survives insertion, rename and height edits");
      near(sketch.workplane().origin.x, floor ? -15 : 0, "asymmetric trim cannot shift the sketch", 0.001);
      final next = reopened.editField("b4", "from", Units.lengthMm(5)).unwrap();
      defer next.close();
      final movedStep = Present.of(next.featureByBlockId("f1"));
      final moved = cast(movedStep, materia.cad.parametric.features.ConstrainedSketchFeature);
      near(moved.workplane().origin.z, floor ? 5 : 10, "incremental recompute uses the staged support");
      final decoded =
        materia.cad.parametric.DocumentCodec.decode(materia.cad.parametric.DocumentCodec.encode(next.document));
      defer decoded.close();
      // The part's explicit output is the solid. Find the sketch by its tag.
      final restoredStep = decoded.featureByTag("hxon-f1") ?? throw Exception("Missing decoded sketch");
      final restoredSketch = cast(restoredStep, materia.cad.parametric.features.ConstrainedSketchFeature);
      near(restoredSketch.workplane().origin.z, floor ? 5 : 10, "sketch reference survives the document codec");
      check(materia.cad.parametric.DocumentHxon.parse(saved.replace(name, "hxon-dead:box.+z")).isErr(),
        "missing identity never falls back to highest face");
      check(materia.cad.parametric.DocumentHxon.parse(saved.replace("face_name =",
        'face_position = "max" face_name =')).isErr(),
        "reject competing face selectors");
      check(materia.cad.parametric.DocumentHxon.parse(saved.replace("face_axis = [0, 0, 1]",
        "face_axis = [0, 0, -1]")).isErr(),
        "reject a reversed workplane");
      if (!floor) {
        final split = saved.replace('support = "b5"', 'support = "e2"').replace('constrained "Face sketch',
          'block "Slot" #e1 { x = 2mm y = 50mm z = 10mm }
  boolean "Split" #e2 { first = "b5" second = "e1" operation = "cut" }
  constrained "Face sketch');
        switch materia.cad.parametric.DocumentHxon.parse(split) {
          case Err(message): check(message.contains("ambiguous"), "diagnose a split support " + message);
          case Ok(unexpected): unexpected.close();
            throw Exception("A split face needs repair");
        }
      }
    }
    trace("Stepped and recessed HXON supports passed");
  }

  public static function faceSketch(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    function plane():materia.cad.modeling.Plane
      return (SceneCadAdapter.of(scene).sketchSpace() ?? throw Exception("Missing workplane")).plane;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    final source = part.current.source;
    final doc = part.current.partDocument ?? throw Exception("Missing CAD document");
    final shape = doc.result();
    var top = -1;
    var side = -1;
    var curved = -1;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) curved = i;
      else if (face.faceNormal().get_z() > 0.99) top = i;
      else if (face.faceNormal().get_x() < -0.99) side = i;
    }
    check(top >= 0 && side >= 0 && curved >= 0, "test face indices");
    check(!part.beginFaceSketch(curved) && !part.editingSketch, "reject nonplanar support");
    check(part.beginFaceSketch(side) && part.creatingSketch, "start on vertical face");
    near(plane().origin.x, -60, "side origin follows body");
    near(plane().normal.x, -1, "side workplane points outwards");
    check(part.applySketch().isErr() && part.editingSketch, "empty sketch stays a draft");
    drawProfile(part, "circle", 0, 0, 2, 0, {ctrl: true});
    part.cancelSketch();
    check(part.current.source == source && part.activeSketch?.id == "a1" && !session.document.canUndo,
      "cancel removes unpublished sketch");
    check(part.beginFaceSketch(top) && !part.selectSketch("a1"), "lock target during creation");
    near(plane().origin.z, 12, "sketch on top");
    drawProfile(part, "circle", 0, 0, 3, 0, {ctrl: true});
    publishSketch(part);
    final after = part.current.source;
    check(after.contains('support = "b3"') && after.contains("face_axis") && part.activeSketch?.id == "f1",
      "persist face query and select new sketch");
    final attached = part.activeSketch ?? throw Exception("Missing attached sketch");
    final lines = attached.profileLines(0.01);
    check(lines.length == 1 && lines[0].length > 8 && attached.profileLines(0.01) == lines,
      "display and reuse the saved circle outline");
    check(session.document.undo() && part.current.source == source && part.activeSketch?.id == "a1"
      && session.document.redo() && part.current.source == after && part.activeSketch?.id == "f1",
      "undo and redo creation");
    check(part.edit("b1", "amount", Units.lengthMm(16), part.revision).unwrap(), "increase body height");
    check(part.beginSketch(), "reopen attached profile");
    near(plane().origin.z, 16, "workplane follows resized support");
    part.cancelSketch();
    check(HxonDocumentSession.openPart(after.replace('support = "b3"', 'support = "f1"')).isErr(),
      "reject support cycle");
    check(HxonDocumentSession.openPart(after.replace("face_axis", 'plane = "XY" face_axis')).isErr(),
      "reject competing plane definitions");
  }

  public static function pickProjectedFace(root:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(root + "/cad/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing part");
    final source = part.current.source;
    check(part.beginSketch() && !SceneCadAdapter.of(scene).sketchSupportsTool("project-face"),
      "outline has no solid to project");
    part.cancelSketch();
    check(part.selectSketch("a2"), "select drill sketch");
    function pick(x:Float, action:String):Void {
      pickTool(part, action);
      final tool = SceneCadAdapter.of(scene).sketchProjectionTool() ?? throw Exception("Missing projection tool");
      tool.pick(x, 0,
        v -> app.core.ui.PerspectiveCamera.PerspectiveScreenPoint((v.x + v.z * 0.5) * 10000, v.y * 10000, 1 - v.z));
      sketchClick(part, x / 10, 0, 0.1);
    }
    pick(30, "project-face");
    check(SceneCadAdapter.of(scene).sketchProjectionTool()?.hovered == -1 && !SceneCadAdapter.of(scene).sketchUndo(),
      "see through the pin hole");
    pick(-570, "project-face");
    check(SceneCadAdapter.of(scene).sketchToolName() == "project-face" && !SceneCadAdapter.of(scene).sketchUndo(),
      "edge-on face leaves draft unchanged");
    pick(-300, "project-face");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing editor");
    check(editor.selection.entities().length == 5 && part.current.source == source,
      "select outer profile and inner loop");
    check(SceneCadAdapter.of(scene).sketchUndo() && editor.peek().entities().length == 1
      && !SceneCadAdapter.of(scene).sketchUndo(),
      "undo whole boundary");
    check(SceneCadAdapter.of(scene).sketchRedo() && editor.peek().entities().length == 6, "redo whole boundary");
    pick(-300, "project-face");
    check(SceneCadAdapter.of(scene).sketchToolName() == "project-face" && SceneCadAdapter.of(scene).sketchUndo(),
      "duplicate outline adds no history");
    pick(-540, "project-edge");
    pick(-300, "project-face");
    check(editor.selection.entities().length == 4 && editor.peek().entities().length == 6,
      "reuse the existing top edge");
    publishSketch(part);
    final after = part.current.source;
    check(after.split("projectEdge #").length == 6 && after.split('edge_geometry = "circle"').length == 3
      && after.contains('edge_name = "E(') && !after.contains("ext."),
      "five persistent selectors including the arc and the hole");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == after,
      "publish as one document edit");
    check(part.edit("41", "length", Units.lengthMm(70), part.revision).unwrap(), "resize upstream solid");
    check(part.selectSketch("a2") && part.beginSketch(), "reopen projected outline");
    final pose = SceneCadAdapter.of(scene).sketchDraftSolution() ?? throw Exception("Missing outline solution");
    final sketch = SceneCadAdapter.of(scene).sketchDraftSnapshot() ?? throw Exception("Missing projected outline");
    check(sketch.points().count(p -> p.id.startsWith("e") && Math.abs(pose.x(p.id) + 70) < 0.01) == 4,
      "both adjoining edges follow the extended end");
    part.cancelSketch();
  }

  public static function projectedEdges(root:String):Void {
    final path = root + "/cad/examples/projected-edge-lug.part.hxon";
    final source = Files.readText(path).unwrap();
    final doc = materia.cad.parametric.DocumentHxon.parse(source).unwrap();
    defer doc.close();
    final thicker = doc.editField("b1", "amount", Units.lengthMm(16)).unwrap();
    defer thicker.close();
    check(!thicker.lastEditWasIncremental, "reselect projected edges on solid parameter changes");
    check(HxonDocumentSession.openPart(source.replace("[0, 1, 0]", "[1, 1, 1]")).isErr(), "missing projected edge");
    check(HxonDocumentSession.openPart(source.replace("[1, 0, 1]", "[1, 0, 0]")).isErr(), "ambiguous projected edge");
    check(HxonDocumentSession.openPart(source.replace('source = "b1"', 'source = "b2"')).isErr(), "cyclic projection");
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = SceneCadAdapter.of(scene).part ?? throw Exception("Missing projected edge lug");
    check(part.selectSketch("a2") && part.beginSketch(), "edit downstream sketch");
    near(SceneCadAdapter.of(scene).sketchDraftSolution()?.x("50") ?? 0, -46, "original inset");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw Exception("Missing sketch editor");
    editor.selection.selectEntity("e1");
    check(editor.toggleConstruction() && part.applySketch().isErr() && part.current.source == source,
      "projected geometry is read-only");
    part.cancelSketch();
    check(part.edit("41", "length", Units.lengthMm(70), part.revision).unwrap(), "extend upstream solid");
    check(part.selectSketch("a2") && SceneCadAdapter.of(scene).sketchBeginDimensionEdit("51"),
      "edit inset from projected endpoint");
    near(SceneCadAdapter.of(scene).sketchDraftSolution()?.x("e1.a") ?? 0, -70, "projection follows upstream edge");
    near(SceneCadAdapter.of(scene).sketchDraftSolution()?.x("50") ?? 0, -56, "preserve inset");
    for (key in ["1", "6", "Enter"]) check(SceneCadAdapter.of(scene).sketchKey(key), "type inset");
    check(part.applySketch().unwrap() && part.current.source == source.replace("60mm", "70mm").replace("14mm", "16mm"),
      "only edit the authored dimensions");
    check(part.selectSketch("a2") && part.beginSketch(), "reopen projected sketch");
    near(SceneCadAdapter.of(scene).sketchDraftSolution()?.x("50") ?? 0, -54, "updated inset");
    part.cancelSketch();
  }
}
