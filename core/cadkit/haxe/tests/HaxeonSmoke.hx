import CadKit;
import cadkit.Edge;
import cadkit.Geometry;
import cadkit.Operation;
import cadkit.SelectionError;
import cadkit.SelectionErrorKind;
import cadkit.Shape;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.RecomputeError;
import cadkit.parametric.ReferenceState;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.TopologyReference;
import cadkit.parametric.TopologyResolver;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FaceFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.ToolCollectionFeature;

import std.test.Shards;

class HaxeonSmoke {
  static function historyRelationIsMapped(operation:Operation, relation:CadKit.HistoryRelation):Bool {
    var count = operation.historyCount(relation);
    if (count == 0) return true;
    var source = operation.historySourceAt(relation, 0);
    // A deleted source has no target; generated and modified ones do.
    var valid = true;
    if (relation != CadKit.HistoryRelation.Deleted) {
      var target = operation.historyTargetAt(relation, 0);
      valid = target != null && !target.isClosed();
      target.close();
    }
    source.close();
    return valid;
  }

  static function selectorReportsAmbiguous(box:Shape):Bool {
    try {
      box.faces().query().surface(CadKit.SurfaceKind.Plane).normalParallelTo(Geometry.vec3(0.0, 0.0, 2.0)).unique();
    } catch (error:Exception) {
      var selectionError = cast(error, SelectionError);
      return selectionError.kind == SelectionErrorKind.Ambiguous;
    }
    return false;
  }

  static function main():Int {
    // Each smoke is a group: "-- --only NamingSmoke", "-- --list", "-- --keep-going" (std.test.Shards).
    Shards.run([{name: "PlanarRegionSmoke", run: PlanarRegionSmoke.run},
      {name: "AssemblyModelSmoke", run: AssemblyModelSmoke.run},
      {name: "AssemblyNestingSmoke", run: AssemblyNestingSmoke.run},
      {name: "AssemblyDocumentsSmoke", run: AssemblyDocumentsSmoke.run},
      {name: "AssemblyCouplingSmoke", run: AssemblyCouplingSmoke.run},
      {name: "AssemblyLoopSmoke", run: AssemblyLoopSmoke.run},
      {name: "ClosureKindsSmoke", run: ClosureKindsSmoke.run},
      {name: "MateRowsSmoke", run: MateRowsSmoke.run},
      {name: "MateSolverSmoke", run: MateSolverSmoke.run},
      {name: "GeometricConnectorSmoke", run: GeometricConnectorSmoke.run},
      {name: "SketchFreedomSmoke", run: SketchFreedomSmoke.run},
      {name: "SketchReferenceSmoke", run: SketchReferenceSmoke.run},
      {name: "SketchDragSmoke", run: SketchDragSmoke.run},
      {name: "ShapeBytesSmoke", run: ShapeBytesSmoke.run},
      {name: "ShapeKeySmoke", run: ShapeKeySmoke.run},
      {name: "NamingSmoke", run: NamingSmoke.run},
      {name: "NamingFeaturesSmoke", run: NamingFeaturesSmoke.run},
      {name: "NamingRepairSmoke", run: NamingRepairSmoke.run},
      {name: "NamingGoldenSmoke", run: NamingGoldenSmoke.run},
      {name: "NamingRobustnessSmoke", run: NamingRobustnessSmoke.run},
      {name: "UnnamedShapeSmoke", run: UnnamedShapeSmoke.run},
      {name: "AssemblyDragSmoke", run: AssemblyDragSmoke.run},
      {name: "PlacementFramesSmoke", run: PlacementFramesSmoke.run},
      {name: "JacobianCheckSmoke", run: JacobianCheckSmoke.run},
      {name: "SketchJacobianSmoke", run: SketchJacobianSmoke.run},
      {name: "ConstrainedSketchSmoke", run: ConstrainedSketchSmoke.run},
      {name: "SketchAxisDistanceSmoke", run: SketchAxisDistanceSmoke.run},
      {name: "SketchIncrementalSmoke", run: SketchIncrementalSmoke.run},
      {name: "SketchCodecSmoke", run: SketchCodecSmoke.run},
      {name: "ArcEndpointsSmoke", run: ArcEndpointsSmoke.run},
      {name: "SketchConstraintKindsSmoke", run: SketchConstraintKindsSmoke.run},
      {name: "SketchEditorSmoke", run: SketchEditorSmoke.run},
      {name: "SketchContinuationSmoke", run: SketchContinuationSmoke.run},
      {name: "SketchToolsSmoke", run: SketchToolsSmoke.run},
      {name: "SketchOperationsSmoke", run: SketchOperationsSmoke.run},
      {name: "SketchDiagnosisSmoke", run: SketchDiagnosisSmoke.run},
      {name: "SketchNumbersSmoke", run: SketchNumbersSmoke.run},
      {name: "SketchEllipseSmoke", run: SketchEllipseSmoke.run},
      {name: "SketchSplineSmoke", run: SketchSplineSmoke.run},
      {name: "SketchConicSmoke", run: SketchConicSmoke.run},
      {name: "SketchCommandsSmoke", run: SketchCommandsSmoke.run},
      {name: "SketchHudSmoke", run: SketchHudSmoke.run},
      {name: "SketchRegionsSmoke", run: SketchRegionsSmoke.run},
      {name: "SketchRegionSelectionSmoke", run: SketchRegionSelectionSmoke.run},
      {name: "SketchCheckSmoke", run: SketchCheckSmoke.run},
      {name: "SketchExternalsSmoke", run: SketchExternalsSmoke.run},
      {name: "SketchGeometrySmoke", run: SketchGeometrySmoke.run},
      {name: "SketchFlipSmoke", run: SketchFlipSmoke.run},
      {name: "ConstraintDiagnosisSmoke", run: ConstraintDiagnosisSmoke.run},
      {name: "DiagnosisAgreementSmoke", run: DiagnosisAgreementSmoke.run},
      {name: "DiagnosisInvarianceSmoke", run: DiagnosisInvarianceSmoke.run},
      {name: "PatternSmoke", run: PatternSmoke.run},
      {name: "HoleSmoke", run: HoleSmoke.run},
      {name: "ThreadSmoke", run: ThreadSmoke.run},
      {name: "TypedParameterSmoke", run: TypedParameterSmoke.run},
      {name: "TypedPropertySmoke", run: TypedPropertySmoke.run},
      {name: "RelationshipSmoke", run: RelationshipSmoke.run},
      {name: "ElementSmoke", run: ElementSmoke.run},
      {name: "ModelingSmoke", run: ModelingSmoke.run},
      {name: "DocumentHxonTests", run: DocumentHxonTests.run},
      {name: "BlueprintPrototypeTests", run: BlueprintPrototypeTests.run},
      {name: "FeatureGraphBatchTests", run: FeatureGraphBatchTests.run},
      {name: "DocumentCodecResultSmoke", run: DocumentCodecResultSmoke.run},
      {name: "DocumentModelingSmoke", run: DocumentModelingSmoke.run},
      {name: "RecordingBuilderSmoke", run: RecordingBuilderSmoke.run},
      {name: "OutlineSmoke", run: OutlineSmoke.run},
      {name: "PinnedAssetSmoke", run: PinnedAssetSmoke.run},
      {name: "FeatureRegistrySmoke", run: FeatureRegistrySmoke.run},
      {name: "PlaceFeatureSmoke", run: PlaceFeatureSmoke.run},
      {name: "ParameterRoleSmoke", run: ParameterRoleSmoke.run},
      {name: "CommandServiceSmoke", run: CommandServiceSmoke.run},
      {name: "PlacedPrimitivesSmoke", run: PlacedPrimitivesSmoke.run},
      {name: "HolesFeatureSmoke", run: HolesFeatureSmoke.run},
      {name: "StepNamesSmoke", run: StepNamesSmoke.run},
      {name: "DxfImportChecks", run: DxfImportChecks.run},
      {name: "SheetDrawingSmoke", run: () -> SheetDrawingSmoke.run()},
      {name: "SheetMetalSmoke", run: SheetMetalSmoke.runAll},
      {name: "EdgeStepSmoke", run: EdgeStepSmoke.main},
      {name: "RefinementTests", run: RefinementTests.main},
      {name: "CadKitCoreSmoke",
      run: () -> {
        var code = runCoreSmoke();
        if (code != 0) throw 'CadKitCoreSmoke failed with code $code';
      }
    }]);
    return 0;
  }

  static function runCoreSmoke():Int {
    var box = Shape.box(10.0, 20.0, 30.0);
    var bounds = box.bounds();
    if (bounds.get_max().get_z() != 30.0) return 1;
    var stepPath = "/tmp/cadkit-haxeon-smoke.step";
    if (std.fs.Files.metadata(stepPath).isOk()) std.fs.Files.delete(stepPath).unwrap();
    box.exportStep(stepPath);
    if (!std.fs.Files.metadata(stepPath).isOk()) return 79;
    var importedStep = Shape.importStep(stepPath);
    if (Math.abs(importedStep.volume() - box.volume()) > 0.000001
      || importedStep.bounds().get_max().get_z() != 30.0) {
      return 80;
    }
    importedStep.close();
    std.fs.Files.delete(stepPath).unwrap();
    if (box.kind() != CadKit.ShapeKind.Solid) return 2;
    var faces = box.faces();
    if (faces.count() != 6) return 3;

    var face = faces.at(0);
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) return 4;
    if (face.area() <= 0.0) return 5;
    var faceNormal = face.normal();
    if (faceNormal.get_x() * faceNormal.get_x()
      + faceNormal.get_y() * faceNormal.get_y() + faceNormal.get_z() * faceNormal.get_z() < 0.99) {
      return 6;
    }
    var faceAgain = faces.at(0);
    if (!face.sameAs(faceAgain)) return 7;
    var upward = faces.first(candidate -> candidate.normal().get_z() > 0.99);
    if (upward == null) return 8;
    face.center();
    face.close();
    faceAgain.close();
    upward.close();

    var top = box.faces().query().surface(CadKit.SurfaceKind.Plane).centerNear(Geometry.vec3(5.0,
      10.0, 30.0), 0.001).unique();
    if (Math.abs(top.area() - 200.0) > 0.000001) return 46;
    top.close();
    var parallelFaces = box.faces().query().surface(CadKit.SurfaceKind.Plane).normalParallelTo(Geometry.vec3(0.0,
      0.0,
      2.0)).all();
    if (parallelFaces.length != 2) return 47;
    for (parallelFace in parallelFaces) parallelFace.close();
    if (!selectorReportsAmbiguous(box)) return 48;

    var edges = box.edges();
    if (edges.count() != 12) return 9;
    var edge = edges.at(0);
    if (edge.curveKind() != CadKit.CurveKind.Line || edge.length() <= 0.0) return 10;
    var edgeTangent = edge.tangentAt();
    if (edgeTangent.get_x() * edgeTangent.get_x()
      + edgeTangent.get_y() * edgeTangent.get_y() + edgeTangent.get_z() * edgeTangent.get_z() < 0.99) {
      return 11;
    }
    edge.close();
    var tenEdges = box.edges().query().curve(CadKit.CurveKind.Line).tangentParallelTo(Geometry.vec3(2.0,
      0.0, 0.0)).lengthAtLeast(9.99).lengthAtMost(10.01).all();
    if (tenEdges.length != 4) return 49;
    for (tenEdge in tenEdges) tenEdge.close();

    var vertices = box.vertices();
    if (vertices.count() != 8) return 12;
    var vertex = vertices.at(0);
    vertex.position();
    vertex.close();
    var origin = box.vertices().query().near(Geometry.vec3(0.0, 0.0, 0.0), 0.001).unique();
    origin.close();

    var mesh = box.tessellate();
    if (mesh.vertexCount <= 0 || mesh.indexCount <= 0) return 13;
    if (mesh.vertices.length != mesh.vertexCount * 24 || mesh.normals.length != mesh.vertexCount * 24) return 14;
    if (mesh.indices.length != mesh.indexCount * 4) return 15;
    if (mesh.faceRanges.length != faces.count()) return 59;
    var expectedIndex = 0;
    for (faceRangeIndex in 0...mesh.faceRanges.length) {
      var faceRange = mesh.faceRanges[faceRangeIndex];
      if (faceRange.faceIndex != faceRangeIndex || faceRange.firstIndex != expectedIndex) return 60;
      expectedIndex = faceRange.endIndex();
    }
    if (expectedIndex != mesh.indexCount) return 61;
    var meshFace = box.faces().at(0);
    var meshFaceRange = mesh.rangeFor(meshFace);
    if (meshFaceRange == null || meshFaceRange.indexCount <= 0) return 62;
    meshFace.close();
    var cachedMesh = box.tessellate();
    if (cachedMesh.faceRanges.length != mesh.faceRanges.length) return 63;

    var moved = box.translate(Geometry.vec3(2.0, 3.0, 4.0));
    if (moved.volume() != 6000.0) return 16;
    var filletShape = box.fillet(1.0);
    if (filletShape.volume() <= 0.0 || filletShape.volume() >= box.volume()) return 72;
    var selectedEdge = box.edges().at(0);
    var selectedFilletShape = box.filletEdges([selectedEdge], 1.0);
    if (selectedFilletShape.volume() <= filletShape.volume() || selectedFilletShape.volume() >= box.volume()) return 76;
    var selectedFilletOperation = box.filletEdgesOperation([selectedEdge], 1.0);
    var selectedFilletResult = selectedFilletOperation.resultShape();
    if (selectedFilletResult.volume() <= filletShape.volume()
      || selectedFilletOperation.historyCount(CadKit.HistoryRelation.Generated)
      + selectedFilletOperation.historyCount(CadKit.HistoryRelation.Modified)
      + selectedFilletOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 77;
    }
    var filletOperation = box.filletOperation(1.0);
    var filletResult = filletOperation.resultShape();
    if (filletResult.volume() <= 0.0 || filletOperation.historyCount(CadKit.HistoryRelation.Generated)
      + filletOperation.historyCount(CadKit.HistoryRelation.Modified)
      + filletOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 73;
    }
    var chamferShape = box.chamfer(1.0);
    if (chamferShape.volume() <= 0.0 || chamferShape.volume() >= box.volume()) return 74;
    var selectedChamferShape = box.chamferEdges([selectedEdge], 1.0);
    if (selectedChamferShape.volume() <= 0.0 || selectedChamferShape.volume() >= box.volume()) return 78;
    var selectedChamferOperation = box.chamferEdgesOperation([selectedEdge], 1.0);
    var selectedChamferResult = selectedChamferOperation.resultShape();
    if (selectedChamferResult.volume() <= 0.0 || selectedChamferOperation.historyCount(CadKit.HistoryRelation.Generated)
      + selectedChamferOperation.historyCount(CadKit.HistoryRelation.Modified)
      + selectedChamferOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 79;
    }
    var chamferOperation = box.chamferOperation(1.0);
    var chamferResult = chamferOperation.resultShape();
    if (chamferResult.volume() <= 0.0 || chamferOperation.historyCount(CadKit.HistoryRelation.Generated)
      + chamferOperation.historyCount(CadKit.HistoryRelation.Modified)
      + chamferOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 75;
    }
    filletShape.close();
    selectedEdge.close();
    selectedFilletShape.close();
    selectedFilletResult.close();
    selectedFilletOperation.close();
    filletResult.close();
    filletOperation.close();
    chamferShape.close();
    selectedChamferShape.close();
    selectedChamferResult.close();
    selectedChamferOperation.close();
    chamferResult.close();
    chamferOperation.close();

    var profileFace = box.faces().at(0);
    var profile = profileFace.cloneShape();
    var profileNormal = profile.faceNormal();
    var extrusionDelta = Geometry.vec3(profileNormal.get_x() * 5.0,
      profileNormal.get_y() * 5.0,
      profileNormal.get_z() * 5.0);
    var extruded = profile.extrude(extrusionDelta);
    if (extruded.volume() <= 0.0) return 64;
    var extrudeOperation = profile.extrudeOperation(extrusionDelta);
    var extrudeResult = extrudeOperation.resultShape();
    if (extrudeResult.volume() <= 0.0 || extrudeOperation.historyCount(CadKit.HistoryRelation.Generated)
      + extrudeOperation.historyCount(CadKit.HistoryRelation.Modified)
      + extrudeOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 65;
    }
    var revolved = profile.revolve(Geometry.vec3(0.0, 0.0, 0.0), Geometry.vec3(0.0, 0.0, 1.0), 1.5707963267948966);
    if (revolved.volume() <= 0.0) return 66;
    var revolveOperation = profile.revolveOperation(Geometry.vec3(0.0, 0.0, 0.0),
      Geometry.vec3(0.0, 0.0, 1.0),
      1.5707963267948966);
    var revolveResult = revolveOperation.resultShape();
    if (revolveResult.volume() <= 0.0 || revolveOperation.historyCount(CadKit.HistoryRelation.Generated)
      + revolveOperation.historyCount(CadKit.HistoryRelation.Modified)
      + revolveOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 67;
    }
    profileFace.close();
    extruded.close();
    extrudeResult.close();
    extrudeOperation.close();
    revolved.close();
    revolveResult.close();
    revolveOperation.close();
    profile.close();

    var hole = Shape.cylinder(2.0, 30.0).translate(Geometry.vec3(5.0, 10.0, 0.0));
    var cut = box.cut(hole);
    if (cut.volume() >= box.volume()) return 17;

    var operation = box.cutOperation(hole);
    var operationCut = operation.resultShape();
    if (operationCut.volume() >= box.volume()) return 18;
    var history = operation.history();
    var generated = history.count(CadKit.HistoryRelation.Generated);
    var modified = history.count(CadKit.HistoryRelation.Modified);
    var deleted = history.count(CadKit.HistoryRelation.Deleted);
    if (generated + modified + deleted <= 0) return 19;
    if (!historyRelationIsMapped(operation, CadKit.HistoryRelation.Generated)) return 52;
    if (!historyRelationIsMapped(operation, CadKit.HistoryRelation.Modified)) return 53;
    if (!historyRelationIsMapped(operation, CadKit.HistoryRelation.Deleted)) return 54;
    if (modified > 0) {
      var source = history.sourceAt(CadKit.HistoryRelation.Modified, 0);
      var target = history.targetAt(CadKit.HistoryRelation.Modified, 0);
      source.close();
      target.close();
    } else if (generated > 0) {
      var source = history.sourceAt(CadKit.HistoryRelation.Generated, 0);
      var target = history.targetAt(CadKit.HistoryRelation.Generated, 0);
      source.close();
      target.close();
    } else {
      var source = history.sourceAt(CadKit.HistoryRelation.Deleted, 0);
      source.close();
    }
    operationCut.close();
    operation.close();

    var document = new Document();
    var baseFeature = document.add(BlockFeature.corner(10.0, 20.0, 30.0));
    var rawToolFeature = document.add(CylinderAlongFeature.upZ(2.0, 30.0));
    var toolFeature = document.add(PlaceFeature.offset(rawToolFeature, 5.0, 10.0, 0.0));
    var resultFeature = document.add(new BooleanFeature(baseFeature, toolFeature, BooleanOperation.Cut));
    var extrudePrototype = new ExtrudeFeature(baseFeature, 0.0, 0.0, 5.0);
    var revolvePrototype = new RevolveFeature(baseFeature, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.5707963267948966);
    if (extrudePrototype.serializationType() != "extrude"
      || revolvePrototype.serializationType() != "revolve") {
      return 68;
    }
    extrudePrototype.close();
    revolvePrototype.close();
    var foreignDocument = new Document();
    var foreignFeature = foreignDocument.add(BlockFeature.corner(1.0, 1.0, 1.0));
    var foreignDependencyRejected = false;
    try {
      document.add(new BooleanFeature(baseFeature, foreignFeature, BooleanOperation.Cut));
    } catch (_:Exception) {
      foreignDependencyRejected = true;
    }
    if (!foreignDependencyRejected) return 50;
    foreignDocument.close();
    document.recompute();
    var initialShape = resultFeature.currentShape();
    if (initialShape == null || initialShape.volume() >= 6000.0) return 20;
    var originalVolume = initialShape.volume();
    var baseShape = baseFeature.currentShape();
    if (baseShape == null) return 26;
    var baseFace = baseShape.faces().at(0);
    var baseReference = TopologyReference.fromFace(baseFeature, baseFace);
    baseFace.close();
    if (!baseReference.isResolved()) return 27;
    var weakReference = TopologyReference.fromFingerprint(baseFeature,
      CadKit.ShapeKind.Vertex,
      TopologyFingerprint.fromData(CadKit.ShapeKind.Vertex,
      CadKit.SurfaceKind.Unknown,
      CadKit.CurveKind.Unknown,
      5.0,
      10.0,
      15.0,
      0.0,
      0.0,
      0.0,
      0.0));
    baseFeature.remapTopologyReferences();
    if (weakReference.state != ReferenceState.Unresolved || weakReference.isResolved()) return 51;
    weakReference.close();
    var resultFace = initialShape.faces().at(0);
    var resultReference = TopologyReference.fromFace(resultFeature, resultFace);
    resultFace.close();
    if (!resultReference.isResolved()) return 28;

    var initialReferenceShape = baseReference.currentShape();
    if (initialReferenceShape == null || initialReferenceShape.surfaceKind() != CadKit.SurfaceKind.Plane) return 29;

    var serialized = DocumentCodec.encode(document);
    if (serialized == "") return 37;
    var loaded = DocumentCodec.decode(serialized);
    var centimetreDocument = DocumentCodec.decode(DocumentCodec.encode(new Document(null, true, "cm")));
    if (centimetreDocument.lengthUnit != "cm" || Math.abs(centimetreDocument.metresPerUnit - 0.01) > 1e-12) return 101;
    if (loaded.featureCount() != 4) return 38;
    var loadedBase = cast(loaded.featureAt(0), BlockFeature);
    var loadedResult = loaded.featureAt(3).currentShape();
    if (loadedResult == null || loadedResult.volume() != originalVolume) return 39;
    var loadedReference = loadedBase.topologyReferenceAt(0);
    if (!loadedReference.isResolved()) return 40;
    if (loadedReference.state != ReferenceState.Remapped || loaded.lastRemapReport.remapped <= 0) return 55;

    var loadedTransaction = loaded.beginTransaction();
    loadedBase.x.set(14.0);
    loadedTransaction.commit();
    loaded.recompute();
    var loadedExpanded = loaded.featureAt(3).currentShape();
    if (loadedExpanded == null || loadedExpanded.volume() <= originalVolume) return 41;
    if (!loaded.undo()) return 42;
    loaded.recompute();
    var loadedUndone = loaded.featureAt(3).currentShape();
    if (loadedUndone == null || loadedUndone.volume() != originalVolume) return 43;
    if (!loaded.redo()) return 44;
    loaded.recompute();
    if (!loadedReference.isResolved()) return 45;
    loaded.close();

    var transaction = document.beginTransaction();
    baseFeature.x.set(12.0);
    transaction.commit();
    document.recompute();
    var expandedShape = resultFeature.currentShape();
    if (expandedShape == null || expandedShape.volume() <= originalVolume) return 30;
    if (!baseReference.isResolved() || !resultReference.isResolved()) return 31;
    if (baseReference.state != ReferenceState.Remapped
      || resultReference.state != ReferenceState.Remapped || document.lastRemapReport.remapped < 2) {
      return 56;
    }
    var expandedReferenceShape = baseReference.currentShape();
    if (expandedReferenceShape == null || expandedReferenceShape.surfaceKind() != CadKit.SurfaceKind.Plane) return 32;

    var transformTransaction = document.beginTransaction();
    toolFeature.x.set(6.0);
    transformTransaction.commit();
    document.recompute();
    if (!resultReference.isResolved() || resultReference.state != ReferenceState.Remapped) return 57;
    if (!document.undo()) return 58;
    document.recompute();

    if (!document.undo()) return 22;
    document.recompute();
    var undoneShape = resultFeature.currentShape();
    if (undoneShape == null || undoneShape.volume() != originalVolume) return 33;
    if (!baseReference.isResolved() || !resultReference.isResolved()) return 34;

    if (!document.redo()) return 24;
    document.recompute();
    var redoneShape = resultFeature.currentShape();
    if (redoneShape == null || redoneShape.volume() <= originalVolume) return 35;
    if (!baseReference.isResolved() || !resultReference.isResolved()) return 36;
    document.close();

    var sweepDocument = new Document();
    var sweepBase = sweepDocument.add(BlockFeature.corner(10.0, 20.0, 30.0));
    sweepDocument.recompute();
    var sweepBaseShape = sweepBase.currentShape();
    if (sweepBaseShape == null) return 69;
    var sweepFace = sweepBaseShape.faces().at(0);
    var sweepNormal = sweepFace.normal();
    sweepFace.close();
    var sweepProfile = sweepDocument.add(new FaceFeature(sweepBase, 0));
    var sweepExtrude = sweepDocument.add(new ExtrudeFeature(sweepProfile,
      sweepNormal.get_x() * 5.0,
      sweepNormal.get_y() * 5.0,
      sweepNormal.get_z() * 5.0));
    var sweepRevolve = sweepDocument.add(new RevolveFeature(sweepProfile,
      0.0,
      0.0,
      0.0,
      0.0,
      0.0,
      1.0,
      1.5707963267948966));
    var sweepFillet = sweepDocument.add(new FilletFeature(sweepBase, 1.0));
    var sweepChamfer = sweepDocument.add(new ChamferFeature(sweepBase, 1.0));
    sweepDocument.recompute();
    var sweepExtrudeShape = sweepExtrude.currentShape();
    var sweepRevolveShape = sweepRevolve.currentShape();
    var sweepFilletShape = sweepFillet.currentShape();
    var sweepChamferShape = sweepChamfer.currentShape();
    if (sweepExtrudeShape == null || sweepExtrudeShape.volume() <= 0.0
      || sweepRevolveShape == null || sweepRevolveShape.volume() <= 0.0
      || sweepFilletShape == null || sweepFilletShape.volume() <= 0.0 || sweepChamferShape
      == null || sweepChamferShape.volume() <= 0.0 || sweepProfile.fingerprintData() == null) {
      return 76;
    }
    var sweepTransaction = sweepDocument.beginTransaction();
    sweepBase.x.set(12.0);
    sweepTransaction.commit();
    sweepDocument.recompute();
    var updatedSweepExtrude = sweepExtrude.currentShape();
    if (sweepProfile.currentShape() == null
      || updatedSweepExtrude == null || updatedSweepExtrude.volume() <= 0.0) {
      return 77;
    }
    var sweepSerialized = DocumentCodec.encode(sweepDocument);
    var loadedSweep = DocumentCodec.decode(sweepSerialized);
    if (loadedSweep.featureCount() != 6) return 78;
    var loadedSweep2 = loadedSweep.featureAt(2).currentShape();
    var loadedSweep3 = loadedSweep.featureAt(3).currentShape();
    var loadedSweep4 = loadedSweep.featureAt(4).currentShape();
    var loadedSweep5 = loadedSweep.featureAt(5).currentShape();
    if (loadedSweep2 == null || loadedSweep3 == null || loadedSweep4 == null || loadedSweep5 == null
      || loadedSweep2.volume() <= 0.0 || loadedSweep3.volume() <= 0.0
      || loadedSweep4.volume() <= 0.0 || loadedSweep5.volume() <= 0.0) {
      return 78;
    }
    loadedSweep.close();
    sweepDocument.close();

    var selectedDocument = new Document();
    var selectedBase = selectedDocument.add(BlockFeature.corner(10.0, 20.0, 30.0));
    selectedDocument.recompute();
    var selectedBaseShape = selectedBase.currentShape();
    if (selectedBaseShape == null) return 81;
    var selectedParametricEdge = selectedBaseShape.edges().at(0);
    var selectedFilletFeature = selectedDocument.add(new FilletFeature(selectedBase, 1.0, [selectedParametricEdge]));
    var selectedChamferFeature = selectedDocument.add(new ChamferFeature(selectedBase, 1.0, [selectedParametricEdge]));
    selectedParametricEdge.close();
    selectedDocument.recompute();
    var currentFilletShape = selectedFilletFeature.currentShape();
    var currentChamferShape = selectedChamferFeature.currentShape();
    if (selectedFilletFeature.edgeReferences.length != 1
      || selectedChamferFeature.edgeReferences.length != 1 || !selectedFilletFeature.edgeReferences[0].isResolved()
      || !selectedChamferFeature.edgeReferences[0].isResolved() || currentFilletShape == null
      || currentFilletShape.volume() <= 0.0 || currentChamferShape == null
      || currentChamferShape.volume() <= 0.0) {
      return 82;
    }

    var selectedTransaction = selectedDocument.beginTransaction();
    selectedBase.x.set(12.0);
    selectedTransaction.commit();
    selectedDocument.recompute();
    if (!selectedFilletFeature.edgeReferences[0].isResolved() || !selectedChamferFeature.edgeReferences[0].isResolved()
      || selectedDocument.lastRemapReport.remapped < 2) {
      return 83;
    }

    var selectedSerialized = DocumentCodec.encode(selectedDocument);
    // Wire field IDs are numeric. Check selected edges through both codecs.
    var binarySelected = DocumentCodec.decodeBytes(DocumentCodec.encodeBytes(selectedDocument));
    var binaryFillet = cast(binarySelected.featureAt(1), FilletFeature);
    var binaryChamfer = cast(binarySelected.featureAt(2), ChamferFeature);
    if (binaryFillet.edgeReferences.length != 1 || !binaryFillet.edgeReferences[0].isResolved()
      || binaryChamfer.edgeReferences.length != 1 || !binaryChamfer.edgeReferences[0].isResolved()) {
      return 84;
    }
    binarySelected.close();
    var loadedSelected = DocumentCodec.decode(selectedSerialized);
    if (loadedSelected.featureCount() != 3) return 85;
    var loadedSelectedFillet = cast(loadedSelected.featureAt(1), FilletFeature);
    var loadedSelectedChamfer = cast(loadedSelected.featureAt(2), ChamferFeature);
    var loadedSelectedFilletShape = loadedSelectedFillet.currentShape();
    var loadedSelectedChamferShape = loadedSelectedChamfer.currentShape();
    if (loadedSelectedFillet.edgeReferences.length != 1
      || loadedSelectedChamfer.edgeReferences.length != 1 || !loadedSelectedFillet.edgeReferences[0].isResolved()
      || !loadedSelectedChamfer.edgeReferences[0].isResolved() || loadedSelectedFilletShape == null
      || loadedSelectedFilletShape.volume() <= 0.0 || loadedSelectedChamferShape == null
      || loadedSelectedChamferShape.volume() <= 0.0) {
      return 86;
    }
    loadedSelected.close();
    selectedDocument.close();

    var deletedDocument = new Document();
    var deletedBase = deletedDocument.add(BlockFeature.corner(10.0, 20.0, 30.0));
    var deletedCylinder = deletedDocument.add(CylinderAlongFeature.upZ(2.0, 30.0));
    var deletedTool = deletedDocument.add(PlaceFeature.offset(deletedCylinder, 5.0, 10.0, 0.0));
    var deletedSource = deletedDocument.add(new BooleanFeature(deletedBase, deletedTool, BooleanOperation.Cut));
    deletedDocument.recompute();
    var deletedSourceShape = deletedSource.currentShape();
    if (deletedSourceShape == null) return 87;
    var deletedEdge:Null<Edge> = null;
    for (index in 0...deletedSourceShape.edges().count()) {
      var candidate = deletedSourceShape.edges().at(index);
      if (deletedEdge == null && candidate.curveKind() == CadKit.CurveKind.Circle) deletedEdge = candidate;
      else candidate.close();
    }
    if (deletedEdge == null) return 88;
    var deletedFillet = deletedDocument.add(new FilletFeature(deletedSource, 1.0, [deletedEdge]));
    deletedEdge.close();
    deletedDocument.recompute();
    var deletedTransaction = deletedDocument.beginTransaction();
    deletedTool.x.set(20.0);
    deletedTransaction.commit();
    var deletedFailure:Null<RecomputeError> = null;
    try {
      deletedDocument.recompute();
    } catch (error:Exception) {
      var recomputeError = cast(error, RecomputeError);
      deletedFailure = recomputeError;
    }
    var deletedState = deletedFillet.edgeReferences[0].state;
    var referenceReportCount = deletedState
      == ReferenceState.Deleted ? deletedDocument.lastRemapReport.deleted : deletedDocument.lastRemapReport.unresolved;
    if (deletedFailure == null || (deletedState != ReferenceState.Deleted && deletedState != ReferenceState.Unresolved)
      || deletedFailure.referenceState != deletedState || referenceReportCount != 1) {
      return 89;
    }
    deletedFailure = null;
    try {
      deletedDocument.recompute();
    } catch (error:Exception) {
      var recomputeError = cast(error, RecomputeError);
      deletedFailure = recomputeError;
    }
    var repeatedReportCount = deletedFillet.edgeReferences[0].state
      == ReferenceState.Deleted ? deletedDocument.lastRemapReport.deleted : deletedDocument.lastRemapReport.unresolved;
    if (deletedFailure == null || repeatedReportCount != 1) return 95;
    if (!deletedDocument.undo()) return 91;
    deletedDocument.recompute();
    if (!deletedFillet.edgeReferences[0].isResolved() || deletedDocument.lastRemapReport.remapped != 1) return 92;
    if (!deletedDocument.redo()) return 93;
    deletedFailure = null;
    try {
      deletedDocument.recompute();
    } catch (error:Exception) {
      var recomputeError = cast(error, RecomputeError);
      deletedFailure = recomputeError;
    }
    var redoneDeletedState = deletedFillet.edgeReferences[0].state;
    var redoneReferenceReportCount = redoneDeletedState
      == ReferenceState.Deleted ? deletedDocument.lastRemapReport.deleted : deletedDocument.lastRemapReport.unresolved;
    if (deletedFailure == null
      || (redoneDeletedState != ReferenceState.Deleted && redoneDeletedState != ReferenceState.Unresolved)
      || redoneReferenceReportCount != 1 || deletedFailure.referenceState != redoneDeletedState) {
      return 94;
    }
    deletedDocument.close();

    var ambiguousDocument = new Document();
    var ambiguousFirst = ambiguousDocument.add(CylinderAlongFeature.upZ(10.0, 100.0));
    var ambiguousSecond = ambiguousDocument.add(CylinderAlongFeature.upZ(10.0, 100.0));
    var ambiguousBase = ambiguousDocument.add(new ToolCollectionFeature([ambiguousFirst, ambiguousSecond],
      ["first", "second"]));
    ambiguousDocument.recompute();
    var ambiguousShape = ambiguousBase.currentShape();
    if (ambiguousShape == null) return 96;
    var circularEdge:Null<Edge> = null;
    for (index in 0...ambiguousShape.edges().count()) {
      var candidate = ambiguousShape.edges().at(index);
      if (circularEdge == null && candidate.curveKind() == CadKit.CurveKind.Circle) circularEdge = candidate;
      else candidate.close();
    }
    if (circularEdge == null) return 97;
    var fingerprintShape = circularEdge.cloneShape();
    var ambiguousFingerprint = TopologyFingerprint.capture(fingerprintShape);
    fingerprintShape.close();
    circularEdge.close();
    // Two coincident cylinders: geometry alone cannot tell their rims apart; their names can.
    var ambiguousResolution = TopologyResolver.resolve(ambiguousShape,
      TopologyFingerprint.withoutName(ambiguousFingerprint),
      CadKit.ShapeKind.Edge);
    if (ambiguousResolution.state != ReferenceState.Ambiguous) return 98;
    if (ambiguousFingerprint.name == null || TopologyResolver.resolve(ambiguousShape,
      ambiguousFingerprint,
      CadKit.ShapeKind.Edge).state != ReferenceState.Resolved) {
      return 98;
    }
    var farFingerprint = TopologyFingerprint.fromData(CadKit.ShapeKind.Edge,
      CadKit.SurfaceKind.Unknown,
      CadKit.CurveKind.Circle,
      1.0e6,
      1.0e6,
      1.0e6,
      ambiguousFingerprint.dx,
      ambiguousFingerprint.dy,
      ambiguousFingerprint.dz,
      ambiguousFingerprint.measure);
    var farResolution = TopologyResolver.resolve(ambiguousShape, farFingerprint, CadKit.ShapeKind.Edge);
    if (farResolution.state != ReferenceState.Unresolved) return 99;
    var nearbyShape = Shape.cylinder(10.0, 100.0);
    var nearbyCircle:Null<Edge> = null;
    for (index in 0...nearbyShape.edges().count()) {
      var candidate = nearbyShape.edges().at(index);
      if (nearbyCircle == null && candidate.curveKind() == CadKit.CurveKind.Circle) nearbyCircle = candidate;
      else candidate.close();
    }
    if (nearbyCircle == null) return 100;
    var nearbyFingerprintShape = nearbyCircle.cloneShape();
    var nearbyFingerprint = TopologyFingerprint.capture(nearbyFingerprintShape);
    nearbyFingerprintShape.close();
    nearbyCircle.close();
    var shiftedNearbyFingerprint = TopologyFingerprint.fromData(CadKit.ShapeKind.Edge,
      CadKit.SurfaceKind.Unknown,
      CadKit.CurveKind.Circle,
      nearbyFingerprint.x,
      nearbyFingerprint.y,
      nearbyFingerprint.z + 0.01,
      nearbyFingerprint.dx,
      nearbyFingerprint.dy,
      nearbyFingerprint.dz,
      nearbyFingerprint.measure);
    var nearbyResolution = TopologyResolver.resolve(nearbyShape, shiftedNearbyFingerprint, CadKit.ShapeKind.Edge);
    nearbyShape.close();
    if (nearbyResolution.state != ReferenceState.Unresolved) return 101;
    var ambiguousFillet = ambiguousDocument.add(new FilletFeature(ambiguousBase,
      1.0,
      null,
      [TopologyFingerprint.withoutName(ambiguousFingerprint)]));
    var ambiguousFailure:Null<RecomputeError> = null;
    try {
      ambiguousDocument.recompute();
    } catch (error:Exception) {
      var recomputeError = cast(error, RecomputeError);
      ambiguousFailure = recomputeError;
    }
    if (ambiguousFailure == null || ambiguousFillet.edgeReferences[0].state != ReferenceState.Ambiguous
      || ambiguousDocument.lastRemapReport.ambiguous != 1
      || ambiguousFailure.referenceState != ReferenceState.Ambiguous) {
      return 90;
    }
    ambiguousDocument.close();

    cut.close();
    hole.close();
    moved.close();
    box.close();
    return 0;
  }
}
