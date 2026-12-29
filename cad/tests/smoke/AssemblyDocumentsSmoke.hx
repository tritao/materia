import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.AssemblyDocuments;
import materia.cad.parametric.AssemblyDocuments.AssemblyDocumentDiagnostic;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.QuantityKind;
import materia.cad.parametric.TypedProperty;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import std.reactive.Derived;

class AssemblyDocumentsSmoke {
  public static function run():Void {
    final frame = AssemblyFrames.identity();
    final limits:materia.assembly.AssemblyDefinition.AssemblyJointLimits = {
      lower: 0.0,
      upper: 100.0,
      velocity: null,
      effort: null,
      overtravel: 2.5,
      acceleration: 400.0
    };
    final original:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "document-assembly",
      definitions: [
        {id: "root-part", connectors: [{name: "mount", frame: frame}]},
        {id: "follower-part", connectors: [{name: "base", frame: frame}]}
      ],
      occurrences: [
        {id: "root", definition: "root-part", initialPose: frame},
        {id: "module", definition: "module-design", assembly: "module-design", initialPose: frame},
        {id: "follower", definition: "follower-part", initialPose: AssemblyFrames.translation(4, 5, 6)}
      ],
      joints: [
        {
          id: "slide",
          type: AssemblyJointType.Prismatic,
          role: AssemblyJointRole.Tree,
          parent: "root",
          parentConnector: "mount",
          child: "module",
          childConnector: "base",
          axis: AssemblyVector(0, 1, 0),
          limits: limits,
          defaultValue: 0
        },
        {
          id: "follow",
          type: AssemblyJointType.Prismatic,
          role: AssemblyJointRole.Tree,
          parent: "module",
          parentConnector: "tip",
          child: "follower",
          childConnector: "base",
          axis: AssemblyVector(0, 1, 0),
          limits: limits,
          defaultValue: 0
        }
      ],
      couplings: [{id: "linked", source: "slide", target: "follow", ratio: 1, offset: 0}],
      assemblies: [{
        id: "module-design",
        definitions: [{id: "body-part", connectors: [{name: "base", frame: frame}, {name: "tip", frame: frame}]}],
        occurrences: [{id: "body", definition: "body-part", initialPose: frame}],
        joints: [],
        exposedConnectors: [
          {name: "base", occurrence: "body", connector: "base"},
          {name: "tip", occurrence: "body", connector: "tip"}
        ]
      }]
    };
    original.definitions.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    original.occurrences.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    original.joints.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final document = Document();
    final root = AssemblyDocuments.fromDefinition(document, original);
    if (!AssemblyDefinitionCodec.same(AssemblyDocuments.toDefinition(root),
      original)) {
      throw "Assembly document changed the mechanical definition";
    }
    checkMembership(document, root);
    final savedText = DocumentCodec.encode(document);
    // Keep the joint and its document reference, but remove one endpoint
    // from the assembly's set of recognized occurrences.
    final damaged = DocumentCodec.decode(savedText, false, false);
    for (element in damaged.allElements()) {
      if (element.name == "follower") {
        element.setProperty(TypedProperty.text("cadkit.assembly.kind",
          "damaged"));
      }
    }
    final broken = DocumentCodec.decode(DocumentCodec.encode(damaged), false, false);
    var caught = false;
    try AssemblyDocuments.toDefinition(broken.element(root.id)) catch (problem:AssemblyDocumentDiagnostic) {
      caught = problem.code == "assembly.missing-joint-endpoint" && problem.subject == "follow";
    }
    if (!caught) throw "Damaged owned joint endpoint did not produce its diagnostic";
    broken.close();
    damaged.close();
    final cloned = DocumentCodec.decode(savedText, true, false);
    if (!AssemblyDefinitionCodec.same(AssemblyDocuments.toDefinition(cloned.element(root.id)),
      original)) {
      throw "Cloning lost assembly ownership references";
    }
    cloned.close();
    final reopened = DocumentCodec.decode(savedText, false, false);
    final loadedRoot = reopened.element(root.id);
    var rebuilt = AssemblyDocuments.toDefinition(loadedRoot);
    if (!AssemblyDefinitionCodec.same(rebuilt, original))
      throw "Saved assembly document changed the mechanical definition";
    var joints = 0;
    var couplings = 0;
    for (relationship in reopened.allRelationships()) {
      if (relationship.typeName == AssemblyDocuments.JOINT) {
        joints++;
        final idProperty = relationship.property("cadkit.assembly.id");
        if (idProperty != null && idProperty.value == "slide") {
          relationship.setProperty(TypedProperty.quantity("cadkit.assembly.defaultValue",
            QuantityKind.Scalar,
            25,
            "1"));
        }
      } else if (relationship.typeName == AssemblyDocuments.COUPLING) couplings++;
    }
    if (joints != 2 || couplings != 1) throw "Assembly relationships were not saved";
    rebuilt = AssemblyDocuments.toDefinition(loadedRoot);
    if (Math.abs(AssemblyState(rebuilt).worldPose("module/body").y - 25)
      > 1e-9) {
      throw "Editing a joint property did not change the solved pose";
    }
    final edited = DocumentCodec.decode(DocumentCodec.encode(reopened), false, false);
    final savedEdit = AssemblyDocuments.toDefinition(edited.element(root.id));
    if (Math.abs(AssemblyState(savedEdit).worldPose("module/body").y - 25)
      > 1e-9) {
      throw "The edited joint property was not saved";
    }
    edited.close();
    reopened.close();
    document.close();
  }

  static function checkMembership(document:Document, root:materia.cad.parametric.Element):Void {
    final elements = document.allElements();
    final relationships = document.allRelationships();
    final definitions = document.allDefinitions();
    final edge = relationships[0];
    final hasRoot = Derived(() -> document.findElement(root.id) == root);
    final hasEdge = Derived(() -> document.findRelationship(edge.id) == edge);
    final definitionCount = Derived(() -> document.allDefinitions().length);
    defer hasRoot.dispose();
    defer hasEdge.dispose();
    defer definitionCount.dispose();
    function checkPresent():Void {
      if (!hasRoot.value || !hasEdge.value || definitionCount.value != definitions.length)
        throw "Stale assembly membership";
    }
    checkPresent();
    if (!document.undo() || hasRoot.value || hasEdge.value || definitionCount.value != 0)
      throw "Undo did not invalidate assembly membership";
    if (elements.length == 0 || relationships.length == 0 || definitions.length == 0)
      throw "Undo changed an exported collection";
    if (!document.redo()) throw "Missing assembly redo";
    checkPresent();
    for (i in 0...elements.length) {
      if (document.elementAt(i) != elements[i]) throw "Redo changed element order";
    }
    final restored = document.allRelationships();
    for (i in 0...relationships.length) {
      if (restored[i] != relationships[i]) throw "Redo changed relationship order";
    }
    final transaction = document.beginTransaction();
    document.removeRelationship(edge.id);
    // A replacement restores the count before the next reactive read.
    document.createRelationship(edge.typeName, edge.source, edge.target);
    if (hasEdge.value) throw "Replaced relationship is still visible";
    transaction.cancel();
    checkPresent();
  }
}
