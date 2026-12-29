package materia.cad.parametric;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxonSchema.HxonPartShell;
import materia.cad.parametric.DocumentHxonSchema.HxonPartChamfer;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDraft;
import materia.cad.parametric.DocumentHxonSchema.HxonPartFillet;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.ShellFeature;
import materia.cad.parametric.features.DraftFeature;
import materia.cad.parametric.features.SolidEditFeature;
import materia.cad.parametric.PartHxonExtension.PartHxonBuildResult;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.ir.SolidEdit;
import materia.cad.ir.SolidEdit.SolidEdits;
import materia.cad.parametric.DocumentHxonSchema.HxonPartHole;
import materia.cad.parametric.DocumentHxonSchema.HxonPartDeleteFace;
import materia.cad.parametric.DocumentHxonSchema.HxonPartOffsetFace;
import materia.spatial.Millimetres;
import std.document.Block;

/** Compiles holes, face edits and finishes of a body, and the face and edge selections they take. */
class DocumentHxonFinishEval {
  final holes:Map<String, HxonPartHole>;
  final fillets:Map<String, HxonPartFillet>;
  final deletedFaces:Map<String, HxonPartDeleteFace>;
  final offsetFaces:Map<String, HxonPartOffsetFace>;
  final chamfers:Map<String, HxonPartChamfer>;
  final shells:Map<String, HxonPartShell>;
  final drafts:Map<String, HxonPartDraft>;

  internal function new(final context:DocumentHxonCompileContext) {
    holes = HxonPartGraph.featureIndex(context.binding, context.part.hole, context.part.body, body -> body.hole,
      item -> item.header);
    fillets = HxonPartGraph.featureIndex(context.binding, context.part.fillet, context.part.body, body -> body.fillet,
      item -> item.header);
    deletedFaces = HxonPartGraph.featureIndex(context.binding, context.part.deleteFace, context.part.body,
      body -> body.deleteFace,
      item -> item.header);
    offsetFaces = HxonPartGraph.featureIndex(context.binding, context.part.offsetFace, context.part.body,
      body -> body.offsetFace,
      item -> item.header);
    chamfers = HxonPartGraph.featureIndex(context.binding, context.part.chamfer, context.part.body,
      body -> body.chamfer,
      item -> item.header);
    shells = HxonPartGraph.featureIndex(context.binding, context.part.shell, context.part.body, body -> body.shell,
      item -> item.header);
    drafts = HxonPartGraph.featureIndex(context.binding, context.part.draft, context.part.body, body -> body.draft,
      item -> item.header);
  }

  /** Compiles one block of a kind this class handles. */
  internal function build(node:Block, path:String, bodyName:Null<String>):PartHxonBuildResult {
    final cadDoc = context.cadDoc;
    function asTool(tool:Feature, toolLabel:String):Void {
      tool.label = toolLabel;
      if (bodyName != null) tool.group = bodyName;
    }
    return switch node.kind {
      case "hole":
        final data = context.bound(holes, node.kind, path);
        final label = HxonPartGraph.labelOf(data.header);
        final target = context.bodySolid(data.target.path, 'hole "$label"');
        final faceAxis = HxonPartGraph.requireVector(data.face_axis, 'hole "$label" face_axis');
        final xDir = DocumentHxon.holeXDirection(faceAxis);
        final faceSel = HxonFaceSupport.recipe(faceAxis, data.face_name, data.face_position,
          node.field("face_position") != null);
        final boreDia = context.mm(data.diameter);
        final rawDepth = context.mm(data.depth);
        final resolvedDepth = context.valid(PartFeatureSemantics.resolveHoleThroughAll(data.mode,
          node.field("mode") != null, data.through_all, node.field("through_all") != null,
          node.field("depth") != null, rawDepth), 'hole "$label": ');
        final effMode = resolvedDepth.throughAll ? "through-all" : "blind";
        final boreDepth = resolvedDepth.depth;
        final availableDepth = resolvedDepth.throughAll ? Math.POSITIVE_INFINITY : boreDepth;
        final csAngOpt:Null<Float> = data.countersink_angle == null
          ? null
          : data.countersink_angle.value * (180.0 / Math.PI);
        final legacyRecessDia:Null<Float> = (data.style == "counterbore" || data.style == "countersink"
          || node.field("recess_diameter") != null)
          ? context.mm(data.recess_diameter)
          : null;
        final legacyRecessDep:Null<Float> = (data.style == "counterbore"
          || node.field("recess_depth") != null)
          ? context.mm(data.recess_depth)
          : null;
        final legacyIncAngleDeg:Null<Float> = (data.style == "countersink"
          || node.field("included_angle") != null)
          ? data.included_angle.value * (180.0 / Math.PI)
          : null;
        final designation = data.thread;
        if (designation == null && (data.style == "tapped" || data.thread_depth != null)) {
          throw ParametricError('hole "$label": a tapped hole needs thread = "M..."');
        }
        final thread = designation == null ? null : HxonThreadAttributes.internalSpec(designation, 'hole "$label"');
        if (thread != null && data.diameter.value >= thread.majorDiameter) {
          throw ParametricError('hole "$label": the tap drill diameter must be below that of ${thread.designation}');
        }
        final threadDepth = data.thread_depth;
        if (threadDepth != null && !(threadDepth.value > 0)) {
          throw ParametricError('hole "$label": thread_depth must be positive');
        }
        // A tapped hole has a plain bore.
        final style = data.style == "tapped" ? "plain" : data.style;
        final resolvedRecess = context.valid(PartFeatureSemantics.resolveHoleRecess(boreDia * 0.5, availableDepth, {
          style: style,
          recessDiameter: legacyRecessDia,
          recessDepth: legacyRecessDep,
          includedAngleDeg: legacyIncAngleDeg,
          cboreRadius: context.mmOpt(data.counterbore_radius),
          cboreDiameter: context.mmOpt(data.counterbore_diameter),
          cboreDepth: context.mmOpt(data.counterbore_depth),
          csinkRadius: context.mmOpt(data.countersink_radius),
          csinkDiameter: context.mmOpt(data.countersink_diameter),
          csinkAngleDeg: csAngOpt
        }), 'hole "$label": ');
        if (thread != null && !resolvedRecess.match(HolePlain)) {
          throw ParametricError('hole "$label": recessed tapped holes are unsupported');
        }
        final countOpt:Null<Float> = data.count == null ? null : (data.count:Float);
        final boltCircle =
          context.valid(PartFeatureSemantics.resolveBoltCircle(context.mmOpt(data.bolt_circle_diameter),
          context.mmOpt(data.bolt_circle_radius), countOpt,
          data.start_angle.value * (180.0 / Math.PI), data.span_angle.value * (180.0 / Math.PI)),
          'hole "$label": ');
        final recess = switch resolvedRecess {
          case HolePlain:
            {
              style: data.style, dia: context.mm(data.recess_diameter), depth: context.mm(data.recess_depth),
              angle: data.included_angle.value
            };
          case HoleCounterbore(rr, rd):
            {
              style: "counterbore", dia: rr * 2.0, depth: rd, angle: data.included_angle.value
            };
          case HoleCountersink(sr, angDeg, _):
            {
              style: "countersink", dia: sr * 2.0, depth: context.mm(data.recess_depth),
              angle: angDeg * (Math.PI / 180.0)
            };
        };
        final centerX = context.mm(data.x);
        final centerY = context.mm(data.y);
        function addHoleTool(cx:Float, cy:Float, toolLabel:String):HoleFeature {
          final tool = cadDoc.add(HoleFeature(target,
            {
              selection: faceSel,
              xDirection: xDir,
              x: cx,
              y: cy,
              offset: 0.0,
              flipped: false
            },
            thread == null ? recess.style : "tapped",
            effMode,
            boreDia,
            {
              depth: boreDepth,
              recessDiameter: recess.dia,
              recessDepth: recess.depth,
              includedAngle: recess.angle,
              thread: thread,
              threadDepth: context.mmOpt(data.thread_depth)
            }));
          asTool(tool, toolLabel);
          return tool;
        }
        if (boltCircle == null) {
          final holeTool = addHoleTool(centerX, centerY, label + (data.cut ? ".tool" : ""));
          final outFeat:Feature = data.cut
            ? cadDoc.add(BooleanFeature(target, holeTool, BooleanOperation.Cut))
            : holeTool;
          context.step(data.header, data.active, outFeat, holeTool);
        } else {
          final centers = PartFeatureSemantics.boltCircleHoleCenters(centerX, centerY, boltCircle);
          var combinedTool:Null<Feature> = null;
          for (idx in 0...centers.length) {
            final c = centers[idx];
            final tool = addHoleTool(c.x, c.y, '$label.bc$idx');
            // Without its own name a bore is named by feature number, which an earlier feature shifts.
            final holeId = data.header.id;
            if (holeId != null) cadDoc.nameFeature(tool, 'hxon-$holeId-bc$idx');
            combinedTool = combinedTool == null
              ? tool
              : cadDoc.add(BooleanFeature(combinedTool, tool, BooleanOperation.Fuse));
          }
          final finalTool = combinedTool ?? throw ParametricError('hole "$label" bolt circle produced no holes');
          final outFeat:Feature = data.cut
            ? cadDoc.add(BooleanFeature(target, finalTool, BooleanOperation.Cut))
            : finalTool;
          context.step(data.header, data.active, outFeat);
        }
      case "fillet":
        final data = context.bound(fillets, node.kind, path);
        final src = context.bodySolid(data.source, 'fillet "${HxonPartGraph.labelOf(data.header)}"');
        final owner = 'fillet "${HxonPartGraph.labelOf(data.header)}" ';
        final shaped = shapedFillet(data, context.mm);
        if (shaped == null) {
          final radiusVal = context.valid(PartFeatureSemantics.validateFinishAmount("fillet",
            context.mmOpt(data.radius)), owner);
          context.step(data.header, data.active,
            cadDoc.add(FilletFeature(src, radiusVal, null, null, filletSelection(data))));
        } else {
          final edit = context.valid(shaped, owner);
          final selection = edit.match(VariableFillet(_)) ? filletSelection(data) : null;
          context.step(data.header, data.active, cadDoc.add(SolidEditFeature(src, edit, selection)));
        }
      case "delete_face":
        final data = context.bound(deletedFaces, node.kind, path);
        final owner = 'delete_face "${HxonPartGraph.labelOf(data.header)}"';
        final src = context.bodySolid(data.source, owner);
        final faces = context.valid(SolidEdits.resolveFaces({
          faces: data.faces,
          indices: data.face_indices,
          madeBy: context.makerTag(data.feature, owner),
          selector: data.select,
          radius: context.mmOpt(data.radius)
        }), '$owner: ');
        context.step(data.header, data.active, cadDoc.add(SolidEditFeature(src, DeleteFaces(faces))));
      case "offset_face":
        final data = context.bound(offsetFaces, node.kind, path);
        final owner = 'offset_face "${HxonPartGraph.labelOf(data.header)}"';
        final src = context.bodySolid(data.source, owner);
        final faces = context.valid(SolidEdits.resolveFaces({
          faces: data.faces,
          indices: data.face_indices,
          madeBy: context.makerTag(data.feature, owner),
          selector: data.select,
          radius: context.mmOpt(data.radius)
        }), '$owner: ');
        context.step(data.header, data.active,
          cadDoc.add(SolidEditFeature(src,
          context.valid(SolidEdits.resolveOffset(faces, context.mm(data.distance)), '$owner: '))));
      case "chamfer":
        final data = context.bound(chamfers, node.kind, path);
        final src = context.bodySolid(data.source, 'chamfer "${HxonPartGraph.labelOf(data.header)}"');
        final distVal = context.valid(PartFeatureSemantics.validateFinishAmount("chamfer",
          context.mm(data.distance)), 'chamfer "${HxonPartGraph.labelOf(data.header)}" ');
        final sel = chamferSelection(data);
        context.step(data.header, data.active, cadDoc.add(ChamferFeature(src, distVal, null, null, sel)));
      case "shell":
        final data = context.bound(shells, node.kind, path);
        final source = context.bodySolid(data.source, path);
        final rawThick = context.mm(data.thickness);
        final hasOpenFaces = data.open_faces != null && data.open_faces.length > 0;
        final selection = shellSelection(data);
        final shellThick = context.valid(PartFeatureSemantics.resolveShellThickness(rawThick, data.outward,
          hasOpenFaces),
          'shell "${HxonPartGraph.labelOf(data.header)}": ');
        context.step(data.header, data.active, cadDoc.add(ShellFeature(source, shellThick.signedThickness, selection)));
      case "draft":
        final data = context.bound(drafts, node.kind, path);
        final source = context.bodySolid(data.source, path);
        final angleRad = context.valid(PartFeatureSemantics.validateDraftAngleRad(data.angle.value, true),
          'draft "${HxonPartGraph.labelOf(data.header)}": ');
        context.step(data.header, data.active,
          cadDoc.add(DraftFeature(source, draftSelection(data),
          HxonPartGraph.requireVector(data.pull, "pull direction"),
          context.mm(data.offset), angleRad)));
      default:
        throw ParametricError('Unsupported block kind "${node.kind}" at $path');
    };
  }

  /** The edit of a fillet that has more than one radius or rounds a face, or null for one of constant radius. */
  static function shapedFillet(data:HxonPartFillet, length:(Millimetres) -> Float):Null<Result<SolidEdit, String>> {
    final start = data.radius_start;
    final end = data.radius_end;
    final varies = start != null || end != null || data.stop.length > 0;
    final facing = data.center_face != null || data.side_faces != null;
    if (data.mode == "full_round") {
      return varies || data.radius != null ? Err("a full-round fillet has no radius of its own")
        : SolidEdits.resolveFullRound(data.center_face, data.side_faces);
    }
    if (facing) return Err('center_face and side_faces go with mode = "full_round"');
    if (!varies) return null;
    if (data.radius != null) return Err("give either radius or radius_start and radius_end");
    return SolidEdits.resolveRadiusLaw(start == null ? null : length(start), end == null ? null : length(end),
      [for (stop in data.stop) {u: stop.at, radius: length(stop.radius)}]);
  }

  internal static function filletSelection(data:HxonPartFillet):Null<SelectionRecipe> {
    return buildEdgeSelection({
      geometry: data.edge_geometry,
      name: data.edge_name,
      parallel: data.edge_parallel,
      position: data.edge_position,
      axis: data.edge_axis,
      expectedCount: data.expected_count,
      edges: data.edge
    }, 'fillet "${HxonPartGraph.labelOf(data.header)}"');
  }

  internal static function chamferSelection(data:HxonPartChamfer):Null<SelectionRecipe> {
    return buildEdgeSelection({
      geometry: data.edge_geometry,
      name: data.edge_name,
      parallel: data.edge_parallel,
      position: data.edge_position,
      axis: data.edge_axis,
      expectedCount: data.expected_count,
      edges: data.edge
    }, 'chamfer "${HxonPartGraph.labelOf(data.header)}"');
  }

  internal static function shellSelection(data:HxonPartShell):SelectionRecipe {
    final axis = HxonPartGraph.requireVector(data.face_axis, "opening normal");
    final open = data.open_faces;
    if (data.face_name != null) return HxonFaceSupport.recipe(axis, data.face_name, "all", false);
    if (open != null && open.length > 0) return resolveShellOpenFaces(open, axis);
    return SelectionRecipe("face", "plane", axis, "max", axis, 1);
  }

  internal static function draftSelection(data:HxonPartDraft):SelectionRecipe
    return HxonFaceSupport.recipe(HxonPartGraph.requireVector(data.face_axis, "wall normal"), data.face_name, "all",
      false);

  internal static function buildEdgeSelection(input:{
    ?geometry:String,
    ?name:String,
    ?parallel:Array<Float>,
    ?position:String,
    ?axis:Array<Float>,
    ?expectedCount:Int,
    ?edges:Array<materia.cad.parametric.DocumentHxonSchema.HxonPartEdge>
  }, owner:String):Null<SelectionRecipe> {
    final geometry = input.geometry;
    final name = input.name;
    final parallel = input.parallel;
    final position = input.position;
    final axis = input.axis;
    final expectedCount = input.expectedCount;
    final edges = input.edges;
    if (edges != null && edges.length > 0) {
      if (name != null || geometry != null || parallel != null || position != null || axis != null
        || (expectedCount != null && expectedCount != edges.length)) {
        throw ParametricError('$owner has conflicting edge selectors or count');
      }
      return SelectionSet([for (edge in edges) {
        if (edge.header.id == null) throw ParametricError("Assign a persistent ID to each edge");
        HxonEdgeSelector.recipe(edge.edge_name, edge.edge_geometry);
      }]).recipe();
    }
    if (name != null) {
      if (parallel != null || position != null || axis != null || (expectedCount != null && expectedCount != 1))
        throw ParametricError('$owner cannot combine edge_name with an edge query');
      return HxonEdgeSelector.recipe(name, geometry ?? "any");
    }
    if (geometry == null && parallel == null && position == null && axis == null && expectedCount == null) return null;
    if (position != null) {
      if (PartFeatureSemantics.parseEdgePosition(position) is Err(reason)) {
        throw ParametricError('$owner: $reason');
      }
    }
    final par = parallel == null ? null : HxonPartGraph.requireVector(parallel, '$owner edge_parallel');
    final ax = axis == null ? null : HxonPartGraph.requireVector(axis, '$owner edge_axis');
    return SelectionRecipe("edge",
      geometry ?? "any",
      par,
      position ?? "all",
      ax,
      expectedCount ?? 1);
  }

  static function resolveShellOpenFaces(tokens:Array<String>, axis:Vector):SelectionRecipe {
    return switch PartFeatureSemantics.resolveShellOpenFaces(tokens) {
      case Ok(AxisMax): SelectionRecipe("face", "plane", axis, "max", axis, 1);
      case Ok(AxisMin): SelectionRecipe("face", "plane", axis, "min", axis, 1);
      case Ok(AxisEnds): SelectionRecipe("face", "plane", axis, "ends", axis, 2);
      case Ok(XMax): SelectionRecipe("face", "plane", Vector.X(), "max", Vector.X(), 1);
      case Ok(XMin): SelectionRecipe("face", "plane", Vector.X(), "min", Vector.X(), 1);
      case Ok(YMax): SelectionRecipe("face", "plane", Vector.Y(), "max", Vector.Y(), 1);
      case Ok(YMin): SelectionRecipe("face", "plane", Vector.Y(), "min", Vector.Y(), 1);
      case Ok(Closed): throw ParametricError('Closed shell without removed faces is not supported by ShellFeature');
      case Err(reason): throw ParametricError(reason);
    };
  }
}
