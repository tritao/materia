import CadKit;
import cadkit.ElementNames;
import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import machinekit.assembly.MachineAssembly;
import machinekit.component.MachineComponent;
import machinekit.document.MachineKitRecipes;
import machinekit.extrusion.ExtrusionAccessory;
import machinekit.extrusion.ExtrusionCatalog;
import machinekit.extrusion.ExtrusionComponents;
import machinekit.extrusion.ExtrusionLibrary;
import machinekit.extrusion.ExtrusionMember;
import machinekit.extrusion.ExtrusionProfile;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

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
    var seen:Map<String, Bool> = [];
    for (name in p.shape.elementNames(CadKit.ShapeKind.Face)) {
      check(ElementNames.isStrong(name) && !seen.exists(name), '$id has a weak or repeated face name: $name');
      seen.set(name, true);
    }
  }

  static function placed(p:Part, frame:AssemblyFrame):Part {
    var x = AssemblyFrames.transformVector(frame, 1, 0, 0), z = AssemblyFrames.transformVector(frame, 0, 0, 1);
    return p.placed(new Location(new Plane(new Vector(frame.x, frame.y, frame.z), new Vector(x.x, x.y, x.z),
      new Vector(z.x, z.y, z.z))));
  }

  static function noOverlap(a:Part, b:Part, message:String):Void {
    var common = a.intersect(b);
    var volume = common.volume();
    common.close();
    check(volume < 1e-6, message + ': overlap $volume');
  }

  static function roundTrip(component:MachineComponent):Void {
    var type = component.type;
    if (type == null) throw "Serializable component";
    checks++;
    var rebuilt = type.create(component.values());
    check(type.key(rebuilt.values()) == type.key(component.values()), "Recipe retains parameters");
  }

  static function supplierSections():Void {
    for (id in machinekit.extrusion.SupplierSectionData.ids()) {
      var profile = new ExtrusionProfile(id), info = machinekit.extrusion.SupplierSectionData.info(id);
      var metadata = ExtrusionCatalog.catalog().metadata(id);
      check(metadata.dimensionKind == machinekit.catalog.CatalogMetadata.DimensionKind.Nominal
        && metadata.conformance == machinekit.catalog.CatalogMetadata.Conformance.ExactInterface,
        "Supplier metadata identifies the nominal CAD verification scope");
      var verifiedFields = metadata.verifiedFields;
      check(metadata.source == info.cadUrl && verifiedFields != null
        && verifiedFields.contains("sectionBoundary"),
        "Provenance is per supplier row");
      var body = profile.geometry(50);
      check(Math.abs(body.volume() / 50 - info.area) < 1e-5,
        "Supplier section area matches pinned STEP baseline");
      for (face in 0...4) {
        for (slot in 0...profile.slotCount(face)) {
          var nut = ExtrusionAccessory.nut().geometry(), bracket = ExtrusionAccessory.bracket().geometry();
          var at = profile.slotFrame(face, slot, 25);
          var placedNut = placed(nut, at), placedBracket = placed(bracket, at);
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
      == machinekit.catalog.CatalogMetadata.DimensionKind.Unverified,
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
    var doc = new Document(), library = new ExtrusionLibrary(doc);
    reject(() -> {
      library.repeat();
    });
    var first = library.insert("profile:I5-1x2", 120), second = library.repeat();
    check(first.definitionId != second.definitionId, "Repeated insertions have independent definitions");
    library.changeLength(first, 240);
    check(first.resolved("length") == 240 && second.resolved("length") == 120,
      "Length changes only one occurrence");
    check(doc.undo() && first.resolved("length") == 120, "Length change supports undo");
    check(doc.redo() && first.resolved("length") == 240, "Length change supports redo");
    var saved = DocumentCodec.encode(doc), reopened = DocumentCodec.decode(saved);
    var lengths = [for (e in reopened.allElements()) if (e is cadkit.parametric.InstanceElement) e.resolved("length")];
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
    var cap = library.insert("cap:I5-1x2");
    reject(() -> {
      library.changeLength(cap, 50);
    });
    MachineKitRecipes.forget(doc);
    doc.close();
  }

  static function frameAssembly():Void {
    var frame = new ExtrusionFrame();
    var rebuilt = MachineAssembly.decode(frame.encode(), ExtrusionComponents.registry());
    check(rebuilt.components().length == 15, "Assembly saves and reloads all components");
    var poses = rebuilt.solvedPoses(), solids:Array<{id:String, solid:Part}> = [];
    for (entry in rebuilt.components()) {
      if (entry.id.contains("screw")) continue; // Semantic threads overlap tap-drill envelopes.
      var pose = poses.get(entry.id);
      if (pose == null) throw 'Missing pose for ${entry.id}';
      var original = entry.component.geometry(), solid = placed(original, pose);
      original.close();
      for (other in solids) noOverlap(solid, other.solid, entry.id + " / " + other.id);
      solids.push({id: entry.id, solid: solid});
    }
    for (entry in solids) entry.solid.close();
    var scene = materia.project.SceneArtifact.decode(ExtrusionFramePreview.preview());
    var recipeDocument = scene.recipeDocument;
    if (recipeDocument == null) throw "Example exposes editable recipes";
    checks++;
    var doc = DocumentCodec.decode(recipeDocument);
    for (entry in doc.allElements()) {
      if (entry is cadkit.parametric.InstanceElement && entry.name == "rail")
        entry.setOverride("length", 320);
    }
    var edited = materia.project.SceneArtifact.decode(ExtrusionFramePreview.preview(DocumentCodec.encode(doc)));
    var definition = edited.assemblyDefinition;
    check(definition != null && definition.occurrences.length == 15, "Edited example rebuilds");
    MachineKitRecipes.forget(doc);
    doc.close();
  }

  public static function main():Void {
    check(ExtrusionCatalog.catalog().designations().length == 62, "Six generic series plus two supplier sections");
    for (id in ExtrusionCatalog.catalog().designations()) {
      var profile = new ExtrusionProfile(id);
      var body = profile.geometry(30);
      valid(body);
      facesNamed(body, id);
      var cap = ExtrusionAccessory.cap(id), cover = cap.geometry();
      valid(cover);
      noOverlap(body, cover, id + " end cap clearance");
      cover.close();
      roundTrip(cap);
      // Linear volume scaling proves cut length doesn't change the cross-section.
      var longer = profile.geometry(60);
      check(Math.abs(longer.volume() - 2 * body.volume()) < 1e-5, "Cut length scales volume");
      longer.close();
      var member = new ExtrusionMember(id, 30, 0.4);
      roundTrip(member);
      var expected = 3;
      for (face in 0...4) {
        if (profile.isOpen(face)) expected += profile.slotCount(face);
      }
      check(member.connectors().length == expected, "Only open slots expose mounting frames");
      body.close();
    }
    for (id in ExtrusionCatalog.seriesIds()) {
      var profile = new ExtrusionProfile(id + "-2x4"), body = profile.geometry(50);
      for (thread in ExtrusionCatalog.series(id).threads) {
        var nut = ExtrusionAccessory.nut(id, thread), solid = nut.geometry();
        valid(solid);
        roundTrip(nut);
        for (face in 0...4) {
          for (slot in 0...profile.slotCount(face)) {
            var located = placed(solid, profile.slotFrame(face, slot, 25));
            noOverlap(body, located, '$id $thread face $face slot $slot nut fit');
            located.close();
          }
        }
        solid.close();
      }
      for (units in [1, 2]) {
        var bracket = ExtrusionAccessory.bracket(id, units), solid = bracket.geometry();
        valid(solid);
        roundTrip(bracket);
        // On +Y a double-width bracket straddles two adjacent slots.
        var frame = profile.slotFrame(1, 0, 25);
        if (units == 2) {
          frame = new AssemblyFrame(frame.x + profile.series.grid / 2, frame.y, frame.z, frame.qx,
            frame.qy, frame.qz, frame.qw);
        }
        var located = placed(solid, frame);
        noOverlap(body, located, '$id bracket keys fit');
        located.close();
        solid.close();
      }
      body.close();
    }
    var registry = ExtrusionComponents.registry();
    check(registry.has("machinekit.extrusion.member") && registry.has("machinekit.extrusion.end-cap"),
      "Built-in registration");
    reject(() -> {
      new ExtrusionProfile("missing");
    });
    reject(() -> {
      new ExtrusionMember("I5-1x1", Math.NaN);
    });
    reject(() -> {
      new ExtrusionMember("I5-1x1", 10, 1.1);
    });
    reject(() -> {
      new ExtrusionProfile().geometry(Math.POSITIVE_INFINITY);
    });
    reject(() -> {
      ExtrusionAccessory.nut("I5", "M8");
    });
    reject(() -> {
      ExtrusionAccessory.bracket("I5", 3);
    });
    reject(() -> {
      new ExtrusionProfile("I5-1x1-open0").slotFrame(0, 0, 5);
    });
    supplierSections();
    documentOperations();
    frameAssembly();
    println('Extrusion library: $checks checks passed');
  }
}
