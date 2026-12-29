import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.TypedProperty;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.Same;
import materia.machine.document.MachineAssemblyDocuments;
import materia.machine.fluid.FluidManifold;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.robotics.BayonetChangerMaster;
import materia.machine.robotics.BayonetChangerTool;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorSet;
import materia.machine.robotics.RobotFlange;
import std.wire.JsonWire;

/** Machine assemblies saved in CadKit documents: round trips, edits, undo and recipe reconciliation. */
class MachineAssemblyDocumentTests {
  public static function documentRoundTrip():Void {
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final assembly = MachineAssembly();
    assembly.addComponent("manifold", FluidManifold(Pneumatic, 2));
    assembly.addComponent("generator", VacuumGenerator());
    assembly.connectPorts("air", "manifold", "out1", "generator", "air");
    assembly.exposePort("supply", "manifold", "input");
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    final reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    final loaded = reopened.element(root.id);
    final restored = MachineAssemblyDocuments.rebuildAssembly(loaded);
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
    final edited = MachineAssemblyDocuments.rebuildAssembly(loaded);
    if (edited.describe().machine.portConnections[0].fromPort != "out2" || edited.upstreamChain("generator",
      "air")[1] != "manifold/out2") {
      throw "Editing a document port connection did not change the rebuilt assembly";
    }
    reopened.close();
    document.close();
  }

  public static function changerDocumentRoundTrip():Void {
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final set = EndEffectorSet();
    set.addComponent("master", BayonetChangerMaster("10.07.13.00013"));
    set.mount("master", "robot");
    set.exposePort("robotAir", "master", "airIn1");
    set.exposePort("coupledAir", "master", "airOut1");
    set.changer("bayonet", "master", "tool", [{robot: "coupledAir", tool: "air"}]);
    final tool = EndEffector();
    tool.addComponent("half", BayonetChangerTool("10.07.13.00018"));
    tool.addComponent("generator", VacuumGenerator(null, Thread("G1/8-M")));
    tool.addMate("generator-mount", "fixed", "half", "payload", "generator", "mount");
    tool.connectPorts("tool-air", "half", "airOut1", "generator", "air");
    tool.mount("half", "master");
    tool.exposePort("air", "half", "airIn1");
    set.addTool("manual", tool);
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, set);
    final reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    var toolConnections = 0;
    for (relationship in reopened.allRelationships()) {
      if (relationship.typeName
        == MachineAssemblyDocuments.PORT_CONNECTION
        && relationship.property("machinekit.assembly.tool") != null) {
        toolConnections++;
      }
    }
    if (toolConnections != 1) throw "Tool port connection was not saved as a scoped relationship";
    final restored = cast(MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id)), EndEffectorSet);
    if (JsonWire.encode(set.describeSet()) != JsonWire.encode(restored.describeSet())) {
      final before = set.encode();
      final after = restored.encode();
      final beforeCursor = std.text.TextCursor(before);
      final afterCursor = std.text.TextCursor(after);
      var offset = 0;
      while (true) {
        final beforeAt = beforeCursor.index();
        final afterAt = afterCursor.index();
        final bc = beforeCursor.advance();
        final ac = afterCursor.advance();
        if (bc == null || ac == null || bc != ac) {
          final beforeEnd = std.text.TextCursor(before.slice(beforeAt));
          final afterEnd = std.text.TextCursor(after.slice(afterAt));
          for (_ in 0...150) {
            if (beforeEnd.advance() == null) break;
          }
          for (_ in 0...150) {
            if (afterEnd.advance() == null) break;
          }
          throw "EOAT set changed after document round trip at " + offset + ": "
            + before.slice(beforeAt).slice(before.slice(beforeAt).startIndex(), beforeEnd.index()) + " versus "
            + after.slice(afterAt).slice(after.slice(afterAt).startIndex(), afterEnd.index());
        }
        offset++;
      }
    }
    final originalLines = set.configuration("manual").billOfMaterials().lines();
    final restoredLines = restored.configuration("manual").billOfMaterials().lines();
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
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final original = eoat.EndEffectorExample.build();
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, original);
    final reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    final restored = cast(MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id)), EndEffectorSet);
    if (JsonWire.encode(original.describe()) != JsonWire.encode(restored.describe()))
      throw "EOAT document changed the frozen description";
    for (name in ["short", "long"]) {
      final before = original.configuration(name);
      final after = restored.configuration(name);
      final massBefore = before.massPropertiesAtMount();
      final massAfter = after.massPropertiesAtMount();
      MachineAssemblyDescriptionTests.close(massBefore.mass, massAfter.mass, 'EOAT $name document mass');
      if (!Same.frame(before.mountTFrame("contact").raw(),
        after.mountTFrame("contact").raw())) {
        throw 'EOAT $name document TCP changed';
      }
      final upBefore = before.upstream("tool/cup", "vacuum");
      final upAfter = after.upstream("tool/cup", "vacuum");
      if (upBefore.external != upAfter.external || upBefore.port.instanceId != upAfter.port.instanceId
        || upBefore.port.portName != upAfter.port.portName) {
        throw 'EOAT $name document upstream path changed';
      }
      if (!Same.strings(MachineAssemblyDescriptionTests.collisionSignature(materia.cadbridge.EndEffectorCollision
        .pieces(before)),
        MachineAssemblyDescriptionTests.collisionSignature(materia.cadbridge.EndEffectorCollision.pieces(after)))) {
        throw 'EOAT $name document collision pieces changed';
      }
    }
    reopened.close();
    document.close();
  }

  public static function documentEditsAndUndo():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final assembly = MachineAssembly();
    assembly.addComponent("base", RobotFlange(50));
    assembly.addComponent("slider", RobotFlange(50));
    assembly.addMateOnAxis("slide", "prismatic", "base", "face", "slider", "face", {axis: AssemblyVector(0, 1, 0)});
    final document = Document();
    MachineAssemblyDocuments.defineAssembly(document, assembly);
    final root = MachineAssemblyDocuments.defineAssembly(document, assembly);
    var roots = 0;
    for (element in document.allElements()) {
      final kind = element.property("cadkit.assembly.kind");
      if (kind != null && kind.value == "root") roots++;
    }
    if (roots != 1) throw "Saving twice created duplicate assembly roots";
    if (!document.undo()) throw "Saving did not create an undo step";
    if (!document.redo()) throw "Saving did not create a redo step";
    var edited = false;
    for (relationship in document.allRelationships()) {
      if (relationship.typeName == "cadkit.joint") {
        relationship.setProperty(TypedProperty.quantity("cadkit.assembly.limitUpper",
          materia.cad.parametric.QuantityKind.Scalar,
          12,
          "1"));
        edited = true;
      }
    }
    if (!edited) throw "Joint was not saved as a relationship";
    final description = MachineAssemblyDocuments.describeAssembly(document.element(root.id));
    final upper = description.assembly.mechanical.joints[0].limits.upper;
    if (upper == null || upper != 12.0) throw "Typed joint limit edit was lost";
    var victim:Null<InstanceElement> = null;
    for (element in document.allElements()) {
      final id = element.property("cadkit.assembly.id");
      if (id != null && id.value == "slider") victim = cast(element, InstanceElement);
    }
    if (victim == null) throw "Assembly member is not an instance";
    var missing = false;
    try document.removeElement(victim.id) catch (error:Exception) missing =
      '$error'.contains("target of relationship");
    if (!missing) throw "Deleting a joint endpoint silently discarded a relationship";
    document.close();
    final free = MachineAssembly();
    free.addComponent("part", RobotFlange(50));
    final movedDocument = Document();
    final movedRoot = MachineAssemblyDocuments.defineAssembly(movedDocument, free);
    for (element in movedDocument.allElements()) {
      final id = element.property("cadkit.assembly.id");
      if (id != null
        && id.value == "part") {
        element.setPlacement(materia.cad
          .parametric.Placement(materia.cad.modeling.Plane(materia.cad.modeling.Vector(25, 0,
          0),
          materia.cad.modeling.Vector.X(),
          materia.cad.modeling.Vector.Z())));
      }
    }
    final movedPose = MachineAssemblyDocuments.rebuildAssembly(movedRoot).solvedPoses().get("part");
    if (movedPose == null || movedPose.x != 25) throw "Moving a document instance did not move the rebuilt assembly";
    movedDocument.close();
  }

  public static function recipeAssemblyReconcile():Void {
    final oldAssembly = MachineAssembly();
    oldAssembly.addComponent("manifold", FluidManifold(Pneumatic, 2));
    final saved = Document();
    MachineAssemblyDocuments.defineAssembly(saved, oldAssembly);
    final savedText = DocumentCodec.encode(saved);
    final freshAssembly = MachineAssembly();
    freshAssembly.addComponent("manifold", FluidManifold(Pneumatic, 3));
    final fresh = Document();
    final root = MachineAssemblyDocuments.defineAssembly(fresh, freshAssembly);
    final diagnostics:Array<String> = [];
    materia.machine.document.MachineKitRecipes.reconcileDocument(fresh, savedText, diagnostics);
    final rebuilt = MachineAssemblyDocuments.rebuildAssembly(root);
    if (rebuilt.components()[0].component.ports().length
      != 4) {
      throw "Reconciled assembly did not use current recipe inputs";
    }
    fresh.close();
    saved.close();
  }
}
