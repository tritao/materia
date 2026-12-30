package materia.cad.commands;

import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.commands.CadCommandService.CadCommandError;
import materia.cad.commands.CadCommandTypes.EditFaceRequest;
import materia.cad.commands.CadCommandTypes.EditFaceResult;
import materia.cad.commands.CadCommandTypes.SetMaterialRequest;
import materia.cad.commands.CadCommandTypes.SetMaterialResult;
import materia.cad.commands.CadPartTargets.PartInput;
import materia.cad.commands.CadPartTargets.Solid;
import materia.cad.ir.SolidEdit.RadiusStop;
import materia.cad.ir.SolidEdit.SolidEdits;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.FaceSketchWriter.FaceSketchTarget;
import materia.cad.parametric.FaceTopologyQuery.FaceSelector;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.parametric.HxonEdgePicks;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyResolver;
import materia.material.MaterialLibrary;
import std.bytes.Bytes;
import std.document.Block;
import std.document.StructureEdit;
import std.fs.Files;
import std.json.Json;
import std.schema.HxonDocument;

/** A flat face picked for an edit, with the solid it is on. */
private struct PickedFace {
  public final solid:Solid;
  public final sketch:FaceSketchTarget;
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

/** The solid a face or edge edit works on, and the block that made it. */
private struct EditTarget {
  public final solid:Solid;
  public final sourceId:String;
}

/** A face edit ready to be written: the solid, and the fields that choose its faces. */
private struct FaceEdit {
  public final target:EditTarget;
  public final fields:(HxonBlockWriter) -> Void;
}

/** What a face edit was asked to work on, one way or another. */
private struct FaceRequest {
  public final faces:Null<Array<String>>;
  public final indices:Null<Array<Int>>;
  public final madeBy:Null<String>;
  public final selector:Null<String>;
  public final radiusMm:Null<Float>;
  public final block:Null<String>;
  public final body:Null<String>;
}

/** The part after a block was added to it. */
private struct Edited {
  public final id:String;
  public final source:String;
  @:borrowed public final shape:Shape;
  public final volumeBeforeMm3:Float;
  public final volumeAfterMm3:Float;
  public final faceCountBefore:Int;
}

/**
 * Face editing and materials for `CadCommandHandler`, on the part that it has open or on one a request gives, which
 * lives in a handler of its own for the call.
 */
class CadFaceEditor {
  public function new() {}

  public function editFace(cad:CadCommandHandler, request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    try checkModeFields(request);
    return editing(cad, PartInput(request.path, request.source), request.write, part -> applyEdit(part, request));
  }

  public function setMaterial(cad:CadCommandHandler,
      request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError>
    return editing(cad, PartInput(request.path, request.source), request.write, part -> setMaterialOf(part, request));

  static function applyEdit(part:CadCommandHandler,
      request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    final mode = request.mode;
    return switch mode {
      case "push_pull": pushPullOf(part, request);
      case "offset_sketch": offsetSketchOf(part, request);
      case "offset_brep": offsetBrepOf(part, request);
      case "delete_face": deleteFaceOf(part, request);
      case "fillet_shaped": filletShapedOf(part, request);
      default: Err(CadCommandError("invalid_input", 'Unknown mode "$mode"'));
    };
  }

  static function pushPullOf(part:CadCommandHandler,
      request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    final delta = request.deltaMm;
    if (delta == null) return Err(needs(request.mode, "deltaMm"));
    final doc = try CadPartTargets.open(part);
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
    final next = try part.commitHxonSourceEdit(appended.source, "a push/pull");
    final after = try volumeAfter(next, picked.solid.body);
    var mode = distance > 0 ? "pad" : "pocket";
    if (through) mode = "through_cut";
    return Ok(EditFaceResult(true, request.mode, next.source, request.write, after,
      volumeBeforeMm3: picked.volumeMm3, faceName: picked.sketch.faceName, operation: mode, deltaMm: distance));
  }

  static function offsetSketchOf(part:CadCommandHandler,
      request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    final offset = request.offsetMm;
    if (offset == null) return Err(needs(request.mode, "offsetMm"));
    final doc = try CadPartTargets.open(part);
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
    final next = try part.commitHxonSourceEdit(source, "a face offset");
    return Ok(EditFaceResult(true, request.mode, next.source, request.write,
      try volumeAfter(next, picked.solid.body), volumeBeforeMm3: picked.volumeMm3, faceName: picked.sketch.faceName,
      sketchId: alloc.id, extrudeId:));
  }

  static function deleteFaceOf(part:CadCommandHandler,
      request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    final doc = try CadPartTargets.open(part);
    final edit = try faceEdit(doc, FaceRequest(request.faces, request.faceIndices, request.feature, request.select,
      request.radiusMm, request.block, request.body));
    final alloc = HxonBlockWriter.nextId(doc, "df", labels(doc), "Delete face");
    final block = HxonBlockWriter.block("delete_face", 'Delete face ${alloc.number}', alloc.id);
    edit.fields(block);
    final done = try appendEdit(part, edit.target, block, alloc.id, "a face delete");
    return Ok(EditFaceResult(true, request.mode, done.source, request.write, done.volumeAfterMm3,
      volumeBeforeMm3: done.volumeBeforeMm3, id: done.id, faceCountBefore: done.faceCountBefore,
      faceCountAfter: done.shape.subshapeCount(CadKit.ShapeKind.Face)));
  }

  static function offsetBrepOf(part:CadCommandHandler,
      request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    final distance = request.distanceMm;
    if (distance == null) return Err(needs(request.mode, "distanceMm"));
    final doc = try CadPartTargets.open(part);
    if (!Math.isFinite(distance) || Math.abs(distance) < 1e-4)
      return Err(CadCommandError("invalid_input", "distanceMm must be a distance other than zero"));
    final edit = try faceEdit(doc, FaceRequest(request.faces, request.faceIndices, null, request.select, null,
      request.block, request.body));
    final alloc = HxonBlockWriter.nextId(doc, "of", labels(doc), "Offset face");
    final block = HxonBlockWriter.block("offset_face", 'Offset face ${alloc.number}', alloc.id);
    edit.fields(block);
    block.lengthMm("distance", distance);
    return brepResult(request, try appendEdit(part, edit.target, block, alloc.id, "a face stretch"));
  }

  static function filletShapedOf(part:CadCommandHandler,
      request:EditFaceRequest):Result<EditFaceResult, CadCommandError> {
    final doc = try CadPartTargets.open(part);
    final center = request.centerFace;
    var fallback = "variable";
    if (center != null) fallback = "full_round";
    final mode = request.filletMode ?? fallback;
    final edges = request.edges ?? [];
    final stops = request.stops ?? [];
    final alloc = HxonBlockWriter.nextId(doc, "fr", labels(doc), "Fillet");
    final block = HxonBlockWriter.block("fillet", 'Fillet ${alloc.number}', alloc.id);
    if (mode == "full_round") {
      if (edges.length > 0 || stops.length > 0 || request.radiusStartMm != null || request.radiusEndMm != null)
        return Err(CadCommandError("invalid_input", "A full round takes only centerFace and sideFaces"));
      if (SolidEdits.resolveFullRound(center, request.sideFaces) is Err(reason))
        return Err(CadCommandError("invalid_input", reason));
      final sides = request.sideFaces ?? [];
      final names = [center ?? ""].concat(sides);
      final target = try editTarget(doc, request.block, request.body, names);
      for (name in names) _ = try faceName(target.solid.shape, name);
      block.text("mode", mode).text("center_face", center ?? "");
      if (sides.length > 0) block.listStrings("side_faces", sides);
      return brepResult(request, try appendEdit(part, target, block, alloc.id, "a fillet"));
    }
    if (center != null || request.sideFaces != null)
      return Err(CadCommandError("invalid_input", "centerFace and sideFaces go with mode full_round"));
    final between:Array<RadiusStop> = [for (stop in stops) {u: stop.at, radius: stop.radiusMm}];
    final start = request.radiusStartMm;
    final end = request.radiusEndMm;
    if (SolidEdits.resolveRadiusLaw(start, end, between) is Err(reason))
      return Err(CadCommandError("invalid_input", reason));
    final target = try editTarget(doc, request.block, request.body, []);
    block.lengthMm("radius_start", start ?? 0.0).lengthMm("radius_end", end ?? 0.0);
    if (edges.length > 0) {
      final picks = HxonEdgePicks(doc, target.sourceId, []);
      final indices:Array<Int> = [];
      for (name in edges) {
        final match = TopologyResolver.resolveName(target.solid.shape, CadKit.ShapeKind.Edge, name);
        if (match.state != ReferenceState.Resolved)
          return Err(CadCommandError("unknown_edge", 'No edge "$name" on this solid'));
        indices.push(match.index);
      }
      try {
        picks.select(indices);
        block.rawFields(picks.source());
      } catch (failure:Exception) {
        return Err(CadCommandError("unsupported_edge", failure.message));
      }
    }
    for (stop in stops)
      block.rawFields(HxonBlockWriter.block("stop").float("at", stop.at).lengthMm("radius", stop.radiusMm).build());
    return brepResult(request, try appendEdit(part, target, block, alloc.id, "a fillet"));
  }

  static function setMaterialOf(part:CadCommandHandler,
      request:SetMaterialRequest):Result<SetMaterialResult, CadCommandError> {
    final doc = try CadPartTargets.open(part);
    final material = MaterialLibrary.resolve(request.material);
    if (material == null) {
      return Err(CadCommandError("unknown_material", 'Unknown material "${request.material}"',
        "Known: " + [for (item in MaterialLibrary.all()) item.id].join(", ")));
    }
    final source = try withMaterial(doc, request.body, material.id);
    final next = try part.commitHxonSourceEdit(source, "a material change");
    return Ok(SetMaterialResult(true, material.id, material.physical.density, try CadPartTargets.bodiesOf(next, null),
      next.source));
  }

  /** As `on`, and writes the edited text back to the input's `path` when `write` is set. */
  function editing<T>(cad:CadCommandHandler, input:PartInput, write:Bool,
      run:(CadCommandHandler) -> Result<T, CadCommandError>):Result<T, CadCommandError> {
    final path = input.path;
    if (write && path == null) return Err(CadCommandError("invalid_input", "write needs a path"));
    return CadPartTargets.on(cad, input, part -> {
      final result = run(part);
      if (write && path != null && result.isOk()) {
        final content = Bytes.ofString((try CadPartTargets.open(part)).source);
        try Files.writeAtomic(path, content)
          .mapErr(error -> CadCommandError("save_failed", 'Cannot write $path: $error'));
      }
      return result;
    });
  }

  static function needs(mode:String, field:String):CadCommandError
    return CadCommandError("invalid_input", 'Mode $mode needs $field');

  /** Refuses a field that belongs to another mode, which would otherwise be ignored. */
  static function checkModeFields(request:EditFaceRequest):Result<Bool, CadCommandError> {
    final mode = request.mode;
    final single = mode == "push_pull" || mode == "offset_sketch";
    final several = mode == "offset_brep" || mode == "delete_face";
    final delete = mode == "delete_face";
    final fillet = mode == "fillet_shaped";
    final stray:Array<String> = [];
    function refuse(name:String, given:Bool, allowed:Bool):Void {
      if (given && !allowed) stray.push(name);
    }
    refuse("face", request.face != null, single);
    refuse("faceIndex", request.faceIndex != null, single);
    refuse("deltaMm", request.deltaMm != null, mode == "push_pull");
    refuse("throughAll", request.throughAll, mode == "push_pull");
    refuse("offsetMm", request.offsetMm != null, mode == "offset_sketch");
    refuse("extrudeMm", request.extrudeMm != null, mode == "offset_sketch");
    refuse("distanceMm", request.distanceMm != null, mode == "offset_brep");
    refuse("faces", request.faces != null, several);
    refuse("faceIndices", request.faceIndices != null, several);
    refuse("select", request.select != null, several);
    refuse("block", request.block != null, several || fillet);
    refuse("feature", request.feature != null, delete);
    refuse("radiusMm", request.radiusMm != null, delete);
    refuse("edges", request.edges != null, fillet);
    refuse("filletMode", request.filletMode != null, fillet);
    refuse("radiusStartMm", request.radiusStartMm != null, fillet);
    refuse("radiusEndMm", request.radiusEndMm != null, fillet);
    refuse("stops", request.stops != null, fillet);
    refuse("centerFace", request.centerFace != null, fillet);
    refuse("sideFaces", request.sideFaces != null, fillet);
    return stray.length == 0
      ? Ok(true) : Err(CadCommandError("invalid_input", 'Mode $mode does not take ${stray.join(", ")}'));
  }

  /** The solid and flat face an edit names, by persistent name or by index. */
  static function pick(doc:DocumentHxon, name:Null<String>, index:Null<Int>,
      body:Null<String>):Result<PickedFace, CadCommandError> {
    if ((name == null) == (index == null))
      return Err(CadCommandError("invalid_input", "Give exactly one of face and faceIndex"));
    final selector:FaceSelector = name != null ? ByName(name) : ByIndex(index ?? 0);
    final candidates = try CadPartTargets.solids(doc, body);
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
    final sketch = try FaceSketchTarget.of(doc, solid.shape, solidId, found)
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

  // --- Face and edge edits ------------------------------------------------------------------

  static function brepResult(request:EditFaceRequest, done:Edited):Result<EditFaceResult, CadCommandError>
    return Ok(EditFaceResult(true, request.mode, done.source, request.write, done.volumeAfterMm3,
      volumeBeforeMm3: done.volumeBeforeMm3, id: done.id));

  static function faceName(shape:Shape, name:String):Result<Int, CadCommandError>
    return FaceTopologyQuery.resolveFace(shape, ByName(name))
      .mapErr(reason -> CadCommandError("unknown_face", reason));

  /** The solid of block `source`, or of the body that has every face in `names`, or the part's result. */
  static function editTarget(doc:DocumentHxon, source:Null<String>, body:Null<String>,
      names:Array<String>):Result<EditTarget, CadCommandError> {
    if (source != null) {
      final feature = doc.featureByBlockId(source);
      final shape = feature?.currentShape();
      if (feature == null || shape == null)
        return Err(CadCommandError("unknown_source", 'No block #$source has a solid'));
      final owner = doc.bodies.find(item -> item.output == feature);
      return Ok(EditTarget(Solid(owner?.name ?? body, shape, feature), source));
    }
    var candidates = try CadPartTargets.solids(doc, body);
    if (candidates.length > 1 && names.length > 0) {
      candidates = candidates.filter(solid -> names.count(name -> FaceTopologyQuery.resolveFace(solid.shape,
        ByName(name)).isOk()) == names.length);
    }
    if (candidates.length != 1)
      return Err(CadCommandError("ambiguous_body", "Give body, or names of faces that only one body has"));
    final solid = candidates[0];
    final id = blockIdOf(doc, solid.feature);
    return id == null
      ? Err(CadCommandError("unsupported_body", "The solid was not made by a block with its own #id"))
      : Ok(EditTarget(solid, id));
  }

  /** The solid a face edit works on. Faces picked by index are written by name where they have a strong one. */
  static function faceEdit(doc:DocumentHxon, request:FaceRequest):Result<FaceEdit, CadCommandError> {
    final choice = try SolidEdits.resolveFaces({
      faces: request.faces,
      indices: request.indices,
      madeBy: request.madeBy,
      selector: request.selector,
      radius: request.radiusMm
    }).mapErr(reason -> CadCommandError("invalid_input", reason));
    final indices = request.indices ?? [];
    final names = request.faces ?? [];
    if (indices.length > 0 && request.block == null && request.body == null && doc.bodies.length > 1)
      return Err(CadCommandError("ambiguous_body", "Give body as well as faceIndices on a multi-body part"));
    final target = try editTarget(doc, request.block, request.body, names);
    final shape = target.solid.shape;
    final picked = names.copy();
    final unnamed:Array<Int> = [];
    for (name in names) _ = try faceName(shape, name);
    for (index in indices) {
      if (index >= shape.subshapeCount(CadKit.ShapeKind.Face))
        return Err(CadCommandError("unknown_face", 'No face $index'));
      final name = shape.elementName(CadKit.ShapeKind.Face, index);
      if (ElementNames.isStrong(name)) picked.push(name);
      else unnamed.push(index);
    }
    final made = request.madeBy;
    if (made != null && doc.featureByBlockId(made) == null)
      return Err(CadCommandError("unknown_feature", 'No feature #$made'));
    return Ok(FaceEdit(target, block -> {
      switch choice {
        case Picked(_):
          if (picked.length > 0) block.listStrings("faces", picked);
          if (unnamed.length > 0) block.rawFields('face_indices = [${unnamed.join(", ")}]');
        case MadeBy(id): block.ref("feature", id);
        case Selected(selector, radius):
          block.text("select", selector);
          if (radius != null) block.lengthMm("radius", radius);
      }
    }));
  }

  /** Publish `block` as an edit of `target`, moving a declared part or body output to it. */
  static function appendEdit(part:CadCommandHandler, target:EditTarget, block:HxonBlockWriter, id:String,
      label:String):Result<Edited, CadCommandError> {
    final doc = try CadPartTargets.open(part);
    final mm = doc.document.metresPerUnit * 1000.0;
    final cube = mm * mm * mm;
    final before = target.solid.shape.volume() * cube;
    final faceCount = target.solid.shape.subshapeCount(CadKit.ShapeKind.Face);
    block.ref("source", target.sourceId);
    final body = target.solid.body;
    if (doc.bodies.length > 1 && body != null) block.text("body", body);
    final staged = try insert(doc.hxon, block.build());
    final moved = try follow(doc, staged, target.solid.feature, id);
    final next = try part.commitHxonSourceEdit(moved.source, label);
    final shape = next.featureByBlockId(id)?.currentShape();
    return shape == null
      ? Err(CadCommandError("no_shape", "The edit made no solid"))
      : Ok(Edited(id, next.source, shape, before, shape.volume() * cube, faceCount));
  }

  /** Move a declared part or body output from the solid of `from` to block `id`. */
  static function follow<T>(doc:DocumentHxon, staged:HxonDocument<T>, from:Feature,
      id:String):Result<HxonDocument<T>, CadCommandError> {
    function isFrom(output:Null<String>):Bool
      return output != null && doc.featureByBlockId(output) == from;
    var next = staged;
    final root = doc.hxon.document.roots[0];
    if (isFrom(doc.part.output)) next = try setOutput(next, root.id ?? doc.hxon.blockPath(root), id);
    for (body in doc.part.body) {
      final key = body.header.id;
      if (key != null && isFrom(body.output)) next = try setOutput(next, key, id);
    }
    return Ok(next);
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
    final next = try follow(doc, try insert(staged, block.build()), picked.solid.feature, alloc.id);
    return Ok(Appended(next.source, alloc.id));
  }

  static function volumeAfter(doc:DocumentHxon, body:Null<String>):Result<Float, CadCommandError> {
    final named = doc.bodies.length > 1 ? doc.bodies.find(item -> item.name == body) : null;
    final shape = named == null ? doc.result() : (try CadPartTargets.bodySolid(named)).shape;
    final mm = doc.document.metresPerUnit * 1000.0;
    return Ok(shape.volume() * mm * mm * mm);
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
    if (body == null) return Err(CadPartTargets.unknownBody(name, doc));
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
