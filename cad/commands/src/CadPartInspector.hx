package materia.cad.commands;

import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.commands.CadCommandService.CadBounds;
import materia.cad.commands.CadCommandService.CadCommandError;
import materia.cad.commands.CadCommandService.CadEdgeInfo;
import materia.cad.commands.CadCommandService.CadFaceInfo;
import materia.cad.commands.CadCommandService.CadFastPreviewCheck;
import materia.cad.commands.CadCommandService.CadHxonSummary;
import materia.cad.commands.CadCommandService.CadInertia;
import materia.cad.commands.CadCommandService.CadPoint;
import materia.cad.commands.CadCommandService.CadTopologySummary;
import materia.cad.commands.CadCommandTypes.DirectBodyList;
import materia.cad.commands.CadCommandTypes.DirectFace;
import materia.cad.commands.CadCommandTypes.DirectFaceList;
import materia.cad.commands.CadCommandTypes.DirectMass;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import materia.cad.commands.CadCommandTypes.ManifoldFeatures;
import materia.cad.commands.CadCommandTypes.PartInspection;
import materia.cad.commands.CadCommandTypes.SheetBendInfo;
import materia.cad.commands.CadCommandTypes.SheetFlatInspection;
import materia.cad.commands.CadPartTargets.PartInput;
import materia.cad.commands.CadPartTargets.Solid;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.parametric.FeatureGraph.ManifoldPreviewSession;
import materia.cad.parametric.FeatureGraphLowerer;
import materia.cad.parametric.ShapeSnapIndex;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetHxon;
import materia.spatial.Radians;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** The read-only `cad.inspect` of `CadCommandHandler`, on the part that `cad` has open or on one a request gives. */
class CadPartInspector implements std.Disposable {
  var preview:Null<ManifoldPreviewSession> = null;

  static final SECTIONS:ReadonlyArray<String> = [
    "summary", "bounds", "mass", "topology", "faces", "bodies", "manifold", "fast_preview", "sheet_flat"
  ];

  public function new(@:borrowed final cad:CadCommandHandler) {}

  public function dispose():Void {
    preview?.close();
    preview = null;
  }

  public function inspect(request:InspectRequest):Result<PartInspection, CadCommandError> {
    final include = request.include ?? ["bounds", "bodies", "faces"];
    for (section in include) {
      if (!SECTIONS.contains(section))
        return Err(CadCommandError("invalid_input", 'Unknown section "$section"', "Known: " + SECTIONS.join(", ")));
    }
    if (request.feature != null) {
      if (request.body != null) return Err(CadCommandError("invalid_input", "Give either feature or body, not both"));
      if (include.contains("mass") && request.density == null)
        return Err(CadCommandError("invalid_input", "The mass of a feature needs a density"));
    }
    return CadPartTargets.on(cad, PartInput(request.path, request.source), part -> inspectPart(part, request, include));
  }

  function inspectPart(part:CadCommandHandler, request:InspectRequest,
      include:Array<String>):Result<PartInspection, CadCommandError> {
    final doc = try CadPartTargets.open(part);
    final body = request.body;
    final density = request.density;
    final mm = doc.document.metresPerUnit * 1000.0;
    var measured:Array<Solid> = [];
    if (request.feature != null) measured = [try featureSolid(doc, request.feature)];
    else measured = try CadPartTargets.solids(doc, body);
    var summary:Null<CadHxonSummary> = null;
    if (include.contains("summary")) summary = CadCommandHandler.summarizeHxon(doc);
    var bounds:Null<CadBounds> = null;
    if (include.contains("bounds")) bounds = boundsOf(measured, mm);
    var bodies:Null<DirectBodyList> = null;
    var mass:Null<DirectMass> = null;
    final weighted = include.contains("mass") && density == null;
    if (include.contains("bodies") || weighted) {
      final listed = try CadPartTargets.bodiesOf(doc, body);
      if (include.contains("bodies")) bodies = listed;
      if (weighted) mass = massOf(listed, body != null);
    }
    if (include.contains("mass") && density != null) {
      var counted = measured;
      if (body == null && counted.length > 1) {
        counted = counted.filter(solid -> doc.bodies.exists(item -> item.name == solid.body && item.metadata.export));
      }
      mass = uniformMass(counted, density, doc.document.metresPerUnit);
    }
    var topology:Null<CadTopologySummary> = null;
    if (include.contains("topology")) {
      var shape:Null<Shape> = null;
      var whole = false;
      if (request.feature != null || body != null) {
        shape = measured[0].shape;
      } else {
        shape = doc.document.outputFeatureOrNull()?.currentShape();
        whole = true;
      }
      if (shape == null) return Err(CadCommandError("no_shape", "The document has no evaluated shape"));
      try topology = topologyOf(doc, shape, whole, request.limit)
      catch (error:Exception) return Err(CadCommandError("measure_failed", error.message));
    }
    var faces:Null<DirectFaceList> = null;
    if (include.contains("faces")) faces = try listFaces(doc, body, request.faceKind, request.limit);
    var manifold:Null<ManifoldFeatures> = null;
    if (include.contains("manifold")) manifold = try meshFeatures(part, doc, body, request.circularSegments);
    var fastPreview:Null<CadFastPreviewCheck> = null;
    if (include.contains("fast_preview")) fastPreview = checkFastPreview(doc, request.circularSegments);
    var sheetFlat:Null<SheetFlatInspection> = null;
    if (include.contains("sheet_flat")) {
      try sheetFlat = sheetFlatOf(doc)
      catch (error:Exception) return Err(CadCommandError("measure_failed", error.message));
    }
    return Ok(PartInspection(summary, bounds, mass, topology, faces, bodies, manifold, fastPreview, sheetFlat));
  }

  /** Meshes `doc` on Manifold, keeping the session between calls on the open part only. */
  function meshFeatures(part:CadCommandHandler, doc:DocumentHxon, body:Null<String>,
      circularSegments:Int):Result<ManifoldFeatures, CadCommandError> {
    if (part == cad) {
      final kept = preview ?? ManifoldPreviewSession();
      preview = kept;
      return manifoldFeatures(doc, kept, body, circularSegments);
    }
    final session = ManifoldPreviewSession();
    defer session.close();
    return manifoldFeatures(doc, session, body, circularSegments);
  }

  @:borrowed static function featureSolid(doc:DocumentHxon, id:Int):Result<Solid, CadCommandError> {
    final feature = doc.document.featureById(id);
    if (feature == null || !feature.active) return Err(CadCommandError("unknown_feature", 'No feature $id'));
    final shape = feature.currentShape();
    return shape == null
      ? Err(CadCommandError("no_shape", "The document has no evaluated shape")) : Ok(Solid(null, shape, feature));
  }

  /** Mass properties of `picked` as solids of one `density`, about their common centre of mass. */
  static function uniformMass(picked:Array<Solid>, density:Float, metres:Float):DirectMass {
    final parts = [for (solid in picked) solid.shape.massProperties()];
    var volume = 0.0;
    var area = 0.0;
    var moment = Vec3(0.0, 0.0, 0.0);
    for (properties in parts) {
      final center = properties.centerOfMass;
      volume += properties.volume;
      area += properties.surfaceArea;
      moment = Vec3(moment.x + center.x * properties.volume, moment.y + center.y * properties.volume,
        moment.z + center.z * properties.volume);
    }
    final center = volume > 0.0 ? moment.scale(1.0 / volume) : moment;
    // Inertia for unit density is a length to the fifth power.
    final unit = density * metres.pow(5);
    var xx = 0.0;
    var yy = 0.0;
    var zz = 0.0;
    var xy = 0.0;
    var xz = 0.0;
    var yz = 0.0;
    for (properties in parts) {
      final own = properties.centerOfMass;
      final inertia = properties.inertia;
      final weight = properties.volume;
      final x = own.x - center.x;
      final y = own.y - center.y;
      final z = own.z - center.z;
      xx += inertia.xx + weight * (y * y + z * z);
      yy += inertia.yy + weight * (x * x + z * z);
      zz += inertia.zz + weight * (x * x + y * y);
      xy += inertia.xy - weight * x * y;
      xz += inertia.xz - weight * x * z;
      yz += inertia.yz - weight * y * z;
    }
    final mm = metres * 1000.0;
    return DirectMass(volume * mm * mm * mm, volume * metres.pow(3) * density,
      CadPoint(center.x * mm, center.y * mm, center.z * mm), area * metres * metres,
      CadInertia(xx * unit, yy * unit, zz * unit, xy * unit, xz * unit, yz * unit));
  }

  /** Faces and edges of `shape`; `whole` when it is the part's result, whose faces have owners. */
  static function topologyOf(doc:DocumentHxon, shape:Shape, whole:Bool, limit:Int):CadTopologySummary {
    final faceIndex = whole ? doc.faceIndex() : null;
    final faceNames = shape.elementNames(CadKit.ShapeKind.Face);
    final edgeNames = shape.elementNames(CadKit.ShapeKind.Edge);
    final faceCount = shape.subshapeCount(CadKit.ShapeKind.Face);
    final edgeCount = shape.subshapeCount(CadKit.ShapeKind.Edge);

    final faces:Array<CadFaceInfo> = [];
    for (i in 0...(faceCount < limit ? faceCount : limit)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      final c = face.center();
      final n = face.faceNormal();
      var name = faceIndex?.names?.get(i);
      if (name == null && i < faceNames.length && faceNames[i] != "") name = faceNames[i];
      faces.push(CadFaceInfo(i, name, faceIndex?.owners?.get(i), surfaceLabel(face.surfaceKind()), face.faceArea(),
        CadPoint(c.get_x(), c.get_y(), c.get_z()), CadPoint(n.get_x(), n.get_y(), n.get_z())));
    }

    final edges:Array<CadEdgeInfo> = [];
    for (i in 0...(edgeCount < limit * 2 ? edgeCount : limit * 2)) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      final box = edge.bounds();
      final low = box.get_min();
      final high = box.get_max();
      final tangent = edge.tangentAt(0.5);
      final name = i < edgeNames.length && edgeNames[i] != "" ? edgeNames[i] : null;
      edges.push(CadEdgeInfo(i, name, curveLabel(edge.curveKind()), edge.edgeLength(),
        CadPoint((low.get_x() + high.get_x()) * 0.5, (low.get_y() + high.get_y()) * 0.5,
        (low.get_z() + high.get_z()) * 0.5),
        CadPoint(tangent.get_x(), tangent.get_y(), tangent.get_z())));
    }

    return CadTopologySummary(shape.subshapeCount(CadKit.ShapeKind.Solid), faceCount, edgeCount,
      shape.subshapeCount(CadKit.ShapeKind.Vertex), shape.hasSolidBoundary(), faces, edges);
  }

  /** Whether `doc` lowers to the Manifold fast preview, and how its volume compares with the OCCT one. */
  static function checkFastPreview(doc:DocumentHxon, circularSegments:Int):CadFastPreviewCheck {
    final occtVolume = doc.result().volume();
    final profiles = FeatureGraphLowerer.solvedProfilesFromDocument(doc, 32);
    final lowered = FeatureGraphLowerer.tryLowerDocument(doc.hxon, profiles);
    if (lowered == null) {
      return CadFastPreviewCheck(false, false, 0, 0, 0.0, occtVolume, 0.0,
        "Part uses B-Rep features outside the flat FeatureGraph subset (uses OCCT or prefix cache during drag)");
    }
    return switch BlueprintCompiler.compileLoweredFastPreviewMesh("mcp-check", lowered, circularSegments, false) {
      case Ok(mesh):
        final error = Math.abs(occtVolume) > 1e-9 ? Math.abs(mesh.volume - occtVolume) / Math.abs(occtVolume) : 0.0;
        CadFastPreviewCheck(true, mesh.watertight, mesh.triangleCount, mesh.skippedBrepOps, mesh.volume, occtVolume,
          error, null);
      case Err(reason):
        CadFastPreviewCheck(true, false, 0, 0, 0.0, occtVolume, 1.0, reason);
    };
  }

  static function surfaceLabel(kind:CadKit.SurfaceKind):String return switch kind {
    case Plane: "plane";
    case Cylinder: "cylinder";
    case Cone: "cone";
    case Sphere: "sphere";
    case Torus: "torus";
    case Bezier: "bezier";
    case BSpline: "bspline";
    case Unknown: "unknown";
  }

  static function curveLabel(kind:CadKit.CurveKind):String return switch kind {
    case Line: "line";
    case Circle: "circle";
    case Ellipse: "ellipse";
    case Hyperbola: "hyperbola";
    case Parabola: "parabola";
    case Bezier: "bezier";
    case BSpline: "bspline";
    case Offset: "offset";
    case Unknown: "unknown";
  }

  /** The box around every solid of `picked`, in millimetres. */
  static function boundsOf(picked:Array<Solid>, mm:Float):CadBounds {
    var low = Vec3(Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY);
    var high = Vec3(Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY);
    for (solid in picked) {
      final box = solid.shape.bounds();
      final min = box.get_min();
      final max = box.get_max();
      low = Vec3(Math.min(low.x, min.get_x() * mm), Math.min(low.y, min.get_y() * mm),
        Math.min(low.z, min.get_z() * mm));
      high = Vec3(Math.max(high.x, max.get_x() * mm), Math.max(high.y, max.get_y() * mm),
        Math.max(high.z, max.get_z() * mm));
    }
    return CadBounds(CadPoint(low.x, low.y, low.z), CadPoint(high.x, high.y, high.z),
      CadPoint(high.x - low.x, high.y - low.y, high.z - low.z));
  }

  /** Totals the exported bodies of `list`, or all of it when one body was asked for. */
  static function massOf(list:DirectBodyList, single:Bool):DirectMass {
    var volume = 0.0;
    var mass = 0.0;
    var complete = true;
    var moment = Vec3(0.0, 0.0, 0.0);
    for (body in list.bodies) {
      if (!single && !body.exported) continue;
      volume += body.volumeMm3;
      final own = body.massKg;
      if (own == null) {
        complete = false;
        continue;
      }
      mass += own;
      final center = body.centerOfMassMm;
      moment = Vec3(moment.x + center.x * own, moment.y + center.y * own, moment.z + center.z * own);
    }
    if (!complete || mass <= 0.0) return DirectMass(volume, null, null);
    return DirectMass(volume, mass, CadPoint(moment.x / mass, moment.y / mass, moment.z / mass));
  }

  /** The bend table of a sheet-metal part; a part that is not sheet metal has no bends. */
  static function sheetFlatOf(doc:DocumentHxon):SheetFlatInspection {
    final feature = SheetHxon.sheetFeature(doc);
    if (feature == null) return SheetFlatInspection(false, null, []);
    final bends:Array<SheetBendInfo> = [
      for (bend in FlatPattern.of(feature.sheet()).bends()) SheetBendInfo(bend.id, bend.up() ? "up" : "down",
        Radians.of(bend.angle).toDegrees().value, bend.innerRadius, bend.allowance, bend.length())
    ];
    return SheetFlatInspection(true, feature.sheet().material?.id, bends);
  }

  static function manifoldFeatures(doc:DocumentHxon, session:ManifoldPreviewSession, body:Null<String>,
      circularSegments:Int):Result<ManifoldFeatures, CadCommandError> {
    final profiles = FeatureGraphLowerer.solvedProfilesFromDocument(doc, 32);
    final lowered = FeatureGraphLowerer.tryLowerDocument(doc.hxon, profiles, null, null, body != null);
    if (lowered == null) {
      return Ok(ManifoldFeatures(false, "Part uses B-Rep features outside the flat FeatureGraph subset", false, 0, 0,
        0, 0, 0, Map()));
    }
    final program = try FeatureGraphProgram.fromFeatures(lowered.features, circularSegments, lowered.tagPrefix,
      lowered.outputFeatureId, "mcp", lowered.importedMeshes, lowered.bodies)
      .mapErr(reason -> CadCommandError("preview_failed", reason));
    var output:Null<Int> = null;
    if (body != null) {
      output = program.bodyOutputs.get(body);
      if (output == null) return Err(CadPartTargets.unknownBody(body, doc));
    }
    final run = try session.execute(program, {outputOpIndex: output, circularSegments: circularSegments})
      .mapErr(reason -> CadCommandError("preview_failed", reason));
    final counts = Map<String, Int>();
    for (face in 0...run.faceOpMap.length) {
      final id = run.featureIdForFace(program, face);
      if (id == null) continue;
      final block = authoredId(doc, id);
      counts.set(block, (counts.get(block) ?? 0) + 1);
    }
    final mm = doc.document.metresPerUnit * 1000.0;
    return Ok(ManifoldFeatures(true, null, run.watertight, run.volume * mm * mm * mm, run.triangleCount,
      run.skippedBrepOps, run.reusedOps, run.executedOps, counts));
  }

  /** The block that lowering made `id` from, which it suffixes for a tool, half or step of that block. */
  static function authoredId(doc:DocumentHxon, id:String):String {
    final split = id.splitOnce("__");
    final block = split != null && !split.before.isEmpty() ? split.before : id;
    return doc.blockById(block) == null ? id : block;
  }

  static function listFaces(doc:DocumentHxon, body:Null<String>, only:Null<String>,
      limit:Int):Result<DirectFaceList, CadCommandError> {
    final mm = doc.document.metresPerUnit * 1000.0;
    final faces:Array<DirectFace> = [];
    var total = 0;
    for (solid in try CadPartTargets.solids(doc, body)) {
      final shape = solid.shape;
      final index = ShapeSnapIndex(shape, mm);
      for (i in 0...index.faceCount()) {
        final face = shape.subshape(CadKit.ShapeKind.Face, i);
        defer face.close();
        final surface = face.surfaceKind();
        final kind = switch surface {
          case Plane: "plane";
          case Cylinder: "cylinder";
          default: "other";
        };
        if (only != null && only != kind) continue;
        total++;
        if (faces.length >= limit) continue;
        final read = index.face(i);
        final plane = read?.plane;
        final cylinder = read?.cylinder;
        final center = face.center();
        final origin = plane?.origin ?? cylinder?.center
          ?? Vec3(center.get_x(), center.get_y(), center.get_z()).scale(mm);
        final name = shape.elementName(CadKit.ShapeKind.Face, i);
        final strong = ElementNames.isStrong(name);
        faces.push(DirectFace(i, strong ? name : null, strong ? ElementNames.label(name) : null, kind, solid.body,
          list(origin), plane == null ? null : list(plane.normal), cylinder == null ? null : list(cylinder.axis),
          cylinder?.radius, cylinder == null ? null : cylinder.radius * 2.0, face.faceArea() * mm * mm,
          plane == null ? null : FaceTopologyQuery.findOppositeFaceDistance(shape, ByIndex(i), mm),
          face.subshapeCount(CadKit.ShapeKind.Wire)));
      }
    }
    return Ok(DirectFaceList(total, faces));
  }

  static function list(value:Vec3):Array<Float> return [value.x, value.y, value.z];
}
