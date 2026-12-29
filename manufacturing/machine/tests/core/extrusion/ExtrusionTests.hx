import CadKit;
import ExtrusionFrame;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.ElementNames;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.document.MachineKitRecipes;
import materia.machine.extrusion.ExtrusionAccessory;
import materia.machine.extrusion.ExtrusionCatalog;
import materia.machine.extrusion.ExtrusionComponents;
import materia.machine.extrusion.ExtrusionLibrary;
import materia.machine.extrusion.ExtrusionMember;
import materia.machine.extrusion.ExtrusionProfile;

class ExtrusionTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
    checks++;
  }

  static function reject(fn:() -> Void):Void {
    var rejected = false;
    try fn() catch (_:Exception) rejected = true;
    check(rejected, "Expected invalid input rejection");
  }

  static function valid(p:Part):Void {
    check(CadKit.shapeValidChecked(p.shape.borrowHandle()) != 0, "Valid OCCT solid");
    check(p.volume() > 0, "Positive volume");
    check(p.shape.subshapeCount(CadKit.ShapeKind.Solid) == 1, "One connected solid");
  }

  /** A mate or a selection finds a face again by its name, so no two may share one and none may be weak. */
  static function facesNamed(p:Part, id:String):Void {
    final seen:Map<String, Bool> = [];
    for (name in p.shape.elementNames(CadKit.ShapeKind.Face)) {
      check(ElementNames.isStrong(name) && !seen.exists(name), '$id has a weak or repeated face name: $name');
      seen.set(name, true);
    }
  }

  static function placed(p:Part, frame:AssemblyFrame):Part {
    final x = AssemblyFrames.transformVector(frame, 1, 0, 0);
    final z = AssemblyFrames.transformVector(frame, 0, 0, 1);
    return p.placed(Location(Plane(Vector(frame.x, frame.y, frame.z), Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z))));
  }

  static function noOverlap(a:Part, b:Part, message:String):Void {
    final common = a.intersect(b);
    final volume = common.volume();
    common.close();
    check(volume < 1e-6, message + ': overlap $volume');
  }

  static function roundTrip(component:MachineComponent):Void {
    final type = component.type;
    if (type == null) throw "Serializable component";
    checks++;
    final rebuilt = type.create(component.values());
    check(type.key(rebuilt.values()) == type.key(component.values()), "Recipe retains parameters");
  }

  static function supplierSections():Void {
    for (id in materia.machine.extrusion.SupplierSectionData.ids()) {
      final profile = ExtrusionProfile(id);
      final info = materia.machine.extrusion.SupplierSectionData.info(id);
      final metadata = ExtrusionCatalog.catalog().metadata(id);
      check(metadata.dimensionKind == materia.machine.catalog.CatalogMetadata.DimensionKind.Nominal
        && metadata.conformance == materia.machine.catalog.CatalogMetadata.Conformance.ExactInterface,
        "Supplier metadata identifies the nominal CAD verification scope");
      final verifiedFields = metadata.verifiedFields;
      check(metadata.source == info.cadUrl && verifiedFields != null
        && verifiedFields.contains("sectionBoundary"),
        "Provenance is per supplier row");
      final body = profile.geometry(50);
      check(Math.abs(body.volume() / 50 - info.area) < 1e-5,
        "Supplier section area matches pinned STEP baseline");
      for (face in 0...4) {
        for (slot in 0...profile.slotCount(face)) {
          final nut = ExtrusionAccessory.nut().geometry();
          final bracket = ExtrusionAccessory.bracket().geometry();
          final at = profile.slotFrame(face, slot, 25);
          final placedNut = placed(nut, at);
          final placedBracket = placed(bracket, at);
          noOverlap(body, placedNut, id + " supplier slot nut fit");
          noOverlap(body, placedBracket, id + " supplier bracket key fit");
          placedNut.close();
          placedBracket.close();
          nut.close();
          bracket.close();
        }
      }
      body.close();
    }
    check(ExtrusionCatalog.catalog().metadata("B6-1x1").dimensionKind
      == materia.machine.catalog.CatalogMetadata.DimensionKind.Unverified,
      "Unsourced generic rows remain unverified");
    check(ExtrusionLibrary.search("motedis", null, "profile").length == 2,
      "Supplier sections can be found by source name");
  }

  static function documentOperations():Void {
    check(ExtrusionLibrary.search().length == 157, "Complete searchable catalog");
    check(ExtrusionLibrary.search("40x80 slot 8", "I8", "profile").length == 1,
      "Search combines all words and filters");
    check(ExtrusionLibrary.search("nut m6", "B8", "nut").length == 1, "Search thread and series");
    check(ExtrusionLibrary.search("type-i", "B6").length == 0, "System distinction");
    final doc = Document();
    final library = ExtrusionLibrary(doc);
    reject(() -> {
      library.repeat();
    });
    final first = library.insert("profile:I5-1x2", 120);
    final second = library.repeat();
    check(first.definitionId != second.definitionId, "Repeated insertions have independent definitions");
    library.changeLength(first, 240);
    check(first.resolved("length") == 240 && second.resolved("length") == 120,
      "Length changes only one occurrence");
    check(doc.undo() && first.resolved("length") == 120, "Length change supports undo");
    check(doc.redo() && first.resolved("length") == 240, "Length change supports redo");
    final saved = DocumentCodec.encode(doc);
    final reopened = DocumentCodec.decode(saved);
    final lengths =
      [for (e in reopened.allElements()) if (e is materia.cad.parametric.InstanceElement) e.resolved("length")];
    check(lengths.length == 2 && lengths.contains(240) && lengths.contains(120),
      "Saved lengths survive reopening");
    MachineKitRecipes.forget(reopened);
    reopened.close();
    check(doc.undo() && doc.undo(), "Undo edit and repeated insertion");
    check(doc.allElements().length == 1 && doc.allDefinitions().length == 1,
      "Insertion undo removes occurrence and definition");
    reject(() -> {
      library.changeLength(first, 0);
    });
    final cap = library.insert("cap:I5-1x2");
    reject(() -> {
      library.changeLength(cap, 50);
    });
    MachineKitRecipes.forget(doc);
    doc.close();
  }

  static function frameAssembly():Void {
    final frame = ExtrusionFrame();
    final rebuilt = MachineAssembly.decode(frame.encode(), ExtrusionComponents.registry());
    check(rebuilt.components().length == 15, "Assembly saves and reloads all components");
    final poses = rebuilt.solvedPoses();
    final solids:Array<{id:String, solid:Part}> = [];
    for (entry in rebuilt.components()) {
      if (entry.id.contains("screw")) continue; // Semantic threads overlap tap-drill envelopes.
      final pose = poses.get(entry.id);
      if (pose == null) throw 'Missing pose for ${entry.id}';
      final original = entry.component.geometry();
      final solid = placed(original, pose);
      original.close();
      for (other in solids) noOverlap(solid, other.solid, entry.id + " / " + other.id);
      solids.push({id: entry.id, solid: solid});
    }
    for (entry in solids) entry.solid.close();
    final scene = materia.project.SceneArtifact.decode(ExtrusionFramePreview.preview());
    final recipeDocument = scene.recipeDocument;
    if (recipeDocument == null) throw "Example exposes editable recipes";
    checks++;
    final doc = DocumentCodec.decode(recipeDocument);
    for (entry in doc.allElements()) {
      if (entry is materia.cad.parametric.InstanceElement && entry.name == "rail")
        entry.setOverride("length", 320);
    }
    final edited = materia.project.SceneArtifact.decode(ExtrusionFramePreview.preview(DocumentCodec.encode(doc)));
    final definition = edited.assemblyDefinition;
    check(definition != null && definition.occurrences.length == 15, "Edited example rebuilds");
    MachineKitRecipes.forget(doc);
    doc.close();
  }

  public static function main():Void {
    check(ExtrusionCatalog.catalog().designations().length == 62, "Six generic series plus two supplier sections");
    for (id in ExtrusionCatalog.catalog().designations()) {
      final profile = ExtrusionProfile(id);
      final body = profile.geometry(30);
      valid(body);
      facesNamed(body, id);
      final cap = ExtrusionAccessory.cap(id);
      final cover = cap.geometry();
      valid(cover);
      noOverlap(body, cover, id + " end cap clearance");
      cover.close();
      roundTrip(cap);
      // Linear volume scaling proves cut length doesn't change the cross-section.
      final longer = profile.geometry(60);
      check(Math.abs(longer.volume() - 2 * body.volume()) < 1e-5, "Cut length scales volume");
      longer.close();
      final member = ExtrusionMember(id, 30, 0.4);
      roundTrip(member);
      var expected = 3;
      for (face in 0...4) {
        if (profile.isOpen(face)) expected += profile.slotCount(face);
      }
      check(member.connectors().length == expected, "Only open slots expose mounting frames");
      body.close();
    }
    for (id in ExtrusionCatalog.seriesIds()) {
      final profile = ExtrusionProfile(id + "-2x4");
      final body = profile.geometry(50);
      for (thread in ExtrusionCatalog.series(id).threads) {
        final nut = ExtrusionAccessory.nut(id, thread);
        final solid = nut.geometry();
        valid(solid);
        roundTrip(nut);
        for (face in 0...4) {
          for (slot in 0...profile.slotCount(face)) {
            final located = placed(solid, profile.slotFrame(face, slot, 25));
            noOverlap(body, located, '$id $thread face $face slot $slot nut fit');
            located.close();
          }
        }
        solid.close();
      }
      for (units in [1, 2]) {
        final bracket = ExtrusionAccessory.bracket(id, units);
        final solid = bracket.geometry();
        valid(solid);
        roundTrip(bracket);
        // On +Y a double-width bracket straddles two adjacent slots.
        var frame = profile.slotFrame(1, 0, 25);
        if (units == 2) {
          frame = AssemblyFrame(frame.x + profile.series.grid / 2, frame.y, frame.z, frame.qx,
            frame.qy, frame.qz, frame.qw);
        }
        final located = placed(solid, frame);
        noOverlap(body, located, '$id bracket keys fit');
        located.close();
        solid.close();
      }
      body.close();
    }
    final registry = ExtrusionComponents.registry();
    check(registry.has("machinekit.extrusion.member") && registry.has("machinekit.extrusion.end-cap"),
      "Built-in registration");
    reject(() -> {
      ExtrusionProfile("missing");
    });
    reject(() -> {
      ExtrusionMember("I5-1x1", Math.NaN);
    });
    reject(() -> {
      ExtrusionMember("I5-1x1", 10, 1.1);
    });
    reject(() -> {
      ExtrusionProfile().geometry(Math.POSITIVE_INFINITY);
    });
    reject(() -> {
      ExtrusionAccessory.nut("I5", "M8");
    });
    reject(() -> {
      ExtrusionAccessory.bracket("I5", 3);
    });
    reject(() -> {
      ExtrusionProfile("I5-1x1-open0").slotFrame(0, 0, 5);
    });
    supplierSections();
    documentOperations();
    frameAssembly();
    println('Extrusion library: $checks checks passed');
  }
}
