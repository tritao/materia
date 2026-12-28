package tests;

import app.Main.ReferenceEditorApp;
import app.project.ProjectDocumentSession;
import app.project.TabSessionController;
import machinekit.recipe.ui.RecipeProject;
import machinekit.recipe.ui.RecipeProject.RecipeProjection;
import cadkit.parametric.PartComponent;
import machinekit.authoring.ProjectPartFamily;
import machinekit.authoring.RecipeDocument;
import machinekit.component.ComponentRegistry;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionState;
import machinekit.component.ComponentType;
import machinekit.component.Connector;
import materia.assembly.AssemblyFrames;
import projectkit.authoring.ProjectFiles;
import std.expression.Units;
import std.fs.Files;
import std.fs.TempDir;

/** A host-approved project part bound as a recipe family: type edits, overrides, history and reload. */
class ProjectFamilyTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-5, '$message: $actual, expected $expected');

  static function bind(source:String, inputs:Map<String, String>, id:String = "b1",
      ?manifest:String):Result<ComponentType, String> {
    final connectors:Array<Connector> = [
      {name: "base", role: Face, frame: AssemblyFrames.rearward(0, 0, 0)}
    ];
    return ProjectPartFamily.bind(id, source, inputs, connectors, manifest);
  }

  static function approve(source:String, id:String = "b1", ?manifest:String):ComponentRegistry {
    final registry = ComponentRegistry();
    registry.register(bind(source, ["thickness" => "a1"], id, manifest).unwrap());
    return registry;
  }

  static function load(source:String, registry:ComponentRegistry):RecipeDocument
    return RecipeDocument.loadRegistered(std.document.Document.parse(source).unwrap(), null, registry).unwrap();

  static function edit(project:RecipeProject, id:String, thickness:Float):Void {
    final base = project.current.source;
    check(project.apply(base, base.edit(id, ["thickness" => Units.lengthMm(thickness)])).unwrap(),
      'Edit of #$id changed nothing');
  }

  /** The block is 2t by `depth` by t, so volume also checks the derived width. */
  static function sized(view:RecipeProjection, id:String, thickness:Float, depth:Float = 20):Void {
    near(view.source.values(id).unwrap().number("thickness"), thickness, 'Thickness of #$id');
    near(view.volume(id), 2 * thickness * depth * thickness, 'Volume of #$id');
  }

  /** `yaw` turns the frame about Z; its +Y, the face normal, stays on -Z. */
  static function connectorAt(view:RecipeProjection, id:String, x:Float, yaw:Float):Void {
    final plane = view.connector(id, "base").location.plane;
    final origin = plane.origin;
    final axis = plane.xDirection;
    final normal = plane.normal;
    near(origin.x, x, '#$id connector x');
    near(origin.y, 0, '#$id connector y');
    near(origin.z, 0, '#$id connector z');
    final radians = yaw * Math.PI / 180;
    near(axis.x, Math.cos(radians), '#$id connector x axis');
    near(axis.y, Math.sin(radians), '#$id connector x axis');
    near(axis.z, 0, '#$id connector x axis');
    near(normal.z * axis.x - normal.x * axis.z, 0, '#$id connector y axis');
    near(normal.x * axis.y - normal.y * axis.x, -1, '#$id connector face normal');
  }

  public static function run():Void {
    final part = Embed.text("../../../../manufacturing/machinekit/tests/authoring/spacer.part.hxon");
    final assembly = Embed.text("../../../../manufacturing/machinekit/tests/authoring/spacer-pair.assembly.hxon");

    check(bind(part, ["width" => "a2"]).isErr(), "Published a formula parameter");
    check(bind(part, ["depth" => "a1", "height" => "a1"]).isErr(), "Bound one input twice");
    check(bind(part, ["thickness" => "b2"]).isErr(), "Exposed a feature as a parameter");
    check(RecipeDocument.loadRegistered(std.document.Document.parse(assembly).unwrap(), ["b1" => part],
      ComponentRegistry()).isErr(), "Project files implicitly registered a family");

    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final path = directory + "/spacer.project.hxon";
    Files.writeText(path,
      Embed.text("../../../../manufacturing/machinekit/tests/authoring/spacer.project.hxon")).unwrap();
    Files.writeText(directory + "/spacer.part.hxon", part).unwrap();
    Files.writeText(directory + "/spacer-pair.assembly.hxon", assembly).unwrap();
    final partRoot = directory + "/publish.project.hxon";
    final mixed = 'assembly "Mixed" { version = 1\n  // retained\n  linkedPart "Plain" #c1 { document = "b1" }\n}';
    Files.writeText(directory + "/mixed.assembly.hxon", mixed).unwrap();
    Files.writeText(partRoot, Files.readText(path).unwrap().replace('root = "a1"',
      'root = "b1"\n  document "Mixed" #a2 { kind = "assembly" source = "mixed.assembly.hxon" }')).unwrap();
    final publisher = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/publish.json", null,
      {projectPath: partRoot});
    defer publisher.dispose();
    final origin = publisher.session;
    final draft = origin.familyDraft() ?? throw Exception("Missing publication controls");
    check(draft.inputs.length == 1 && draft.inputs[0].name == "thickness", "Exposed a formula or missed a length");
    draft.toggle("a1");
    draft.base = true;
    final template = directory + "/spacer.part.hxon";
    Files.writeText(template, part.replace("20mm", "21mm")).unwrap();
    draft.publish();
    check(!draft.published && draft.message != "", "Published a stale revision");
    Files.writeText(template, part).unwrap();
    draft.publish();
    check(draft.published, draft.message);
    check(!origin.isDirty(), "Part stayed dirty after publishing interface");
    final publishedPart = Files.readText(template).unwrap();
    check(publishedPart != part, "Publishing did not update .part.hxon");
    check(!Files.readText(partRoot).unwrap().contains("family"),
      "Publishing wrote a legacy family block into .project.hxon");
    final publishedIface = PartComponent.readInterface(publishedPart).unwrap();
    check(publishedIface.exportedParams.length == 1 && publishedIface.exportedParams[0].id == "a1"
      && publishedIface.exportedParams[0].name == "thickness" && publishedIface.hasBasePort,
      "Published .part.hxon missing expected exported input or base port");
    final manifest = origin.designProject ?? throw Exception("Missing project");
    final pair = manifest.read("a1").item.link;
    TabSessionController.openProjectLink(publisher, manifest, pair);
    final opened = publisher.session.mechanical ?? throw Exception("Published family unavailable to assembly tab");
    sized(opened.current, "c1", 5);
    connectorAt(opened.current, "c2", 50, 90);
    check(!machinekit.component.MachineKitComponents.defaultRegistry().has("project:b1"), "Published globally");

    // Copying the self-describing .part.hxon into a separate project automatically carries its inputs and base port.
    final copiedDir = directory + "/copied-project";
    Files.createDirectory(copiedDir).unwrap();
    Files.writeText(copiedDir + "/spacer.part.hxon", publishedPart).unwrap();
    Files.writeText(copiedDir + "/spacer-pair.assembly.hxon", assembly).unwrap();
    final copiedManifest = copiedDir + "/copied.project.hxon";
    Files.writeText(copiedManifest,
      Embed.text("../../../../manufacturing/machinekit/tests/authoring/spacer.project.hxon")).unwrap();
    final portable = ProjectDocumentSession(false);
    defer portable.dispose();
    check(portable.tryOpenDesign(copiedManifest), "Copied project with self-describing part failed to open");
    final portableMech = portable.mechanical ?? throw Exception("Missing portable assembly");
    sized(portableMech.current, "c1", 5);
    connectorAt(portableMech.current, "c2", 50, 90);
    check(!Files.readText(copiedManifest).unwrap().contains("family"),
      "Copied manifest should not need a family block");

    final restricted = ProjectDocumentSession(false);
    RecipeSessionState.setRegistry(restricted, ComponentRegistry());
    defer restricted.dispose();
    restricted.openLinked(manifest.read("b1"));
    check(restricted.familyDraft() == null, "Explicit host allowed publishing");
    var refused = false;
    try restricted.openLinked(manifest.read("a1")) catch (_:Exception) refused = true;
    check(refused && restricted.scene.part != null, "Manifest bypassed the host registry");
    final restart = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/restart.json", null,
      {projectPath: partRoot});
    defer restart.dispose();
    final restored = restart.session.designProject ?? throw Exception("Missing restored manifest");
    check(restart.session.familyDraft()?.published == true, "Publication lost on restart");
    TabSessionController.openProjectLink(restart, restored, restored.read("a2").item.link);
    final target = restart.session;
    final recipe = target.mechanical ?? throw Exception("Missing mixed assembly");
    final first = recipe.current.source;
    check(machinekit.recipe.ui.SubassemblyEdit.families(target).exists(link -> link.id == "b1"),
      "Self-describing part not discovered in SubassemblyEdit.families");
    check(machinekit.recipe.ui.SubassemblyEdit.insertFamily(target, recipe, first, "a2").isErr(),
      "Inserted an unpublished family");
    final one = machinekit.recipe.ui.SubassemblyEdit.insertFamily(target, recipe, first, "b1").unwrap();
    sized(recipe.current, one, 5);
    connectorAt(recipe.current, one, 0, 0);
    check(recipe.document.undo() && recipe.current.source.document.source == mixed, "Insertion undo lost source");
    check(recipe.document.redo(), "Insertion redo failed");
    final two = machinekit.recipe.ui.SubassemblyEdit.insertFamily(target, recipe, recipe.current.source, "b1").unwrap();
    check(one != two, "Duplicate occurrence ID");
    final blocks = recipe.current.source.document.roots[0].children;
    check(blocks.count(block -> block.kind == "recipe") == 1, "Duplicate recipe declaration");
    check(blocks.count(block -> block.kind.endsWith("Type")) == 1, "Duplicate shared type");
    edit(recipe, one, 7);
    target.save();
    final reload = ProjectDocumentSession(false);
    defer reload.dispose();
    reload.openLinked(restored.read("a2"));
    final loaded = reload.mechanical ?? throw Exception("Missing saved assembly");
    sized(loaded.current, one, 7);
    sized(loaded.current, two, 5);
    check(loaded.current.source.document.source.contains("// retained"), "Lost assembly comments");

    function selection():ComponentRegistry {
      final linked = ProjectFiles.open(path).unwrap().byId("b1") ?? throw Exception("Missing part");
      return approve(linked.document.source, linked.link.id, path);
    }
    final registry = selection();
    check(registry.all()[0].id == "project:b1", "Wrong recipe ID: " + registry.all()[0].id);

    final parsed = std.document.Document.parse(assembly).unwrap();
    check(RecipeDocument.loadRegistered(parsed, ["b1" => part], registry, path + ".other").isErr(),
      "Shared an approval across manifests");
    check(RecipeDocument.loadRegistered(parsed, ["b1" => part.replace("y = 20mm", "y = 23mm")],
      approve(part), path).isErr(), "Rebound a frozen family without approval");
    final session = ProjectDocumentSession(false);
    RecipeSessionState.setRegistry(session, registry);
    defer session.dispose();
    check(session.tryOpenDesign(path), "Manifest did not open");
    final project = session.mechanical ?? throw Exception("Missing assembly");
    sized(project.current, "c1", 5);
    sized(project.current, "c2", 5);
    connectorAt(project.current, "c1", 0, 0);
    connectorAt(project.current, "c2", 50, 90);

    final before = project.current.source;
    check(project.apply(before, before.edit("c1", ["thickness" => Units.lengthMm(-1)])).isErr()
      && project.current.source == before && !project.document.canUndo, "Rejected edit changed project history");

    // Both occurrences inherit the type until one overrides it.
    edit(project, "a1", 8);
    sized(project.current, "c1", 8);
    sized(project.current, "c2", 8);
    edit(project, "c1", 6);
    sized(project.current, "c1", 6);
    sized(project.current, "c2", 8);

    final overridden = project.current.source;
    check(project.apply(overridden, overridden.reset("c1", "thickness")).unwrap(), "Reset changed nothing");
    sized(project.current, "c1", 8);
    check(project.document.undo(), "Undo refused");
    sized(project.current, "c1", 6);
    sized(project.current, "c2", 8);
    check(project.document.redo(), "Redo refused");
    sized(project.current, "c1", 8);
    check(project.document.undo(), "Second undo refused");

    // Saved HXON keeps both the shared value and the override.
    final saved = project.current.source.document.source;
    session.save();
    check(Files.readText(directory + "/spacer.part.hxon").unwrap() == publishedPart, "Edited the part template");
    check(Files.readText(directory + "/spacer-pair.assembly.hxon").unwrap() == saved, "Lost assembly edits");
    final editor = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json", null,
      {projectPath: path, configureSession: s -> RecipeSessionState.setRegistry(s, selection())});
    defer editor.dispose();
    final next = editor.session;
    final reopened = next.mechanical ?? throw Exception("Missing reopened assembly");
    sized(reopened.current, "c1", 6);
    sized(reopened.current, "c2", 8);
    connectorAt(reopened.current, "c2", 50, 90);

    // The same ID bound to other source builds that source, without disturbing the first binding.
    final deeper = part.replace("y = 20mm", "y = 30mm");
    check(deeper != part, "Fixture depth was not replaced");
    final rebound = RecipeProject("project-family-rebound", load(saved, approve(deeper)));
    defer rebound.close();
    sized(rebound.current, "c1", 6, 30);
    sized(rebound.current, "c2", 8, 30);
    final original = RecipeProject("project-family-original", load(saved, registry));
    defer original.close();
    sized(original.current, "c1", 6);
    sized(original.current, "c2", 8);

    // Saving the approved part refreshes the open assembly and keeps its shared value and override.
    final partPath = directory + "/spacer.part.hxon";
    function savePart(source:String):Null<String> {
      Files.writeText(partPath, source).unwrap();
      TabSessionController.refreshDependentAssemblies(editor, partPath);
      return next.assemblyRefreshError;
    }
    function retry():Null<String> {
      TabSessionController.retryPendingRefresh(editor);
      return next.assemblyRefreshError;
    }
    function current():RecipeProject return next.mechanical ?? throw Exception("Refresh lost the assembly");
    function refreshed(depth:Float, previous:RecipeProject, message:String):Void {
      final active = current();
      check(active != previous && next.assemblyRefreshError == null && !next.isDirty() && !active.document.canUndo,
        '$message: ${next.assemblyRefreshError}');
      check(active.current.source.document.source == saved, '$message: changed the assembly source');
      sized(active.current, "c1", 6, depth);
      sized(active.current, "c2", 8, depth);
      connectorAt(active.current, "c1", 0, 0);
      connectorAt(active.current, "c2", 50, 90);
    }

    final initial = current();
    check(savePart(deeper) == null, 'Part save did not refresh: ${next.assemblyRefreshError}');
    refreshed(30, initial, "Saved part kept stale geometry");

    // A part that lost its exposed ID keeps the previous projection, and the file stays pending.
    final kept = current();
    final missing = deeper.replace("#a1 {", "#a9 {");
    check(missing != deeper, "Fixture parameter ID was not replaced");
    final warning = savePart(missing) ?? throw Exception("Accepted a part without its exposed parameter");
    check(warning.contains("#a1") && next.assemblyRefreshError == warning, 'Unexpected warning: $warning');
    check(current() == kept && !kept.current.isClosed(), "Failed refresh replaced the assembly");
    sized(kept.current, "c1", 6, 30);
    sized(kept.current, "c2", 8, 30);
    check(retry() != null && current() == kept, "Retry accepted the broken part");
    Files.writeText(partPath, part.replace("y = 20mm", "y = 40mm")).unwrap();
    check(retry() == null, 'Retry refused the repaired part: ${next.assemblyRefreshError}');
    refreshed(40, kept, "Retry kept stale geometry");

    // Unsaved assembly edits are never discarded by a part save.
    final unsaved = current();
    edit(unsaved, "c2", 7);
    final refusal = savePart(part.replace("y = 20mm", "y = 25mm"))
      ?? throw Exception("Refreshed a dirty assembly");
    check(refusal.contains("unsaved changes"), 'Unexpected refusal: $refusal');
    check(current() == unsaved && next.isDirty() && unsaved.document.canUndo, "Refusal discarded the pending edit");
    sized(unsaved.current, "c1", 6, 40);
    sized(unsaved.current, "c2", 7, 40);
    check(unsaved.document.undo(), "Undo of the pending edit refused");
    check(retry() == null, 'Retry after undo failed: ${next.assemblyRefreshError}');
    refreshed(25, unsaved, "Retry after undo kept stale geometry");
  }
}
