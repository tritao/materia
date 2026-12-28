import CadDirectMcpService.DirectBody;
import CadDirectMcpService.DirectBodyList;
import CadDirectMcpService.DirectFace;
import CadDirectMcpService.DirectFaceList;
import CadDirectMcpService.InspectFacesRequest;
import CadDirectMcpService.ManifoldFeatures;
import CadDirectMcpService.ManifoldFeaturesRequest;
import CadDirectMcpService.OffsetFaceRequest;
import CadDirectMcpService.OffsetFaceResult;
import CadDirectMcpService.PushPullRequest;
import CadDirectMcpService.PushPullResult;
import CadDirectMcpService.SetMaterialRequest;
import CadDirectMcpService.SetMaterialResult;
import cadkit.ElementNames;
import cadkit.Shape;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadCommandService.CadBounds;
import cadkit.commands.CadCommandService.CadCommandError;
import cadkit.commands.CadCommandService.CadPoint;
import cadkit.commands.CadCommandService.EditHxonFieldRequest;
import cadkit.ir.FeatureGraphProgram;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonCompiler.BodyOutput;
import cadkit.parametric.FaceTopologyQuery;
import cadkit.parametric.FaceTopologyQuery.FaceSelector;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureGraph.ManifoldPreviewSession;
import cadkit.parametric.FeatureGraphLowerer;
import cadkit.parametric.HxonBlockWriter;
import cadkit.parametric.ShapeSnapIndex;
import materialkit.MaterialLibrary;
import spatialkit.Vec3;
import std.document.Block;
import std.document.StructureEdit;
import std.json.Json;
import std.schema.HxonDocument;

/** A solid that faces are picked on: a named body, or the part's result. */
private struct Solid {
  /** The body's name; null for the result of a part without named bodies. */
  public final body:Null<String>;
  @:borrowed public final shape:Shape;
  @:borrowed public final feature:Feature;
}

/** A flat face picked for an edit, with the solid it is on. */
private struct PickedFace {
  public final solid:Solid;
  public final sketch:CadFaceSketch;
  public final volumeMm3:Float;
}

/** A face extrusion to append: a pad for a positive distance, a pocket for a negative one. */
private struct Extrusion {
  public final sketchId:String;
  public final distanceMm:Float;
  public final throughAll:Bool;
}

/** The `.part.hxon` source with a feature added, and the ID of that feature. */
private struct Appended {
  public final source:String;
  public final id:String;
}

/** Carries out `CadDirectMcpService` on the part that `cad` has open. */
class CadDirectMcpHandler implements CadDirectMcpService implements std.Disposable {
  /** Kept between queries so that a run reuses what the last one computed. */
  var preview:Null<ManifoldPreviewSession> = null;

  public function new(final cad:CadCommandHandler) {}

  public function dispose():Void {
    preview?.close();
    preview = null;
  }

  public function inspectFaces(request:InspectFacesRequest):Result<DirectFaceList, CadCommandError> {
    final given = request.source;
    if (given == null) return listFaces(try open(), request);
    final doc = try compile(given, cad.hxonDocument);
    defer doc.close();
    return listFaces(doc, request);
  }

  public function pushPull(request:PushPullRequest):Result<PushPullResult, CadCommandError> {
    final doc = try open();
    final delta = request.deltaMm;
    if (!Math.isFinite(delta) || (Math.abs(delta) < 1e-4 && !request.throughAll))
      return Err(CadCommandError("invalid_input", "deltaMm must be a distance other than zero"));
    final picked = try pick(doc, request.face, request.faceIndex, request.body);
    final profile = picked.sketch.profile;
    if (!profile.isExact) {
      return Err(CadCommandError("unsupported_face",
        "The face has a freeform edge, which a sketch cannot copy exactly"));
    }
    final wall = profile.oppositeFaceDistanceMm;
    if (request.throughAll && (delta > 0 || wall == null))
      return Err(CadCommandError("invalid_input", "throughAll needs a wall behind the face and no positive deltaMm"));
    final through = wall != null && (request.throughAll || (delta < 0 && -delta >= wall - 1e-6));
    final distance = through && wall != null ? -wall : delta;
    if (through && profile.areaMm2 * -distance >= picked.volumeMm3 * (1.0 - 1e-6))
      return Err(CadCommandError("invalid_edit", "That cut would remove the whole part"));
    final alloc = HxonBlockWriter.nextId(doc, "f", labels(doc), "Face outline");
    final outline = picked.sketch.outline('Face outline ${alloc.number}', alloc.id);
    final staged = try insert(doc.hxon, outline);
    final appended = try extrude(doc, staged, picked, Extrusion(alloc.id, distance, through));
    final next = try commit(appended.source);
    final after = try volumeAfter(next, picked.solid.body);
    var mode = distance > 0 ? "pad" : "pocket";
    if (through) mode = "through_cut";
    return Ok(PushPullResult(true, mode, picked.sketch.faceName,
      distance, picked.volumeMm3, after, after - picked.volumeMm3, next.source));
  }

  public function offsetFace(request:OffsetFaceRequest):Result<OffsetFaceResult, CadCommandError> {
    final doc = try open();
    final offset = request.offsetMm;
    final depth = request.extrudeMm;
    if (!Math.isFinite(offset) || (depth != null && (!Math.isFinite(depth) || Math.abs(depth) < 1e-4)))
      return Err(CadCommandError("invalid_input", "offsetMm and extrudeMm must be finite, and extrudeMm not zero"));
    if (offset == 0.0 && depth == null) return Err(CadCommandError("invalid_input", "offsetMm must not be zero"));
    final picked = try pick(doc, request.face, request.faceIndex, request.body);
    final profile = picked.sketch.profile;
    final loop = try FaceTopologyQuery.offsetLoop(profile.outer, offset)
      .mapErr(reason -> CadCommandError("invalid_offset", reason));
    final alloc = HxonBlockWriter.nextId(doc, "f", labels(doc), "Face offset");
    final sketch = picked.sketch.drawn('Face offset ${alloc.number}', alloc.id, [loop]);
    final staged = try insert(doc.hxon, sketch);
    var source = staged.source;
    var extrudeId:Null<String> = null;
    if (depth != null) {
      final wall = profile.oppositeFaceDistanceMm;
      final through = wall != null && depth < 0 && -depth >= wall - 1e-6;
      final distance = through && wall != null ? -wall : depth;
      final appended = try extrude(doc, staged, picked, Extrusion(alloc.id, distance, through));
      source = appended.source;
      extrudeId = appended.id;
    }
    final next = try commit(source);
    return Ok(OffsetFaceResult(true, picked.sketch.faceName, offset, alloc.id, extrudeId,
      try volumeAfter(next, picked.solid.body), next.source));
  }

  public function inspectBodies():Result<DirectBodyList, CadCommandError>
    return bodiesOf(try open());

  public function setMaterial(request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError> {
    final doc = try open();
    final material = MaterialLibrary.resolve(request.material);
    if (material == null) {
      return Err(CadCommandError("unknown_material", 'Unknown material "${request.material}"',
        "Known: " + [for (item in MaterialLibrary.all()) item.id].join(", ")));
    }
    final source = try withMaterial(doc, request.body, material.id);
    final next = try commit(source);
    return Ok(SetMaterialResult(true, material.id, material.physical.density, try bodiesOf(next), next.source));
  }

  public function queryManifoldFeatures(request:ManifoldFeaturesRequest):Result<ManifoldFeatures, CadCommandError> {
    final doc = try open();
    final body = request.body;
    final profiles = FeatureGraphLowerer.solvedProfilesFromDocument(doc, 32);
    final lowered = FeatureGraphLowerer.tryLowerDocument(doc.hxon, profiles, null, null, body != null);
    if (lowered == null) {
      return Ok(ManifoldFeatures(false, "Part uses B-Rep features outside the flat FeatureGraph subset", false, 0, 0,
        0, 0, 0, Map()));
    }
    final program = try FeatureGraphProgram.fromFeatures(lowered.features, request.circularSegments, lowered.tagPrefix,
      lowered.outputFeatureId, "mcp", lowered.importedMeshes, lowered.bodies)
      .mapErr(reason -> CadCommandError("preview_failed", reason));
    var output:Null<Int> = null;
    if (body != null) {
      output = program.bodyOutputs.get(body);
      if (output == null) return Err(unknownBody(body, doc));
    }
    final session = preview ?? ManifoldPreviewSession();
    preview = session;
    final run = try session.execute(program, {outputOpIndex: output, circularSegments: request.circularSegments})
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
    final suffix = id.indexOf("__");
    final block = suffix > 0 ? id.substring(0, suffix) : id;
    return doc.blockById(block) == null ? id : block;
  }

  function open():Result<DocumentHxon, CadCommandError> {
    final active = cad.hxonDocument;
    return active == null
      ? Err(CadCommandError("no_document", "No .part.hxon document is open; call cad.open_hxon first")) : Ok(active);
  }

  static function compile(source:String, like:Null<DocumentHxon>):Result<DocumentHxon, CadCommandError>
    return DocumentHxon.parse(source, extensions: like?.extensions)
      .mapErr(reason -> CadCommandError("recompute_failed", reason));

  /** Publish `source` as one undoable edit of the open part; a source that does not compile changes nothing. */
  function commit(source:String):Result<DocumentHxon, CadCommandError> {
    final active = try open();
    final next = try compile(source, active);
    // The CAD handler records undo only for field edits, so write the unit back unchanged to record this state.
    final root = active.hxon.document.roots[0];
    final key = root.id ?? active.hxon.blockPath(root);
    final unchanged = EditHxonFieldRequest(key, "length_unit", Json.print(Text(active.part.length_unit)));
    if (cad.editHxonField(unchanged) is Err(failure)) {
      next.close();
      return Err(failure);
    }
    cad.openHxonDocument(next, false);
    return Ok(next);
  }

  // --- Solids and faces ---------------------------------------------------------------------

  static function bodySolid(body:BodyOutput):Result<Solid, CadCommandError> {
    final shape = body.output.currentShape();
    return shape == null
      ? Err(CadCommandError("no_shape", 'Body "${body.name}" has no evaluated shape'))
      : Ok(Solid(body.name, shape, body.output));
  }

  static function resultSolid(doc:DocumentHxon):Solid
    return Solid(doc.bodies.length == 1 ? doc.bodies[0].name : null, doc.result(), doc.document.outputFeature());

  /** The body named `name`; without a name every body of a multi-body part, and else the part's result. */
  static function solids(doc:DocumentHxon, name:Null<String>):Result<Array<Solid>, CadCommandError> {
    if (name != null) {
      final body = doc.bodies.find(item -> item.name == name);
      return body == null ? Err(unknownBody(name, doc)) : Ok([try bodySolid(body)]);
    }
    if (doc.bodies.length <= 1) return Ok([resultSolid(doc)]);
    final all:Array<Solid> = [];
    for (body in doc.bodies) all.push(try bodySolid(body));
    return Ok(all);
  }

  static function unknownBody(name:String, doc:DocumentHxon):CadCommandError
    return CadCommandError("unknown_body", 'No body is named "$name"',
      "Bodies: " + [for (body in doc.bodies) body.name].join(", "));

  static function listFaces(doc:DocumentHxon, request:InspectFacesRequest):Result<DirectFaceList, CadCommandError> {
    final mm = doc.document.metresPerUnit * 1000.0;
    final faces:Array<DirectFace> = [];
    var total = 0;
    for (solid in try solids(doc, request.body)) {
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
        if (request.kind != null && request.kind != kind) continue;
        total++;
        if (faces.length >= request.limit) continue;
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

  /** The solid and flat face an edit names, by persistent name or by index. */
  static function pick(doc:DocumentHxon, name:Null<String>, index:Null<Int>,
      body:Null<String>):Result<PickedFace, CadCommandError> {
    if ((name == null) == (index == null))
      return Err(CadCommandError("invalid_input", "Give exactly one of face and faceIndex"));
    final selector:FaceSelector = name != null ? ByName(name) : ByIndex(index ?? 0);
    final candidates = try solids(doc, body);
    var solid:Null<Solid> = null;
    var found = -1;
    if (candidates.length > 1 && name == null)
      return Err(CadCommandError("ambiguous_body", "Give body as well as faceIndex on a multi-body part"));
    for (candidate in candidates) {
      if (FaceTopologyQuery.resolveFace(candidate.shape, selector) is Ok(at)) {
        if (solid != null) return Err(CadCommandError("ambiguous_body", 'Several bodies have "$name"; give body'));
        solid = candidate;
        found = at;
      }
    }
    if (solid == null) return Err(noFace("unknown_face", "No such face", candidates));
    if (!isFlat(solid.shape, found)) return Err(noFace("not_planar", "The face is not flat", candidates));
    final solidId = blockIdOf(doc, solid.feature);
    if (solidId == null) {
      return Err(CadCommandError("unsupported_body",
        "The solid of this face was not made by a block with its own #id (such as the second half of a split); "
        + "give it an operation with an #id first"));
    }
    final sketch = try CadFaceSketch.of(doc, solid.shape, solidId, found)
      .mapErr(reason -> CadCommandError("unsupported_face", reason));
    final mm = doc.document.metresPerUnit * 1000.0;
    return Ok(PickedFace(solid, sketch, solid.shape.volume() * mm * mm * mm));
  }

  static function isFlat(shape:Shape, index:Int):Bool {
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    return face.surfaceKind() == CadKit.SurfaceKind.Plane;
  }

  static function noFace(code:String, message:String, candidates:Array<Solid>):CadCommandError {
    final names:Array<String> = [];
    for (solid in candidates) {
      for (i in 0...solid.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        if (!isFlat(solid.shape, i)) continue;
        final name = solid.shape.elementName(CadKit.ShapeKind.Face, i);
        if (ElementNames.isStrong(name)) names.push(name);
      }
    }
    return CadCommandError(code, message, "Flat faces: " + names.join(", "));
  }

  static function blockIdOf(doc:DocumentHxon, feature:Feature):Null<String> {
    function search(block:Block):Null<String> {
      final id = block.id;
      if (id != null && doc.featureByBlockId(id) == feature) return id;
      for (child in block.children) {
        final found = search(child);
        if (found != null) return found;
      }
      return null;
    }
    return search(doc.hxon.document.roots[0]);
  }

  // --- Source edits -------------------------------------------------------------------------

  static function labels(doc:DocumentHxon):Array<String> return [for (step in doc.timeline()) step.label];

  static function insert<T>(hxon:HxonDocument<T>, block:String):Result<HxonDocument<T>, CadCommandError>
    return hxon.restructure([StructureEdit.Insert(hxon.document.roots[0], block)])
      .mapErr(reason -> CadCommandError("invalid_edit", reason));

  static function setOutput<T>(hxon:HxonDocument<T>, key:String, id:String):Result<HxonDocument<T>, CadCommandError>
    return hxon.setField(key, "output", Json.print(Text(id)))
      .mapErr(reason -> CadCommandError("invalid_edit", reason));

  /** Append a pad or pocket to `staged`, moving a declared part or body output from the picked solid to it. */
  static function extrude<T>(doc:DocumentHxon, staged:HxonDocument<T>, picked:PickedFace,
      spec:Extrusion):Result<Appended, CadCommandError> {
    final cut = spec.distanceMm < 0.0;
    final label = cut ? "Pocket" : "Pad";
    final alloc = HxonBlockWriter.nextId(doc, "b", labels(doc), label);
    final block = HxonBlockWriter.block("extrude", '$label ${alloc.number}', alloc.id)
      .ref("source", spec.sketchId).text("operation", cut ? "pocket" : "pad");
    // Cutting through everything would also cut whatever lies behind this wall.
    if (spec.throughAll && picked.sketch.profile.clearBeyondOpposite) block.bool("through_all", true);
    else block.lengthMm("amount", Math.abs(spec.distanceMm).roundTo(6));
    var next = try insert(staged, block.build());
    function isPicked(output:Null<String>):Bool
      return output != null && doc.featureByBlockId(output) == picked.solid.feature;
    final root = doc.hxon.document.roots[0];
    if (isPicked(doc.part.output)) next = try setOutput(next, root.id ?? doc.hxon.blockPath(root), alloc.id);
    for (body in doc.part.body) {
      final id = body.header.id;
      if (id != null && isPicked(body.output)) next = try setOutput(next, id, alloc.id);
    }
    return Ok(Appended(next.source, alloc.id));
  }

  static function volumeAfter(doc:DocumentHxon, body:Null<String>):Result<Float, CadCommandError> {
    final named = doc.bodies.length > 1 ? doc.bodies.find(item -> item.name == body) : null;
    final shape = named == null ? doc.result() : (try bodySolid(named)).shape;
    final mm = doc.document.metresPerUnit * 1000.0;
    return Ok(shape.volume() * mm * mm * mm);
  }

  // --- Bodies and materials -----------------------------------------------------------------

  static function bodiesOf(doc:DocumentHxon):Result<DirectBodyList, CadCommandError> {
    final mm = doc.document.metresPerUnit * 1000.0;
    final bodies:Array<DirectBody> = [];
    var total = 0.0;
    var complete = true;
    for (body in doc.bodies) {
      final shape = (try bodySolid(body)).shape;
      final authored = body.metadata.material ?? doc.part.material;
      final material = authored == null ? null : MaterialLibrary.resolve(authored);
      final density = material?.physical?.density;
      final properties = shape.massProperties();
      final volume = properties.volume * mm * mm * mm;
      final mass = density == null ? null : density * volume * 1e-9;
      if (body.metadata.export) {
        if (mass == null) complete = false;
        else total += mass;
      }
      final box = shape.bounds();
      final low = box.get_min();
      final high = box.get_max();
      final center = properties.centerOfMass;
      bodies.push(DirectBody(body.name, body.metadata.export, material?.id, density, volume, mass,
        CadPoint(center.x * mm, center.y * mm, center.z * mm),
        CadBounds(CadPoint(low.get_x() * mm, low.get_y() * mm, low.get_z() * mm),
        CadPoint(high.get_x() * mm, high.get_y() * mm, high.get_z() * mm),
        CadPoint((high.get_x() - low.get_x()) * mm, (high.get_y() - low.get_y()) * mm,
        (high.get_z() - low.get_z()) * mm)),
        shape.subshapeCount(CadKit.ShapeKind.Face)));
    }
    return Ok(DirectBodyList(bodies, total, complete));
  }

  /** The source with `material` on the part, or on the `body` block of the body named `name`. */
  static function withMaterial(doc:DocumentHxon, name:Null<String>,
      material:String):Result<String, CadCommandError> {
    final root = doc.hxon.document.roots[0];
    final value = Json.print(Text(material));
    function assign(key:String):Result<String, CadCommandError>
      return doc.hxon.setField(key, "material", value).map(next -> next.source)
        .mapErr(reason -> CadCommandError("invalid_edit", reason));
    if (name == null) return assign(root.id ?? doc.hxon.blockPath(root));
    final body = doc.bodies.find(item -> item.name == name);
    if (body == null) return Err(unknownBody(name, doc));
    final declared = root.children.find(child -> child.kind == "body"
      && (child.labels.length > 0 ? child.labels[0].trim() : child.id) == name);
    if (declared != null) return assign(declared.id ?? doc.hxon.blockPath(declared));
    // A body named only by its features gets a block; that block then also decides whether it is exported.
    final alloc = HxonBlockWriter.nextId(doc, "mat");
    final block = HxonBlockWriter.block("body", name, alloc.id).text("material", material);
    if (!body.metadata.export) block.bool("export", false);
    return Ok((try insert(doc.hxon, block.build())).source);
  }
}
