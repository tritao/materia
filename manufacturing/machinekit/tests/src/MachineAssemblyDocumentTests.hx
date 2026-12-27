import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.TypedProperty;
import machinekit.assembly.MachineAssembly;
import machinekit.component.Same;
import machinekit.document.MachineAssemblyDocuments;
import machinekit.fluid.FluidManifold;
import machinekit.pneumatic.VacuumGenerator;
import machinekit.robotics.BayonetChangerMaster;
import machinekit.robotics.BayonetChangerTool;
import machinekit.robotics.EndEffector;
import machinekit.robotics.EndEffectorSet;
import machinekit.robotics.RobotFlange;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import std.wire.JsonWire;

/** Machine assemblies saved in CadKit documents: round trips, edits, undo and recipe reconciliation. */
class MachineAssemblyDocumentTests {
  public static function documentRoundTrip():Void {
    machinekit.pneumatic.PneumaticComponents.registerDefault();
    machinekit.robotics.RoboticsComponents.registerDefault();
    var assembly = new MachineAssembly();
    assembly.addComponent("manifold", new FluidManifold(Pneumatic, 2));
    assembly.addComponent("generator", new VacuumGenerator());
    assembly.connectPorts("air", "manifold", "out1", "generator", "air");
    assembly.exposePort("supply", "manifold", "input");
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var loaded = reopened.element(root.id);
    var restored = MachineAssemblyDocuments.rebuildAssembly(loaded);
    if (JsonWire.encode(assembly.describe()) != JsonWire.encode(restored.describe()))
      throw "MachineKit document changed the assembly description";
    if (restored.upstreamChain("generator",
      "air")[1] != "manifold/out1") {
      throw "MachineKit document changed the service source";
    }
    var count = 0;
    for (relationship in reopened.allRelationships()) {
      if (relationship.typeName
        == MachineAssemblyDocuments.PORT_CONNECTION) {
        count++;
        relationship.setProperty(TypedProperty.text("machinekit.assembly.fromPort", "out2"));
      }
    }
    if (count != 1) throw "Port connection was not saved as a document relationship";
    var edited = MachineAssemblyDocuments.rebuildAssembly(loaded);
    if (edited.describe().machine.portConnections[0].fromPort != "out2" || edited.upstreamChain("generator",
      "air")[1] != "manifold/out2") {
      throw "Editing a document port connection did not change the rebuilt assembly";
    }
    reopened.close();
    document.close();
  }

  public static function changerDocumentRoundTrip():Void {
    machinekit.pneumatic.PneumaticComponents.registerDefault();
    machinekit.robotics.RoboticsComponents.registerDefault();
    var set = new EndEffectorSet();
    set.addComponent("master", new BayonetChangerMaster("10.07.13.00013"));
    set.mount("master", "robot");
    set.exposePort("robotAir", "master", "airIn1");
    set.exposePort("coupledAir", "master", "airOut1");
    set.changer("bayonet", "master", "tool", [{robot: "coupledAir", tool: "air"}]);
    var tool = new EndEffector();
    tool.addComponent("half", new BayonetChangerTool("10.07.13.00018"));
    tool.addComponent("generator", new VacuumGenerator(null, Thread("G1/8-M")));
    tool.addMate("generator-mount", "fixed", "half", "payload", "generator", "mount");
    tool.connectPorts("tool-air", "half", "airOut1", "generator", "air");
    tool.mount("half", "master");
    tool.exposePort("air", "half", "airIn1");
    set.addTool("manual", tool);
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, set);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var toolConnections = 0;
    for (relationship in reopened.allRelationships()) {
      if (relationship.typeName
        == MachineAssemblyDocuments.PORT_CONNECTION
        && relationship.property("machinekit.assembly.tool") != null) {
        toolConnections++;
      }
    }
    if (toolConnections != 1) throw "Tool port connection was not saved as a scoped relationship";
    var restored = cast(MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id)), EndEffectorSet);
    if (JsonWire.encode(set.describeSet()) != JsonWire.encode(restored.describeSet())) {
      var before = set.encode(), after = restored.encode(), offset = 0;
      while (offset < before.length && offset < after.length && before.charAt(offset) == after.charAt(offset)) offset++;
      throw "EOAT set changed after document round trip at " + offset + ": " + before.substr(offset,
        150) + " versus " + after.substr(offset,
        150);
    }
    var originalLines = set.configuration("manual").billOfMaterials().lines();
    var restoredLines = restored.configuration("manual").billOfMaterials().lines();
    originalLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    restoredLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    if (!Same.bom(originalLines, restoredLines)) throw "EOAT BOM changed after document round trip";
    if (restored.configuration("manual").upstream("tool/half",
      "airOut1").port.instanceId != "robot/master") {
      throw "EOAT service path changed after document round trip";
    }
    reopened.close();
    document.close();
  }

  public static function fullEoatDocumentRoundTrip():Void {
    machinekit.pneumatic.PneumaticComponents.registerDefault();
    machinekit.robotics.RoboticsComponents.registerDefault();
    var original = eoat.EndEffectorExample.build();
    var document = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(document, original);
    var reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var restored = cast(MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id)), EndEffectorSet);
    if (JsonWire.encode(original.describe()) != JsonWire.encode(restored.describe()))
      throw "EOAT document changed the frozen description";
    for (name in ["short", "long"]) {
      var before = original.configuration(name), after = restored.configuration(name);
      var massBefore = before.massPropertiesAtMount(), massAfter = after.massPropertiesAtMount();
      MachineAssemblyDescriptionTests.close(massBefore.mass, massAfter.mass, 'EOAT $name document mass');
      if (!Same.frame(before.mountTFrame("contact").raw(),
        after.mountTFrame("contact").raw())) {
        throw 'EOAT $name document TCP changed';
      }
      var upBefore = before.upstream("tool/cup", "vacuum"), upAfter = after.upstream("tool/cup", "vacuum");
      if (upBefore.external != upAfter.external || upBefore.port.instanceId != upAfter.port.instanceId
        || upBefore.port.portName != upAfter.port.portName) {
        throw 'EOAT $name document upstream path changed';
      }
      if (!Same.strings(MachineAssemblyDescriptionTests.collisionSignature(cadbridge.EndEffectorCollision
        .pieces(before)),
        MachineAssemblyDescriptionTests.collisionSignature(cadbridge.EndEffectorCollision.pieces(after)))) {
        throw 'EOAT $name document collision pieces changed';
      }
    }
    reopened.close();
    document.close();
  }

  public static function documentEditsAndUndo():Void {
    machinekit.robotics.RoboticsComponents.registerDefault();
    var assembly = new MachineAssembly();
    assembly.addComponent("base", new RobotFlange(50));
    assembly.addComponent("slider", new RobotFlange(50));
    assembly.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", new AssemblyVector(0, 1, 0));
    var document = new Document();
    MachineAssemblyDocuments.defineAssembly(document, assembly);
    var root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    var roots = 0;
    for (element in document.allElements()) {
      var kind = element.property("cadkit.assembly.kind");
      if (kind != null && kind.value == "root") roots++;
    }
    if (roots != 1) throw "Saving twice created duplicate assembly roots";
    if (!document.undo()) throw "Saving did not create an undo step";
    if (!document.redo()) throw "Saving did not create a redo step";
    var edited = false;
    for (relationship in document.allRelationships()) {
      if (relationship.typeName == "cadkit.joint") {
        relationship.setProperty(TypedProperty.quantity("cadkit.assembly.limitUpper",
          cadkit.parametric.QuantityKind.Scalar,
          12,
          "1"));
        edited = true;
      }
    }
    if (!edited) throw "Joint was not saved as a relationship";
    var description = MachineAssemblyDocuments.describeAssembly(document.element(root.id));
    var upper = description.assembly.mechanical.joints[0].limits.upper;
    if (upper == null || upper != 12.0) throw "Typed joint limit edit was lost";
    var victim:Null<InstanceElement> = null;
    for (element in document.allElements()) {
      var id = element.property("cadkit.assembly.id");
      if (id != null && id.value == "slider") victim = cast(element, InstanceElement);
    }
    if (victim == null) throw "Assembly member is not an instance";
    var missing = false;
    try document.removeElement(victim.id) catch (error:Exception) missing =
      '$error'.contains("target of relationship");
    if (!missing) throw "Deleting a joint endpoint silently discarded a relationship";
    document.close();
    var free = new MachineAssembly();
    free.addComponent("part", new RobotFlange(50));
    var movedDocument = new Document();
    var movedRoot = MachineAssemblyDocuments.defineAssembly(movedDocument, free);
    for (element in movedDocument.allElements()) {
      var id = element.property("cadkit.assembly.id");
      if (id != null
        && id.value == "part") {
        element.setPlacement(new cadkit.parametric.Placement(new cadkit.modeling.Plane(new cadkit.modeling.Vector(25, 0,
          0),
          cadkit.modeling.Vector.X(),
          cadkit.modeling.Vector.Z())));
      }
    }
    var movedPose = MachineAssemblyDocuments.rebuildAssembly(movedRoot).solvedPoses().get("part");
    if (movedPose == null || movedPose.x != 25) throw "Moving a document instance did not move the rebuilt assembly";
    movedDocument.close();
  }

  public static function recipeAssemblyReconcile():Void {
    var oldAssembly = new MachineAssembly();
    oldAssembly.addComponent("manifold", new FluidManifold(Pneumatic, 2));
    var saved = new Document();
    MachineAssemblyDocuments.defineAssembly(saved, oldAssembly);
    var savedText = DocumentCodec.encode(saved);
    var freshAssembly = new MachineAssembly();
    freshAssembly.addComponent("manifold", new FluidManifold(Pneumatic, 3));
    var fresh = new Document();
    var root = MachineAssemblyDocuments.defineAssembly(fresh, freshAssembly);
    var diagnostics:Array<String> = [];
    machinekit.document.MachineKitRecipes.reconcileDocument(fresh, savedText, diagnostics);
    var rebuilt = MachineAssemblyDocuments.rebuildAssembly(root);
    if (rebuilt.components()[0].component.ports().length
      != 4) {
      throw "Reconciled assembly did not use current recipe inputs";
    }
    fresh.close();
    saved.close();
  }
}
