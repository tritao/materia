import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Definition;
import materia.cad.parametric.DefinitionConnectorEvaluator;
import materia.cad.parametric.DefinitionEvaluator;
import materia.cad.parametric.DefinitionEvaluatorRegistry;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DefinitionOutput;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.LevelElement;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.Placement;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.DatumSketchFeature;
import materia.cad.parametric.features.DefinitionOutputFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.LevelExtrudeFeature;
import materia.cad.parametric.features.SketchFeature;
import std.json.Json;

private class FailingElementFeature extends Feature {
  public function new() super();

  override public function evaluate(context:EvaluationContext):EvaluationResult throw "intentional element output failure";
}

private class CountingBoxFeature extends BlockFeature {
  public var evaluations:Int;

  public function new() {
    super(2, 3, 4, [BlockFeature.MIN, BlockFeature.MIN, BlockFeature.MIN]);
    evaluations = 0;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    evaluations++;
    return EvaluationResult.fromShape(Shape.box(x.value, y.value, z.value));
  }
}

private class TestBoxDefinitionEvaluator implements DefinitionEvaluator {
  public function new() {}

  public function evaluate(definition:Definition, instance:materia.cad.parametric.InstanceElement,
      output:String):Shape {
    if (output != "body") throw ParametricError("unsupported test box output: " + output);
    final width = instance.resolved("width");
    final height = instance.resolved("height");
    final depth = instance.resolved("depth");
    if (width <= 0 || height <= 0 || depth <= 0) throw ParametricError("test box dimensions must be positive");
    return Shape.box(width, height, depth);
  }
}

private class TypedConnectorEvaluator implements DefinitionEvaluator implements DefinitionConnectorEvaluator {
  public function new() {}
  public function connectorNames(definition:Definition,
      instance:materia.cad.parametric.InstanceElement):Array<String> return ["mount"];

  public function evaluate(definition:Definition, instance:materia.cad.parametric.InstanceElement,
      output:String):Shape {
    if (output != "body") throw ParametricError("unexpected geometry output");
    return Shape.box(instance.resolved("width"), 2, 3);
  }

  public function connector(definition:Definition,
      instance:materia.cad.parametric.InstanceElement, output:String):Placement {
    if (output != "mount") throw ParametricError("unexpected connector output");
    return Placement(Plane(Vector(0, 0, instance.resolved("width")), Vector.X(), Vector.Z()));
  }
}

class ElementSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "expected feature shape";
    return shape;
  }

  static function near(value:Float,
      expected:Float):Void check(Math.abs(value - expected) < 1e-6 * Math.max(1, Math.abs(expected)),
    'expected $expected, got $value');

  public static function run():Void {
    typedDefinitions();
    final emptyDocument = Document();
    final emptyReload = DocumentCodec.decode(DocumentCodec.encode(emptyDocument));
    check(emptyReload.featureCount() == 0 && emptyReload.elementCount() == 0
      && emptyReload.outputFeatureOrNull() == null,
      "empty documents round-trip without a primary output");
    emptyReload.close();
    emptyDocument.close();

    final datumOnlyDocument = Document();
    final datumOnlyRoot = datumOnlyDocument.createLevel("Root", 500);
    final datumOnlyChild = datumOnlyDocument.createLevel("Upper",
      750,
      25,
      ElementReference(datumOnlyDocument.id, datumOnlyRoot.id));
    datumOnlyDocument.createReferencePlane("Grid A", Plane(Vector(10, 0, 0), Vector.X(), Vector.Z()));
    final datumOnlyReload = DocumentCodec.decode(DocumentCodec.encode(datumOnlyDocument));
    check(datumOnlyReload.featureCount() == 0
      && datumOnlyReload.elementCount() == 3 && datumOnlyReload.elementAt(1).id.value == datumOnlyChild.id.value
      && datumOnlyReload.outputFeatureOrNull() == null,
      "datum-only documents round-trip without a primary output");
    near(datumOnlyReload.levelElevation(ElementReference(datumOnlyReload.id, datumOnlyReload.elementAt(1).id)),
      1275);
    datumOnlyReload.close();
    datumOnlyDocument.close();

    final document = Document();
    final box = document.add(BlockFeature.corner(10, 20, 30));
    final first = document.createElement("First wall", box);
    final second = document.createElement("Second wall", box);
    check(document.elementCount() == 2, "element registry count");
    check(first.id.value != second.id.value, "new elements receive distinct identities");
    check(document.element(first.id) == first && first.output == box, "element lookup preserves output references");
    final firstId = first.id.value;
    first.rename("North wall");
    check(first.name == "North wall" && document.undo(), "element rename is undoable");
    check(first.name == "First wall" && first.id.value == firstId, "rename undo preserves element identity");
    check(document.redo() && first.name == "North wall", "element rename is redoable");

    final copy = document.duplicateElement(first, "North wall copy");
    check(copy.id.value != first.id.value && copy.output == first.output, "duplicating creates a new element identity");
    check(document.undo() && document.findElement(copy.id) == null, "element creation undo removes the record");
    check(document.redo() && document.findElement(copy.id) == copy, "element creation redo restores the same identity");

    final reference = ElementReference(document.id, second.id);
    document.removeElement(second.id);
    check(reference.state(document) == ElementReference.UnresolvedElement,
      "removed element references are explicitly unresolved");
    var failed = false;
    try document.installElement("Reused identity", box, second.id) catch (_:Exception) failed = true;
    check(failed && reference.state(document) == ElementReference.UnresolvedElement,
      "removed element identities remain reserved");
    check(document.undo()
      && reference.state(document) == ElementReference.Resolved && document.element(reference.elementId) == second,
      "removal undo restores the referenced identity");

    final replacement = document.add(BlockFeature.corner(5, 5, 5));
    first.setOutput(replacement);
    check(first.id.value == firstId && first.output == replacement, "output replacement preserves element identity");
    check(document.undo() && first.output == box, "output replacement is undoable");

    document.setOutput(box);
    document.recompute();
    final stableVolume = first.shape().volume();
    final failing = document.add(FailingElementFeature());
    first.setOutput(failing);
    failed = false;
    try document.recompute() catch (_:Exception) failed = true;
    check(failed && first.shape().volume() == stableVolume, "failed recompute preserves committed element geometry");

    final transaction = document.beginTransaction();
    final transient = document.createElement("Transient", box);
    transient.rename("Renamed transient");
    transaction.cancel();
    check(document.findElement(transient.id) == null, "transaction cancellation restores the element registry");

    final otherDocument = Document();
    final otherBox = otherDocument.add(BlockFeature.corner(1, 1, 1));
    failed = false;
    try document.createElement("Foreign", otherBox) catch (_:Exception) failed = true;
    check(failed, "cross-document element outputs are rejected");
    otherDocument.close();
    document.close();

    final persisted = Document();
    final persistedBox = persisted.add(BlockFeature.corner(12, 13, 14));
    final persistedElement = persisted.createElement("Persisted wall", persistedBox);
    persisted.setOutput(persistedBox);
    persisted.recompute();
    final level = persisted.createLevel("Level 1", 3000);
    final plane = persisted.createReferencePlane("Grid A", Plane(Vector(0, 0, 0), Vector.X(), Vector.Z()));
    plane.setPlane(Plane(Vector(5, 0, 0), Vector.X(), Vector.Z()));
    check(persisted.undo() && plane.plane.origin.x == 0, "reference-plane edits are transactional");
    level.setElevation(3.5, "m");
    check(level.elevation == 3500 && persisted.undo() && level.elevation == 3000, "level edits are transactional");
    final encoded = DocumentCodec.encode(persisted);
    final opened = DocumentCodec.decode(encoded);
    check(opened.id.value == persisted.id.value, "opening preserves document identity");
    check(opened.elementCount() == 3 && opened.elementAt(0).id.value == persistedElement.id.value,
      "opening preserves element identity");
    check(opened.elementAt(0).shape().volume() == persistedElement.shape().volume(), "element output survives reload");
    check(opened.elementAt(1).kind == "level" && opened.elementAt(2).id.value == plane.id.value,
      "geometry-free datums survive reload");
    final cloned = DocumentCodec.decode(encoded, true);
    check(cloned.id.value != persisted.id.value && cloned.elementAt(0).id.value == persistedElement.id.value,
      "cloning assigns a document identity distinct from opening");

    final parsedDoc = Json.parse(encoded).unwrap().asObject();
    if (parsedDoc == null) throw "Expected document JSON object";
    final unsupportedVersion = std.json.JsonValue.Object(std.json.JsonObject.of([
      for (entry in parsedDoc) std.json.JsonField(entry.name,
        entry.name == "version" ? std.json.JsonValue.Integer(std.Int64.ofInt(99)) : entry.value)
    ]));
    failed = false;
    try DocumentCodec.decode(Json.print(unsupportedVersion)) catch (_:Exception) failed = true;
    check(failed, "unsupported document versions are rejected");
    final duplicateIds = std.json.JsonValue.Object(std.json.JsonObject
      .of([for (entry in parsedDoc) std.json.JsonField(entry.name, entry.name == "elements" ? {
        final elems = (entry.value.asList() ?? []).copy();
        elems.push(DocumentCodec.toJsonValue({
          id: persistedElement.id.value,
          name: "Duplicate",
          output: persistedBox.id.toInt()
        }));
        std.json.JsonValue.List(elems);
      } : entry.value)]));
    failed = false;
    try DocumentCodec.decode(Json.print(duplicateIds)) catch (_:Exception) failed = true;
    check(failed, "duplicate persisted element IDs are rejected");
    final dangling = std.json.JsonValue.Object(std.json.JsonObject
      .of([for (entry in parsedDoc) std.json.JsonField(entry.name, entry.name == "elements" ? {
        final elems = entry.value.asList() ?? [];
        final updated:Array<std.json.JsonValue> = [];
        for (i in 0...elems.length) {
          if (i == 0) {
            final firstObj = elems[i].asObject();
            updated.push(firstObj == null ? elems[i] : std.json.JsonValue.Object(std.json.JsonObject.of([
              for (f in firstObj) std.json.JsonField(f.name,
                f.name == "output" ? std.json.JsonValue.Integer(std.Int64.ofInt(9999)) : f.value)
            ])));
          } else {
            updated.push(elems[i]);
          }
        }
        std.json.JsonValue.List(updated);
      } : entry.value)]));
    failed = false;
    try DocumentCodec.decode(Json.print(dangling)) catch (_:Exception) failed = true;
    check(failed, "dangling persisted element outputs are rejected");

    cloned.close();
    opened.close();
    persisted.close();

    final building = PersistentBuildingModel();
    check(building.walls.length == 4 && building.document.elementCount() == 5,
      "building example exposes five independent elements");
    final wallIdentity = building.walls[0].id.value;
    building.resizeWall(0, 7500);
    check(building.walls[0].id.value == wallIdentity, "geometry regeneration preserves wall identity");
    final duplicateWall = building.duplicateWall(0, "North wall copy");
    check(duplicateWall.id.value != wallIdentity, "building wall duplication creates a new identity");
    final restoredBuilding = DocumentCodec.decode(DocumentCodec.encode(building.document));
    check(restoredBuilding.elementCount() == 6 && restoredBuilding.elementAt(0).id.value == wallIdentity,
      "building identities survive save and reload");
    restoredBuilding.close();
    building.close();

    final datumDocument = Document();
    final baseLevel = datumDocument.createLevel("Base", 0);
    final topLevel = datumDocument.createLevel("Top", 3000);
    final baseRef = ElementReference(datumDocument.id, baseLevel.id);
    final topRef = ElementReference(datumDocument.id, topLevel.id);
    check(baseRef.state(datumDocument, "reference-plane") == ElementReference.IncompatibleKind,
      "datum kind mismatch is explicit");
    final profile = datumDocument.add(SketchFeature("rectangle", 10, 20));
    final between = datumDocument.add(LevelExtrudeFeature(profile, baseRef, topRef));
    datumDocument.setOutput(between);
    datumDocument.recompute();
    near(shapeOf(between).volume(), 600000);
    topLevel.setElevation(4000);
    datumDocument.recompute();
    near(shapeOf(between).volume(), 800000);
    final committed = between.currentShape();
    topLevel.setElevation(-10);
    failed = false;
    try datumDocument.recompute() catch (_:Exception) failed = true;
    check(failed && between.currentShape() == committed, "crossed levels preserve committed geometry");
    check(datumDocument.undo(), "crossed level undo");
    datumDocument.recompute();
    failed = false;
    try datumDocument.removeElement(topLevel.id) catch (_:Exception) failed = true;
    check(failed && topRef.state(datumDocument) == ElementReference.Resolved,
      "deleting a level referenced by a feature is rejected");
    final datumReload = DocumentCodec.decode(DocumentCodec.encode(datumDocument));
    near(datumReload.result().volume(), 800000);
    datumReload.close();
    datumDocument.close();

    final relativeDocument = Document();
    final rootLevel = relativeDocument.createLevel("Root", 1000);
    final relativeLevel = relativeDocument.createLevel("Relative",
      200,
      0,
      ElementReference(relativeDocument.id, rootLevel.id));
    final relativeSketch = relativeDocument.add(DatumSketchFeature("rectangle",
      10,
      20,
      ElementReference(relativeDocument.id, relativeLevel.id)));
    final relativeExtrude = relativeDocument.add(ExtrudeFeature(relativeSketch, 0, 0, 5));
    final unrelatedFeature = relativeDocument.add(CountingBoxFeature());
    relativeDocument.setOutput(relativeExtrude);
    relativeDocument.recompute();
    near(shapeOf(relativeExtrude).bounds().get_min().get_z(), 1200);
    check(unrelatedFeature.evaluations == 1, "unrelated feature evaluates once initially");
    rootLevel.setElevation(1500);
    check(relativeSketch.dirty && relativeExtrude.dirty,
      "ancestor datum changes invalidate dependent features transitively");
    relativeDocument.recompute();
    near(shapeOf(relativeExtrude).bounds().get_min().get_z(), 1700);
    check(unrelatedFeature.evaluations == 1, "unrelated feature remains unevaluated after datum change");
    final batched = relativeDocument.beginTransaction();
    relativeDocument.batchInvalidations(() -> {
      rootLevel.setElevation(1600);
      rootLevel.setElevation(1800);
    });
    check(relativeSketch.dirty && relativeExtrude.dirty, "batched datum changes reach indirect dependents");
    relativeDocument.recompute();
    near(relativeDocument.result().bounds().get_min().get_z(), 2000);
    check(unrelatedFeature.evaluations == 1, "batch preserves unrelated outputs");
    batched.cancel();
    relativeDocument.recompute();
    near(relativeDocument.result().bounds().get_min().get_z(), 1700);
    final rejected = relativeDocument.beginTransaction();
    failed = false;
    try relativeDocument.batchInvalidations(() -> {
      rootLevel.setElevation(1900);
      relativeDocument.recompute();
    }) catch (_:Exception) failed = true;
    check(failed && relativeExtrude.dirty, "failed batch drains invalidations and rejects early recompute");
    rejected.cancel();
    relativeDocument.recompute();
    near(relativeDocument.result().bounds().get_min().get_z(), 1700);
    final externalDocument = Document();
    final externalLevel = externalDocument.createLevel("External", 900);
    final externalSketch = relativeDocument.add(DatumSketchFeature("rectangle",
      5,
      5,
      ElementReference(externalDocument.id, externalLevel.id)));
    externalSketch.restoreActive(false);
    final relativeClone = DocumentCodec.decode(DocumentCodec.encode(relativeDocument), true);
    final clonedRoot = cast(relativeClone.elementAt(0), LevelElement);
    final clonedRelativeLevel = cast(relativeClone.elementAt(1), LevelElement);
    final clonedSketch = cast(relativeClone.featureAt(0), DatumSketchFeature);
    final clonedExternalSketch = cast(relativeClone.featureAt(externalSketch.id.toInt() - 1), DatumSketchFeature);
    final clonedRelativeParent = clonedRelativeLevel.relativeTo;
    check(relativeClone.id.value != relativeDocument.id.value
      && clonedSketch.datum.documentId.value == relativeClone.id.value
      && clonedRelativeParent != null && clonedRelativeParent.documentId.value == relativeClone.id.value,
      "cloning remaps internal datum references to the clone");
    check(clonedExternalSketch.datum.documentId.value == externalDocument.id.value,
      "cloning preserves external datum reference identities");
    near(relativeClone.result().bounds().get_min().get_z(), 1700);
    clonedRoot.setElevation(1600);
    relativeClone.recompute();
    near(relativeClone.result().bounds().get_min().get_z(), 1800);
    near(relativeDocument.result().bounds().get_min().get_z(), 1700);
    relativeClone.close();
    externalDocument.close();
    relativeDocument.close();

    final twoLevel = TwoLevelDatumBuilding();
    final wallId = twoLevel.walls[0].id.value;
    final oldRoofZ = twoLevel.roof.shape().bounds().get_max().get_z();
    twoLevel.setUpper(3500);
    check(twoLevel.walls[0].id.value == wallId && twoLevel.roof.shape().bounds().get_max().get_z() > oldRoofZ,
      "level edit updates walls and roof placement");
    final loadedTwoLevel = DocumentCodec.decode(DocumentCodec.encode(twoLevel.document));
    check(loadedTwoLevel.elementCount() == 8, "two-level building datums and geometry survive reload");
    loadedTwoLevel.close();
    twoLevel.close();

    final hierarchy = Document();
    final parentFeature = hierarchy.add(BlockFeature.corner(2, 2, 2));
    final childFeature = hierarchy.add(BlockFeature.corner(1, 1, 1));
    final otherFeature = hierarchy.add(BlockFeature.corner(2, 2, 2));
    final parentElement = hierarchy.createElement("Parent", parentFeature);
    final childElement = hierarchy.createElement("Child", childFeature);
    final otherParent = hierarchy.createElement("Other parent", otherFeature);
    hierarchy.setOutput(childFeature);
    hierarchy.recompute();
    parentElement.setPlacement(Placement(Plane(Vector(10, 0, 0), Vector.X(), Vector.Z())));
    childElement.setPlacement(Placement(Plane(Vector(2, 0, 0), Vector.X(), Vector.Z())));
    childElement.reparent(ElementReference(hierarchy.id, parentElement.id), false);
    near(childElement.shape().bounds().get_min().get_x(), 12);
    check(!childFeature.dirty, "placement changes do not rebuild local geometry");
    parentElement.setPlacement(Placement(Plane(Vector(20, 0, 0), Vector.X(), Vector.Z())));
    near(childElement.shape().bounds().get_min().get_x(), 22);
    otherParent.setPlacement(Placement(Plane(Vector(100, 0, 0), Vector.X(), Vector.Z())));
    childElement.reparent(ElementReference(hierarchy.id, otherParent.id), true);
    near(childElement.shape().bounds().get_min().get_x(), 22);
    check(hierarchy.undo(), "reparent undo");
    near(childElement.shape().bounds().get_min().get_x(), 22);
    check(hierarchy.redo(), "reparent redo");
    failed = false;
    try otherParent.reparent(ElementReference(hierarchy.id,
      childElement.id), false) catch (_:Exception) failed = true;
    check(failed, "placement parent cycles are rejected");
    failed = false;
    try hierarchy.removeElement(otherParent.id) catch (_:Exception) failed = true;
    check(failed, "deleting a referenced placement parent is rejected");
    childElement.reparent(null, true);
    near(childElement.shape().bounds().get_min().get_x(), 22);
    hierarchy.removeElement(otherParent.id);
    near(childElement.shape().bounds().get_min().get_x(), 22);
    check(hierarchy.undo(), "placement parent deletion undo");
    check(hierarchy.redo(), "placement parent deletion redo");
    final restoredHierarchy = DocumentCodec.decode(DocumentCodec.encode(hierarchy));
    near(restoredHierarchy.elementAt(1).shape().bounds().get_min().get_x(), 22);
    restoredHierarchy.close();
    hierarchy.close();

    DefinitionEvaluatorRegistry.register("cadkit.test.box", TestBoxDefinitionEvaluator());
    final parts = Document();
    final definition = parts.createDefinition("Box",
      "cadkit.test.box",
      [
        DefinitionInput("width", ParameterKind.Length, "mm", 10),
        DefinitionInput("height", ParameterKind.Length, "mm", 20),
        DefinitionInput("depth", ParameterKind.Length, "mm", 30)
      ],
      [DefinitionOutput("body", DefinitionOutput.Geometry)]);
    final firstPart = parts.createInstance("Box A", definition);
    final secondPart = parts.createInstance("Box B", definition);
    check(parts.definitionEvaluationCount == 1, "identical instances share registered recipe evaluation");
    final oldVolume = firstPart.shape().volume();
    definition.setDefault("width", 12);
    check(firstPart.shape().volume() != oldVolume && firstPart.shape().volume() == secondPart.shape().volume(),
      "shared definition default edit updates instances");
    secondPart.setOverride("width", 14);
    check(secondPart.shape().volume() != firstPart.shape().volume(), "instance override is independent");
    final evaluations = parts.definitionEvaluationCount;
    secondPart.setPlacement(Placement(Plane(Vector(6000, 0, 0), Vector.X(), Vector.Z())));
    check(parts.definitionEvaluationCount == evaluations, "instance movement reuses local geometry");
    secondPart.removeOverride("width");
    check(secondPart.shape().volume() == firstPart.shape().volume(), "override removal restores inheritance");
    check(parts.undo() && secondPart.overrideValue("width") != null, "override removal undo");
    check(parts.redo() && secondPart.overrideValue("width") == null, "override removal redo");
    final duplicateInstance = parts.duplicateInstance(firstPart, "Box copy");
    check(duplicateInstance.id.value != firstPart.id.value, "instance duplication assigns a new identity");
    final instanceOutput = parts.add(DefinitionOutputFeature(ElementReference(parts.id, firstPart.id), "body"));
    parts.setOutput(instanceOutput);
    parts.recompute();
    failed = false;
    try parts.removeElement(firstPart.id) catch (_:Exception) failed = true;
    check(failed && !instanceOutput.dirty, "deleting an instance referenced by a feature is rejected");
    parts.recompute();
    check(!instanceOutput.dirty, "rejected deletion leaves the referenced output current");
    final committedPart = firstPart.shape();
    failed = false;
    try definition.setDefault("width", -1) catch (_:Exception) failed = true;
    check(failed && firstPart.shape() == committedPart, "failed definition edit preserves committed instances");
    final loadedParts = DocumentCodec.decode(DocumentCodec.encode(parts));
    check(loadedParts.allDefinitions().length == 1 && loadedParts.elementAt(0).id.value == firstPart.id.value,
      "definition and instance identities survive reload");
    loadedParts.close();
    parts.close();

    final graph = Document();
    final graphBody = graph.add(BlockFeature.corner(10, 20, 30));
    final graphOpening = graph.add(CylinderAlongFeature.upZ(2, 10));
    graph.defineTypedParameter("body.width", 10, ParameterKind.Length, "mm").bind(graphBody.x);
    graph.defineTypedParameter("body.depth", 20, ParameterKind.Length, "mm").bind(graphBody.y);
    graph.defineTypedParameter("body.height", 30, ParameterKind.Length, "mm").bind(graphBody.z);
    graph.defineTypedParameter("opening.radius", 2, ParameterKind.Length, "mm").bind(graphOpening.radius);
    graph.defineTypedParameter("opening.height", 10, ParameterKind.Length, "mm").bind(graphOpening.to);
    final reusable = Document();
    final inputBindings = Map<String, String>();
    inputBindings.set("width", "body.width");
    inputBindings.set("depth", "body.depth");
    inputBindings.set("height", "body.height");
    inputBindings.set("openingRadius", "opening.radius");
    inputBindings.set("openingHeight", "opening.height");
    final outputFeatures = Map<String, Int>();
    outputFeatures.set("frame", graphBody.id.toInt());
    outputFeatures.set("opening", graphOpening.id.toInt());
    final reusableDefinition = reusable.createSubgraphDefinition("Reusable part",
      graph,
      [
        DefinitionInput("width", ParameterKind.Length, "cm", 1),
        DefinitionInput("depth", ParameterKind.Length, "mm", 20),
        DefinitionInput("height", ParameterKind.Length, "mm", 30),
        DefinitionInput("openingRadius", ParameterKind.Length, "mm", 2),
        DefinitionInput("openingHeight", ParameterKind.Length, "mm", 10)
      ],
      [DefinitionOutput("frame",
      DefinitionOutput.Geometry), DefinitionOutput("opening", DefinitionOutput.Tool)],
      inputBindings,
      outputFeatures);
    graph.close();
    final reusableInstance = reusable.createInstance("Part A", reusableDefinition);
    near(reusableInstance.shape().volume(), 6000);
    near(reusable.definitionOutput(reusableInstance, "opening").volume(), Math.PI * 40);
    reusableDefinition.setDefault("width", 1.2);
    near(reusableInstance.shape().volume(), 7200);
    reusableInstance.setOverride("width", 1.4);
    near(reusableInstance.shape().volume(), 8400);
    final reusableElementId = reusableInstance.id.value;
    final sharedInstance = reusable.createInstance("Part B", reusableDefinition);
    sharedInstance.setPlacement(Placement(Plane(Vector(100, 0, 0), Vector.X(), Vector.Z())));
    final reopenedReusable = DocumentCodec.decode(DocumentCodec.encode(reusable));
    near(reopenedReusable.elementAt(0).shape().volume(), 8400);
    final reopenedInstance = cast(reopenedReusable.elementAt(0), materia.cad.parametric.InstanceElement);
    near(reopenedReusable.definitionOutput(reopenedInstance, "opening").volume(), Math.PI * 40);
    reopenedReusable.close();
    final sharedDefinitionId = reusableInstance.definitionId.value;
    reusableInstance.setPlacement(Placement(Plane(Vector(50, 0, 0), Vector.X(), Vector.Z())));
    final placementBeforeUnique = reusableInstance.localPlacement;
    final uniqueDefinition = reusableInstance.makeUnique();
    check(uniqueDefinition.id.value != sharedDefinitionId && reusableInstance.id.value == reusableElementId,
      "make unique changes definition identity while preserving element identity");
    check(uniqueDefinition.input("width") != reusableDefinition.input("width"),
      "make unique copies typed inputs rather than sharing defaults");
    check(reusableInstance.localPlacement == placementBeforeUnique,
      "make unique preserves the instance's local placement");
    near(reusableInstance.shape().volume(), 8400);
    near(reusable.definitionOutput(reusableInstance, "opening").volume(), Math.PI * 40);
    uniqueDefinition.setDefault("width", 1.6);
    reusableInstance.removeOverride("width");
    near(reusableInstance.shape().volume(), 9600);
    near(sharedInstance.shape().volume(), 7200);
    final reopenedUnique = DocumentCodec.decode(DocumentCodec.encode(reusable));
    final reopenedUniqueInstance = cast(reopenedUnique.elementAt(0), materia.cad.parametric.InstanceElement);
    check(reopenedUnique.allDefinitions().length == 2
      && reopenedUniqueInstance.definitionId.value == uniqueDefinition.id.value,
      "unique definition identity and instance assignment survive save and reopen");
    near(reopenedUniqueInstance.shape().volume(), 9600);
    near(reopenedUnique.definitionOutput(reopenedUniqueInstance, "opening").volume(), Math.PI * 40);
    reopenedUnique.close();
    check(reusable.undo(), "unique default edit can be undone");
    check(reusable.undo(), "instance override removal can be undone");
    check(reusable.undo(), "make unique can be undone");
    final restoredInstance = cast(reusable.elementAt(0), materia.cad.parametric.InstanceElement);
    check(restoredInstance.definitionId.value == sharedDefinitionId,
      "undo make unique restores the shared definition reference");
    check(reusable.redo(), "make unique can be redone");
    final redoneInstance = cast(reusable.elementAt(0), materia.cad.parametric.InstanceElement);
    check(redoneInstance.definitionId.value == uniqueDefinition.id.value,
      "redo make unique restores the unique definition reference");
    reusable.close();

    final definitionTransactionDocument = Document();
    final definitionTransaction = definitionTransactionDocument.beginTransaction();
    definitionTransactionDocument.createDefinition("Transient",
      "cadkit.test.box",
      [
        DefinitionInput("width", ParameterKind.Length, "mm", 100),
        DefinitionInput("height", ParameterKind.Length, "mm", 100),
        DefinitionInput("depth", ParameterKind.Length, "mm", 10)
      ],
      [DefinitionOutput("body", DefinitionOutput.Geometry)]);
    definitionTransaction.cancel();
    check(definitionTransactionDocument.allDefinitions().length == 0, "definition creation is transactional");
    definitionTransactionDocument.close();
  }

  static function typedDefinitions():Void {
    final evaluator = TypedConnectorEvaluator();
    DefinitionEvaluatorRegistry.register("cadkit.test.typed-connector", evaluator, evaluator);
    DefinitionEvaluatorRegistry.register("cadkit.test.typed-connector", evaluator, evaluator);
    check(DefinitionEvaluatorRegistry.isRegistered("cadkit.test.typed-connector"),
      "recipe registry reports registration");
    var rejected = false;
    try DefinitionEvaluatorRegistry.register("cadkit.test.typed-connector",
      TypedConnectorEvaluator()) catch (_:Exception) rejected = true;
    check(rejected, "different evaluator under the same recipe is rejected");
    final doc = Document();
    final definition = doc.createDefinition("Typed",
      "cadkit.test.typed-connector",
      [
        DefinitionInput("width", ParameterKind.Length, "mm", 10),
        DefinitionInput.boolean("enabled", true),
        DefinitionInput.integer("count", 2),
        DefinitionInput.token("detail", "preview", ["preview", "envelope"])
      ],
      [DefinitionOutput("body", DefinitionOutput.Geometry)]);
    final instance = doc.createInstance("Part", definition);
    check(instance.resolvedBoolean("enabled")
      && instance.resolvedInteger("count") == 2 && instance.resolvedToken("detail") == "preview",
      "typed defaults resolve");
    var numericOnly = false;
    try instance.overrideValue("detail") catch (_:ParametricError) numericOnly = true;
    check(numericOnly, "numeric override accessor rejects token input");
    check(instance.connectorNames().length == 1 && instance.connectorNames()[0] == "mount",
      "connector names come from the instance evaluator");
    final transaction = doc.beginTransaction();
    instance.setTypedOverride("detail", "envelope");
    var invalid = false;
    try instance.setTypedOverride("detail", "high") catch (_:Exception) invalid = true;
    check(invalid && instance.resolvedToken("detail") == "envelope", "invalid token rejected inside transaction");
    transaction.commit();
    check(doc.undo() && instance.resolvedToken("detail") == "preview", "token override undo");
    check(doc.redo() && instance.resolvedToken("detail") == "envelope", "token override redo");
    instance.setTypedOverride("enabled", false);
    instance.setTypedOverride("count", 3);
    check(!instance.resolvedBoolean("enabled") && instance.resolvedInteger("count") == 3, "typed overrides resolve");
    definition.setTypedDefault("detail", "envelope");
    definition.setUserEditedDefault("width", 12);
    check(definition.input("width").editedByUser && definition.input("width").defaultValue == 12,
      "user-edited definition default is marked");
    check(doc.undo() && !definition.input("width").editedByUser && definition.input("width").defaultValue == 10,
      "undo restores the user-edited marker with the default");
    check(doc.redo() && definition.input("width").editedByUser && definition.input("width").defaultValue == 12,
      "redo restores the user-edited marker with the default");
    final uniqueTypedDefinition = instance.makeUnique();
    check(uniqueTypedDefinition.input("width").editedByUser, "makeUnique copies the user-edited marker");
    final parent = doc.createObject("Parent");
    parent.setPlacement(Placement(Plane(Vector(20, 0, 0), Vector.X(), Vector.Z())));
    instance.setPlacement(Placement(Plane(Vector(2, 0, 0), Vector.X(), Vector.Z())));
    instance.reparent(ElementReference(doc.id, parent.id), false);
    final origin = instance.connector("mount").location.plane.origin;
    check(origin.x == 22 && origin.z == 12, "connector follows edited defaults, placement, and reparenting");
    final saved = DocumentCodec.encode(doc);
    final savedObject = Json.parse(saved).unwrap().asObject();
    check(savedObject != null && savedObject.int("version") == DocumentCodec.VERSION,
      "typed format version is current");
    final loaded = DocumentCodec.decode(saved);
    final loadedInstance = cast(loaded.element(instance.id), materia.cad.parametric.InstanceElement);
    check(loadedInstance.resolvedToken("detail") == "envelope"
      && !loadedInstance.resolvedBoolean("enabled") && loadedInstance.resolvedInteger("count") == 3,
      "typed values round-trip");
    check(loaded.definition(loadedInstance.definitionId).input("width").editedByUser,
      "user-edited marker survives save and reload");
    final loadedOrigin = loadedInstance.connector("mount").location.plane.origin;
    check(loadedOrigin.x == 22 && loadedOrigin.z == 12, "connector frame survives reload");
    loaded.close();
    doc.close();

  }
}
