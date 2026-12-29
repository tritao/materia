import CadKit;
import materia.cad.Edge;
import materia.cad.Geometry;
import materia.cad.Operation;
import materia.cad.SelectionError;
import materia.cad.SelectionErrorKind;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyReference;
import materia.cad.parametric.TopologyResolver;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FaceFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.RevolveFeature;
import materia.cad.parametric.features.ToolCollectionFeature;

import std.test.Shards;

class HaxeonSmoke {
  static function historyRelationIsMapped(operation:Operation, relation:CadKit.HistoryRelation):Bool {
    final count = operation.historyCount(relation);
    if (count == 0) return true;
    final source = operation.historySourceAt(relation, 0);
    // A deleted source has no target; generated and modified ones do.
    var valid = true;
    if (relation != CadKit.HistoryRelation.Deleted) {
      final target = operation.historyTargetAt(relation, 0);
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
      final selectionError = cast(error, SelectionError);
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
      {name: "NamingSurvivalWave2Smoke", run: NamingSurvivalWave2Smoke.run},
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
      {name: "DrawingAnnotationTests", run: DrawingAnnotationTests.run},
      {name: "FeatureGraphBatchTests", run: FeatureGraphBatchTests.run},
      {name: "FaceTopologyQuerySmoke", run: FaceTopologyQuerySmoke.run},
      {name: "TapeAndPaintSmoke", run: TapeAndPaintSmoke.run},
      {name: "FeatureGraphWave8Smoke", run: FeatureGraphWave8Smoke.run},
      {name: "MultiBodyPartSmoke", run: MultiBodyPartSmoke.run},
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
        final code = runCoreSmoke();
        if (code != 0) throw 'CadKitCoreSmoke failed with code $code';
      }
    }]);
    return 0;
  }

  static function runCoreSmoke():Int {
    final box = Shape.box(10.0, 20.0, 30.0);
    final bounds = box.bounds();
    if (bounds.get_max().get_z() != 30.0) return 1;
    final stepPath = "/tmp/cadkit-haxeon-smoke.step";
    if (std.fs.Files.metadata(stepPath).isOk()) std.fs.Files.delete(stepPath).unwrap();
    box.exportStep(stepPath);
    if (!std.fs.Files.metadata(stepPath).isOk()) return 79;
    final importedStep = Shape.importStep(stepPath);
    if (Math.abs(importedStep.volume() - box.volume()) > 0.000001
      || importedStep.bounds().get_max().get_z() != 30.0) {
      return 80;
    }
    importedStep.close();
    std.fs.Files.delete(stepPath).unwrap();
    if (box.kind() != CadKit.ShapeKind.Solid) return 2;
    final faces = box.faces();
    if (faces.count() != 6) return 3;

    final face = faces.at(0);
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) return 4;
    if (face.area() <= 0.0) return 5;
    final faceNormal = face.normal();
    if (faceNormal.get_x() * faceNormal.get_x()
      + faceNormal.get_y() * faceNormal.get_y() + faceNormal.get_z() * faceNormal.get_z() < 0.99) {
      return 6;
    }
    final faceAgain = faces.at(0);
    if (!face.sameAs(faceAgain)) return 7;
    final upward = faces.first(candidate -> candidate.normal().get_z() > 0.99);
    if (upward == null) return 8;
    face.center();
    face.close();
    faceAgain.close();
    upward.close();

    final top = box.faces().query().surface(CadKit.SurfaceKind.Plane).centerNear(Geometry.vec3(5.0,
      10.0, 30.0), 0.001).unique();
    if (Math.abs(top.area() - 200.0) > 0.000001) return 46;
    top.close();
    final parallelFaces = box.faces().query().surface(CadKit.SurfaceKind.Plane).normalParallelTo(Geometry.vec3(0.0,
      0.0,
      2.0)).all();
    if (parallelFaces.length != 2) return 47;
    for (parallelFace in parallelFaces) parallelFace.close();
    if (!selectorReportsAmbiguous(box)) return 48;

    final edges = box.edges();
    if (edges.count() != 12) return 9;
    final edge = edges.at(0);
    if (edge.curveKind() != CadKit.CurveKind.Line || edge.length() <= 0.0) return 10;
    final edgeTangent = edge.tangentAt();
    if (edgeTangent.get_x() * edgeTangent.get_x()
      + edgeTangent.get_y() * edgeTangent.get_y() + edgeTangent.get_z() * edgeTangent.get_z() < 0.99) {
      return 11;
    }
    edge.close();
    final tenEdges = box.edges().query().curve(CadKit.CurveKind.Line).tangentParallelTo(Geometry.vec3(2.0,
      0.0, 0.0)).lengthAtLeast(9.99).lengthAtMost(10.01).all();
    if (tenEdges.length != 4) return 49;
    for (tenEdge in tenEdges) tenEdge.close();

    final vertices = box.vertices();
    if (vertices.count() != 8) return 12;
    final vertex = vertices.at(0);
    vertex.position();
    vertex.close();
    final origin = box.vertices().query().near(Geometry.vec3(0.0, 0.0, 0.0), 0.001).unique();
    origin.close();

    final mesh = box.tessellate();
    if (mesh.vertexCount <= 0 || mesh.indexCount <= 0) return 13;
    if (mesh.vertices.length != mesh.vertexCount * 24 || mesh.normals.length != mesh.vertexCount * 24) return 14;
    if (mesh.indices.length != mesh.indexCount * 4) return 15;
    if (mesh.faceRanges.length != faces.count()) return 59;
    var expectedIndex = 0;
    for (faceRangeIndex in 0...mesh.faceRanges.length) {
      final faceRange = mesh.faceRanges[faceRangeIndex];
      if (faceRange.faceIndex != faceRangeIndex || faceRange.firstIndex != expectedIndex) return 60;
      expectedIndex = faceRange.endIndex();
    }
    if (expectedIndex != mesh.indexCount) return 61;
    final meshFace = box.faces().at(0);
    final meshFaceRange = mesh.rangeFor(meshFace);
    if (meshFaceRange == null || meshFaceRange.indexCount <= 0) return 62;
    meshFace.close();
    final cachedMesh = box.tessellate();
    if (cachedMesh.faceRanges.length != mesh.faceRanges.length) return 63;

    final moved = box.translate(Geometry.vec3(2.0, 3.0, 4.0));
    if (moved.volume() != 6000.0) return 16;
    final filletShape = box.fillet(1.0);
    if (filletShape.volume() <= 0.0 || filletShape.volume() >= box.volume()) return 72;
    final selectedEdge = box.edges().at(0);
    final selectedFilletShape = box.filletEdges([selectedEdge], 1.0);
    if (selectedFilletShape.volume() <= filletShape.volume() || selectedFilletShape.volume() >= box.volume()) return 76;
    final selectedFilletOperation = box.filletEdgesOperation([selectedEdge], 1.0);
    final selectedFilletResult = selectedFilletOperation.resultShape();
    if (selectedFilletResult.volume() <= filletShape.volume()
      || selectedFilletOperation.historyCount(CadKit.HistoryRelation.Generated)
      + selectedFilletOperation.historyCount(CadKit.HistoryRelation.Modified)
      + selectedFilletOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 77;
    }
    final filletOperation = box.filletOperation(1.0);
    final filletResult = filletOperation.resultShape();
    if (filletResult.volume() <= 0.0 || filletOperation.historyCount(CadKit.HistoryRelation.Generated)
      + filletOperation.historyCount(CadKit.HistoryRelation.Modified)
      + filletOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 73;
    }
    final chamferShape = box.chamfer(1.0);
    if (chamferShape.volume() <= 0.0 || chamferShape.volume() >= box.volume()) return 74;
    final selectedChamferShape = box.chamferEdges([selectedEdge], 1.0);
    if (selectedChamferShape.volume() <= 0.0 || selectedChamferShape.volume() >= box.volume()) return 78;
    final selectedChamferOperation = box.chamferEdgesOperation([selectedEdge], 1.0);
    final selectedChamferResult = selectedChamferOperation.resultShape();
    if (selectedChamferResult.volume() <= 0.0 || selectedChamferOperation.historyCount(CadKit.HistoryRelation.Generated)
      + selectedChamferOperation.historyCount(CadKit.HistoryRelation.Modified)
      + selectedChamferOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 79;
    }
    final chamferOperation = box.chamferOperation(1.0);
    final chamferResult = chamferOperation.resultShape();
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

    final profileFace = box.faces().at(0);
    final profile = profileFace.cloneShape();
    final profileNormal = profile.faceNormal();
    final extrusionDelta = Geometry.vec3(profileNormal.get_x() * 5.0,
      profileNormal.get_y() * 5.0,
      profileNormal.get_z() * 5.0);
    final extruded = profile.extrude(extrusionDelta);
    if (extruded.volume() <= 0.0) return 64;
    final extrudeOperation = profile.extrudeOperation(extrusionDelta);
    final extrudeResult = extrudeOperation.resultShape();
    if (extrudeResult.volume() <= 0.0 || extrudeOperation.historyCount(CadKit.HistoryRelation.Generated)
      + extrudeOperation.historyCount(CadKit.HistoryRelation.Modified)
      + extrudeOperation.historyCount(CadKit.HistoryRelation.Deleted) <= 0) {
      return 65;
    }
    final revolved = profile.revolve(Geometry.vec3(0.0, 0.0, 0.0), Geometry.vec3(0.0, 0.0, 1.0), 1.5707963267948966);
    if (revolved.volume() <= 0.0) return 66;
    final revolveOperation = profile.revolveOperation(Geometry.vec3(0.0, 0.0, 0.0),
      Geometry.vec3(0.0, 0.0, 1.0),
      1.5707963267948966);
    final revolveResult = revolveOperation.resultShape();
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

    final hole = Shape.cylinder(2.0, 30.0).translate(Geometry.vec3(5.0, 10.0, 0.0));
    final cut = box.cut(hole);
    if (cut.volume() >= box.volume()) return 17;

    final operation = box.cutOperation(hole);
    final operationCut = operation.resultShape();
    if (operationCut.volume() >= box.volume()) return 18;
    final history = operation.history();
    final generated = history.count(CadKit.HistoryRelation.Generated);
    final modified = history.count(CadKit.HistoryRelation.Modified);
    final deleted = history.count(CadKit.HistoryRelation.Deleted);
    if (generated + modified + deleted <= 0) return 19;
    if (!historyRelationIsMapped(operation, CadKit.HistoryRelation.Generated)) return 52;
    if (!historyRelationIsMapped(operation, CadKit.HistoryRelation.Modified)) return 53;
    if (!historyRelationIsMapped(operation, CadKit.HistoryRelation.Deleted)) return 54;
    if (modified > 0) {
      final source = history.sourceAt(CadKit.HistoryRelation.Modified, 0);
      final target = history.targetAt(CadKit.HistoryRelation.Modified, 0);
      source.close();
      target.close();
    } else if (generated > 0) {
      final source = history.sourceAt(CadKit.HistoryRelation.Generated, 0);
      final target = history.targetAt(CadKit.HistoryRelation.Generated, 0);
      source.close();
      target.close();
    } else {
      final source = history.sourceAt(CadKit.HistoryRelation.Deleted, 0);
      source.close();
    }
    operationCut.close();
    operation.close();

    final document = Document();
    final baseFeature = document.add(BlockFeature.corner(10.0, 20.0, 30.0));
    final rawToolFeature = document.add(CylinderAlongFeature.upZ(2.0, 30.0));
    final toolFeature = document.add(PlaceFeature.offset(rawToolFeature, 5.0, 10.0, 0.0));
    final resultFeature = document.add(BooleanFeature(baseFeature, toolFeature, BooleanOperation.Cut));
    final extrudePrototype = ExtrudeFeature(baseFeature, 0.0, 0.0, 5.0);
    final revolvePrototype = RevolveFeature(baseFeature, Vector(), Vector.Z(), 1.5707963267948966);
    if (extrudePrototype.serializationType() != "extrude"
      || revolvePrototype.serializationType() != "revolve") {
      return 68;
    }
    extrudePrototype.close();
    revolvePrototype.close();
    final foreignDocument = Document();
    final foreignFeature = foreignDocument.add(BlockFeature.corner(1.0, 1.0, 1.0));
    var foreignDependencyRejected = false;
    try {
      document.add(BooleanFeature(baseFeature, foreignFeature, BooleanOperation.Cut));
    } catch (_:Exception) {
      foreignDependencyRejected = true;
    }
    if (!foreignDependencyRejected) return 50;
    foreignDocument.close();
    document.recompute();
    final initialShape = resultFeature.currentShape();
    if (initialShape == null || initialShape.volume() >= 6000.0) return 20;
    final originalVolume = initialShape.volume();
    final baseShape = baseFeature.currentShape();
    if (baseShape == null) return 26;
    final baseFace = baseShape.faces().at(0);
    final baseReference = TopologyReference.fromFace(baseFeature, baseFace);
    baseFace.close();
    if (!baseReference.isResolved()) return 27;
    final weakReference = TopologyReference.fromFingerprint(baseFeature,
      CadKit.ShapeKind.Vertex,
      TopologyFingerprint.fromData({
        kind: CadKit.ShapeKind.Vertex,
        surfaceKind: CadKit.SurfaceKind.Unknown,
        curveKind: CadKit.CurveKind.Unknown,
        x: 5.0,
        y: 10.0,
        z: 15.0,
        dx: 0.0,
        dy: 0.0,
        dz: 0.0,
        measure: 0.0
      }));
    baseFeature.remapTopologyReferences();
    if (weakReference.state != ReferenceState.Unresolved || weakReference.isResolved()) return 51;
    weakReference.close();
    final resultFace = initialShape.faces().at(0);
    final resultReference = TopologyReference.fromFace(resultFeature, resultFace);
    resultFace.close();
    if (!resultReference.isResolved()) return 28;

    final initialReferenceShape = baseReference.currentShape();
    if (initialReferenceShape == null || initialReferenceShape.surfaceKind() != CadKit.SurfaceKind.Plane) return 29;

    final serialized = DocumentCodec.encode(document);
    if (serialized == "") return 37;
    final loaded = DocumentCodec.decode(serialized);
    final centimetreDocument = DocumentCodec.decode(DocumentCodec.encode(Document(null, true, "cm")));
    if (centimetreDocument.lengthUnit != "cm" || Math.abs(centimetreDocument.metresPerUnit - 0.01) > 1e-12) return 101;
    if (loaded.featureCount() != 4) return 38;
    final loadedBase = cast(loaded.featureAt(0), BlockFeature);
    final loadedResult = loaded.featureAt(3).currentShape();
    if (loadedResult == null || loadedResult.volume() != originalVolume) return 39;
    final loadedReference = loadedBase.topologyReferenceAt(0);
    if (!loadedReference.isResolved()) return 40;
    if (loadedReference.state != ReferenceState.Remapped || loaded.lastRemapReport.remapped <= 0) return 55;

    final loadedTransaction = loaded.beginTransaction();
    loadedBase.x.set(14.0);
    loadedTransaction.commit();
    loaded.recompute();
    final loadedExpanded = loaded.featureAt(3).currentShape();
    if (loadedExpanded == null || loadedExpanded.volume() <= originalVolume) return 41;
    if (!loaded.undo()) return 42;
    loaded.recompute();
    final loadedUndone = loaded.featureAt(3).currentShape();
    if (loadedUndone == null || loadedUndone.volume() != originalVolume) return 43;
    if (!loaded.redo()) return 44;
    loaded.recompute();
    if (!loadedReference.isResolved()) return 45;
    loaded.close();

    final transaction = document.beginTransaction();
    baseFeature.x.set(12.0);
    transaction.commit();
    document.recompute();
    final expandedShape = resultFeature.currentShape();
    if (expandedShape == null || expandedShape.volume() <= originalVolume) return 30;
    if (!baseReference.isResolved() || !resultReference.isResolved()) return 31;
    if (baseReference.state != ReferenceState.Remapped
      || resultReference.state != ReferenceState.Remapped || document.lastRemapReport.remapped < 2) {
      return 56;
    }
    final expandedReferenceShape = baseReference.currentShape();
    if (expandedReferenceShape == null || expandedReferenceShape.surfaceKind() != CadKit.SurfaceKind.Plane) return 32;

    final transformTransaction = document.beginTransaction();
    toolFeature.x.set(6.0);
    transformTransaction.commit();
    document.recompute();
    if (!resultReference.isResolved() || resultReference.state != ReferenceState.Remapped) return 57;
    if (!document.undo()) return 58;
    document.recompute();

    if (!document.undo()) return 22;
    document.recompute();
    final undoneShape = resultFeature.currentShape();
    if (undoneShape == null || undoneShape.volume() != originalVolume) return 33;
    if (!baseReference.isResolved() || !resultReference.isResolved()) return 34;

    if (!document.redo()) return 24;
    document.recompute();
    final redoneShape = resultFeature.currentShape();
    if (redoneShape == null || redoneShape.volume() <= originalVolume) return 35;
    if (!baseReference.isResolved() || !resultReference.isResolved()) return 36;
    document.close();

    final sweepDocument = Document();
    final sweepBase = sweepDocument.add(BlockFeature.corner(10.0, 20.0, 30.0));
    sweepDocument.recompute();
    final sweepBaseShape = sweepBase.currentShape();
    if (sweepBaseShape == null) return 69;
    final sweepFace = sweepBaseShape.faces().at(0);
    final sweepNormal = sweepFace.normal();
    sweepFace.close();
    final sweepProfile = sweepDocument.add(FaceFeature(sweepBase, 0));
    final sweepExtrude = sweepDocument.add(ExtrudeFeature(sweepProfile,
      sweepNormal.get_x() * 5.0,
      sweepNormal.get_y() * 5.0,
      sweepNormal.get_z() * 5.0));
    final sweepRevolve = sweepDocument.add(RevolveFeature(sweepProfile,
      Vector(),
      Vector.Z(),
      1.5707963267948966));
    final sweepFillet = sweepDocument.add(FilletFeature(sweepBase, 1.0));
    final sweepChamfer = sweepDocument.add(ChamferFeature(sweepBase, 1.0));
    sweepDocument.recompute();
    final sweepExtrudeShape = sweepExtrude.currentShape();
    final sweepRevolveShape = sweepRevolve.currentShape();
    final sweepFilletShape = sweepFillet.currentShape();
    final sweepChamferShape = sweepChamfer.currentShape();
    if (sweepExtrudeShape == null || sweepExtrudeShape.volume() <= 0.0
      || sweepRevolveShape == null || sweepRevolveShape.volume() <= 0.0
      || sweepFilletShape == null || sweepFilletShape.volume() <= 0.0 || sweepChamferShape
      == null || sweepChamferShape.volume() <= 0.0 || sweepProfile.fingerprintData() == null) {
      return 76;
    }
    final sweepTransaction = sweepDocument.beginTransaction();
    sweepBase.x.set(12.0);
    sweepTransaction.commit();
    sweepDocument.recompute();
    final updatedSweepExtrude = sweepExtrude.currentShape();
    if (sweepProfile.currentShape() == null
      || updatedSweepExtrude == null || updatedSweepExtrude.volume() <= 0.0) {
      return 77;
    }
    final sweepSerialized = DocumentCodec.encode(sweepDocument);
    final loadedSweep = DocumentCodec.decode(sweepSerialized);
    if (loadedSweep.featureCount() != 6) return 78;
    final loadedSweep2 = loadedSweep.featureAt(2).currentShape();
    final loadedSweep3 = loadedSweep.featureAt(3).currentShape();
    final loadedSweep4 = loadedSweep.featureAt(4).currentShape();
    final loadedSweep5 = loadedSweep.featureAt(5).currentShape();
    if (loadedSweep2 == null || loadedSweep3 == null || loadedSweep4 == null || loadedSweep5 == null
      || loadedSweep2.volume() <= 0.0 || loadedSweep3.volume() <= 0.0
      || loadedSweep4.volume() <= 0.0 || loadedSweep5.volume() <= 0.0) {
      return 78;
    }
    loadedSweep.close();
    sweepDocument.close();

    final selectedDocument = Document();
    final selectedBase = selectedDocument.add(BlockFeature.corner(10.0, 20.0, 30.0));
    selectedDocument.recompute();
    final selectedBaseShape = selectedBase.currentShape();
    if (selectedBaseShape == null) return 81;
    final selectedParametricEdge = selectedBaseShape.edges().at(0);
    final selectedFilletFeature = selectedDocument.add(FilletFeature(selectedBase, 1.0, [selectedParametricEdge]));
    final selectedChamferFeature = selectedDocument.add(ChamferFeature(selectedBase, 1.0, [selectedParametricEdge]));
    selectedParametricEdge.close();
    selectedDocument.recompute();
    final currentFilletShape = selectedFilletFeature.currentShape();
    final currentChamferShape = selectedChamferFeature.currentShape();
    if (selectedFilletFeature.edgeReferences.length != 1
      || selectedChamferFeature.edgeReferences.length != 1 || !selectedFilletFeature.edgeReferences[0].isResolved()
      || !selectedChamferFeature.edgeReferences[0].isResolved() || currentFilletShape == null
      || currentFilletShape.volume() <= 0.0 || currentChamferShape == null
      || currentChamferShape.volume() <= 0.0) {
      return 82;
    }

    final selectedTransaction = selectedDocument.beginTransaction();
    selectedBase.x.set(12.0);
    selectedTransaction.commit();
    selectedDocument.recompute();
    if (!selectedFilletFeature.edgeReferences[0].isResolved() || !selectedChamferFeature.edgeReferences[0].isResolved()
      || selectedDocument.lastRemapReport.remapped < 2) {
      return 83;
    }

    final selectedSerialized = DocumentCodec.encode(selectedDocument);
    // Wire field IDs are numeric. Check selected edges through both codecs.
    final binarySelected = DocumentCodec.decodeBytes(DocumentCodec.encodeBytes(selectedDocument));
    final binaryFillet = cast(binarySelected.featureAt(1), FilletFeature);
    final binaryChamfer = cast(binarySelected.featureAt(2), ChamferFeature);
    if (binaryFillet.edgeReferences.length != 1 || !binaryFillet.edgeReferences[0].isResolved()
      || binaryChamfer.edgeReferences.length != 1 || !binaryChamfer.edgeReferences[0].isResolved()) {
      return 84;
    }
    binarySelected.close();
    final loadedSelected = DocumentCodec.decode(selectedSerialized);
    if (loadedSelected.featureCount() != 3) return 85;
    final loadedSelectedFillet = cast(loadedSelected.featureAt(1), FilletFeature);
    final loadedSelectedChamfer = cast(loadedSelected.featureAt(2), ChamferFeature);
    final loadedSelectedFilletShape = loadedSelectedFillet.currentShape();
    final loadedSelectedChamferShape = loadedSelectedChamfer.currentShape();
    if (loadedSelectedFillet.edgeReferences.length != 1
      || loadedSelectedChamfer.edgeReferences.length != 1 || !loadedSelectedFillet.edgeReferences[0].isResolved()
      || !loadedSelectedChamfer.edgeReferences[0].isResolved() || loadedSelectedFilletShape == null
      || loadedSelectedFilletShape.volume() <= 0.0 || loadedSelectedChamferShape == null
      || loadedSelectedChamferShape.volume() <= 0.0) {
      return 86;
    }
    loadedSelected.close();
    selectedDocument.close();

    final deletedDocument = Document();
    final deletedBase = deletedDocument.add(BlockFeature.corner(10.0, 20.0, 30.0));
    final deletedCylinder = deletedDocument.add(CylinderAlongFeature.upZ(2.0, 30.0));
    final deletedTool = deletedDocument.add(PlaceFeature.offset(deletedCylinder, 5.0, 10.0, 0.0));
    final deletedSource = deletedDocument.add(BooleanFeature(deletedBase, deletedTool, BooleanOperation.Cut));
    deletedDocument.recompute();
    final deletedSourceShape = deletedSource.currentShape();
    if (deletedSourceShape == null) return 87;
    var deletedEdge:Null<Edge> = null;
    for (index in 0...deletedSourceShape.edges().count()) {
      final candidate = deletedSourceShape.edges().at(index);
      if (deletedEdge == null && candidate.curveKind() == CadKit.CurveKind.Circle) deletedEdge = candidate;
      else candidate.close();
    }
    if (deletedEdge == null) return 88;
    final deletedFillet = deletedDocument.add(FilletFeature(deletedSource, 1.0, [deletedEdge]));
    deletedEdge.close();
    deletedDocument.recompute();
    final deletedTransaction = deletedDocument.beginTransaction();
    deletedTool.x.set(20.0);
    deletedTransaction.commit();
    var deletedFailure:Null<RecomputeError> = null;
    try {
      deletedDocument.recompute();
    } catch (error:Exception) {
      final recomputeError = cast(error, RecomputeError);
      deletedFailure = recomputeError;
    }
    final deletedState = deletedFillet.edgeReferences[0].state;
    final referenceReportCount = deletedState
      == ReferenceState.Deleted ? deletedDocument.lastRemapReport.deleted : deletedDocument.lastRemapReport.unresolved;
    if (deletedFailure == null || (deletedState != ReferenceState.Deleted && deletedState != ReferenceState.Unresolved)
      || deletedFailure.referenceState != deletedState || referenceReportCount != 1) {
      return 89;
    }
    deletedFailure = null;
    try {
      deletedDocument.recompute();
    } catch (error:Exception) {
      final recomputeError = cast(error, RecomputeError);
      deletedFailure = recomputeError;
    }
    final repeatedReportCount = deletedFillet.edgeReferences[0].state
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
      final recomputeError = cast(error, RecomputeError);
      deletedFailure = recomputeError;
    }
    final redoneDeletedState = deletedFillet.edgeReferences[0].state;
    final redoneReferenceReportCount = redoneDeletedState
      == ReferenceState.Deleted ? deletedDocument.lastRemapReport.deleted : deletedDocument.lastRemapReport.unresolved;
    if (deletedFailure == null
      || (redoneDeletedState != ReferenceState.Deleted && redoneDeletedState != ReferenceState.Unresolved)
      || redoneReferenceReportCount != 1 || deletedFailure.referenceState != redoneDeletedState) {
      return 94;
    }
    deletedDocument.close();

    final ambiguousDocument = Document();
    final ambiguousFirst = ambiguousDocument.add(CylinderAlongFeature.upZ(10.0, 100.0));
    final ambiguousSecond = ambiguousDocument.add(CylinderAlongFeature.upZ(10.0, 100.0));
    final ambiguousBase = ambiguousDocument.add(ToolCollectionFeature([ambiguousFirst, ambiguousSecond],
      ["first", "second"]));
    ambiguousDocument.recompute();
    final ambiguousShape = ambiguousBase.currentShape();
    if (ambiguousShape == null) return 96;
    var circularEdge:Null<Edge> = null;
    for (index in 0...ambiguousShape.edges().count()) {
      final candidate = ambiguousShape.edges().at(index);
      if (circularEdge == null && candidate.curveKind() == CadKit.CurveKind.Circle) circularEdge = candidate;
      else candidate.close();
    }
    if (circularEdge == null) return 97;
    final fingerprintShape = circularEdge.cloneShape();
    final ambiguousFingerprint = TopologyFingerprint.capture(fingerprintShape);
    fingerprintShape.close();
    circularEdge.close();
    // Two coincident cylinders: geometry alone cannot tell their rims apart; their names can.
    final ambiguousResolution = TopologyResolver.resolve(ambiguousShape,
      TopologyFingerprint.withoutName(ambiguousFingerprint),
      CadKit.ShapeKind.Edge);
    if (ambiguousResolution.state != ReferenceState.Ambiguous) return 98;
    if (ambiguousFingerprint.name == null || TopologyResolver.resolve(ambiguousShape,
      ambiguousFingerprint,
      CadKit.ShapeKind.Edge).state != ReferenceState.Resolved) {
      return 98;
    }
    final farFingerprint = TopologyFingerprint.fromData({
      kind: CadKit.ShapeKind.Edge,
      surfaceKind: CadKit.SurfaceKind.Unknown,
      curveKind: CadKit.CurveKind.Circle,
      x: 1.0e6,
      y: 1.0e6,
      z: 1.0e6,
      dx: ambiguousFingerprint.dx,
      dy: ambiguousFingerprint.dy,
      dz: ambiguousFingerprint.dz,
      measure: ambiguousFingerprint.measure
    });
    final farResolution = TopologyResolver.resolve(ambiguousShape, farFingerprint, CadKit.ShapeKind.Edge);
    if (farResolution.state != ReferenceState.Unresolved) return 99;
    final nearbyShape = Shape.cylinder(10.0, 100.0);
    var nearbyCircle:Null<Edge> = null;
    for (index in 0...nearbyShape.edges().count()) {
      final candidate = nearbyShape.edges().at(index);
      if (nearbyCircle == null && candidate.curveKind() == CadKit.CurveKind.Circle) nearbyCircle = candidate;
      else candidate.close();
    }
    if (nearbyCircle == null) return 100;
    final nearbyFingerprintShape = nearbyCircle.cloneShape();
    final nearbyFingerprint = TopologyFingerprint.capture(nearbyFingerprintShape);
    nearbyFingerprintShape.close();
    nearbyCircle.close();
    final shiftedNearbyFingerprint = TopologyFingerprint.fromData({
      kind: CadKit.ShapeKind.Edge,
      surfaceKind: CadKit.SurfaceKind.Unknown,
      curveKind: CadKit.CurveKind.Circle,
      x: nearbyFingerprint.x,
      y: nearbyFingerprint.y,
      z: nearbyFingerprint.z + 0.01,
      dx: nearbyFingerprint.dx,
      dy: nearbyFingerprint.dy,
      dz: nearbyFingerprint.dz,
      measure: nearbyFingerprint.measure
    });
    final nearbyResolution = TopologyResolver.resolve(nearbyShape, shiftedNearbyFingerprint, CadKit.ShapeKind.Edge);
    nearbyShape.close();
    if (nearbyResolution.state != ReferenceState.Unresolved) return 101;
    final ambiguousFillet = ambiguousDocument.add(FilletFeature(ambiguousBase,
      1.0,
      null,
      [TopologyFingerprint.withoutName(ambiguousFingerprint)]));
    var ambiguousFailure:Null<RecomputeError> = null;
    try {
      ambiguousDocument.recompute();
    } catch (error:Exception) {
      final recomputeError = cast(error, RecomputeError);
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
