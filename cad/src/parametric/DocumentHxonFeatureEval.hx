package materia.cad.parametric;

import materia.cad.modeling.Vector;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.ImportFeature;
import materia.cad.parametric.features.RevolveFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.features.MirrorFeature;
import materia.cad.parametric.features.SweepFeature;
import materia.cad.parametric.features.LoftFeature;
import materia.cad.parametric.features.HelixFeature;
import materia.cad.parametric.features.RibFeature;
import materia.cad.parametric.features.SplitFeature;
import materia.cad.parametric.features.ThreadFeature;
import materia.cad.threads.ThreadSpec;
import materia.project.ThreadSpecData.ThreadHand;
import materia.cad.parametric.PartHxonExtension.PartHxonBuildResult;
import materia.cad.ir.PartBodyTable;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.parametric.DocumentHxonSchema.HxonPartBlock;
import materia.cad.parametric.DocumentHxonSchema.HxonPartCylinder;
import materia.cad.parametric.DocumentHxonSchema.HxonPartImport;
import materia.cad.parametric.DocumentHxonSchema.HxonPartExtrude;
import materia.cad.parametric.DocumentHxonSchema.HxonPartRevolve;
import materia.cad.parametric.DocumentHxonSchema.HxonPartLinearPattern;
import materia.cad.parametric.DocumentHxonSchema.HxonPartCircularPattern;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSweep;
import materia.cad.parametric.DocumentHxonSchema.HxonPartLoft;
import materia.cad.parametric.DocumentHxonSchema.HxonPartHelix;
import materia.cad.parametric.DocumentHxonSchema.HxonPartRib;
import materia.cad.parametric.DocumentHxonSchema.HxonPartThread;
import materia.cad.parametric.DocumentHxonSchema.HxonPartMirror;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSplit;
import materia.cad.parametric.DocumentHxonSchema.HxonPartBoolean;
import materia.cad.parametric.DocumentHxonSchema.HxonPartCombine;
import std.document.Block;

/** Compiles the features that make, repeat, split or combine solids. */
class DocumentHxonFeatureEval {
  final blocks:Map<String, HxonPartBlock>;
  final cylinders:Map<String, HxonPartCylinder>;
  final imports:Map<String, HxonPartImport>;
  final extrudes:Map<String, HxonPartExtrude>;
  final revolves:Map<String, HxonPartRevolve>;
  final lines:Map<String, HxonPartLinearPattern>;
  final circles:Map<String, HxonPartCircularPattern>;
  final sweeps:Map<String, HxonPartSweep>;
  final lofts:Map<String, HxonPartLoft>;
  final helices:Map<String, HxonPartHelix>;
  final ribs:Map<String, HxonPartRib>;
  final threads:Map<String, HxonPartThread>;
  final mirrors:Map<String, HxonPartMirror>;
  final splits:Map<String, HxonPartSplit>;
  final booleans:Map<String, HxonPartBoolean>;
  final combines:Map<String, HxonPartCombine>;

  internal function new(final context:DocumentHxonCompileContext) {
    blocks = HxonPartGraph.featureIndex(context.part.block, context.part.body, body -> body.block, item -> item.header);
    cylinders = HxonPartGraph.featureIndex(context.part.cylinder, context.part.body, body -> body.cylinder,
      item -> item.header);
    imports = HxonPartGraph.featureIndex(context.part.imports, context.part.body, body -> body.imports,
      item -> item.header);
    extrudes = HxonPartGraph.featureIndex(context.part.extrude, context.part.body, body -> body.extrude,
      item -> item.header);
    revolves = HxonPartGraph.featureIndex(context.part.revolve, context.part.body, body -> body.revolve,
      item -> item.header);
    lines = HxonPartGraph.featureIndex(context.part.linearPattern, context.part.body, body -> body.linearPattern,
      item -> item.header);
    circles = HxonPartGraph.featureIndex(context.part.circularPattern, context.part.body, body -> body.circularPattern,
      item -> item.header);
    sweeps = HxonPartGraph.featureIndex(context.part.sweep, context.part.body, body -> body.sweep, item -> item.header);
    lofts = HxonPartGraph.featureIndex(context.part.loft, context.part.body, body -> body.loft, item -> item.header);
    helices = HxonPartGraph.featureIndex(context.part.helix, context.part.body, body -> body.helix,
      item -> item.header);
    ribs = HxonPartGraph.featureIndex(context.part.rib, context.part.body, body -> body.rib, item -> item.header);
    threads = HxonPartGraph.featureIndex(context.part.thread, context.part.body, body -> body.thread,
      item -> item.header);
    mirrors = HxonPartGraph.featureIndex(context.part.mirror, context.part.body, body -> body.mirror,
      item -> item.header);
    splits = HxonPartGraph.featureIndex(context.part.split, context.part.body, body -> body.split, item -> item.header);
    booleans = HxonPartGraph.featureIndex(context.part.boolean, context.part.body, body -> body.boolean,
      item -> item.header);
    combines = HxonPartGraph.featureIndex(context.part.combine, context.part.body, _ -> [], item -> item.header);
  }

  /** Compiles one block of a kind this class handles. */
  internal function build(node:Block, path:String, bodyName:Null<String>):PartHxonBuildResult {
    final cadDoc = context.cadDoc;
    function asTool(tool:Feature, toolLabel:String):Void {
      tool.label = toolLabel;
      if (bodyName != null) tool.group = bodyName;
    }
    return switch node.kind {
      case "block":
        final data = context.bound(blocks, node.kind, path);
        final normalizedAlign = [for (a in data.align)
          PartFeatureSemantics.axisAlignToken(context.valid(PartFeatureSemantics.parseAxisAlign(a)))];
        context.step(data.header, data.active, cadDoc.add(BlockFeature(context.mm(data.x),
          context.mm(data.y),
          context.mm(data.z),
          normalizedAlign)));
      case "cylinder":
        final data = context.bound(cylinders, node.kind, path);
        final frame = context.axisFrame(data.datum_axis, data.axis,
          context.point(data.origin_x, data.origin_y, data.origin_z),
          'cylinder "${HxonPartGraph.labelOf(data.header)}"');
        context.step(data.header, data.active, cadDoc.add(CylinderAlongFeature(frame.origin,
          frame.direction,
          context.mm(data.radius),
          context.mm(data.from),
          context.mm(data.to))));
      case "import":
        final data = context.bound(imports, node.kind, path);
        final impLabel = HxonPartGraph.labelOf(data.header);
        final spec = context.valid(PartFeatureSemantics.resolveImportSpec({
          asset: data.asset,
          sha256: data.sha256,
          format: data.format,
          origin: data.origin,
          axis: data.axis,
          xAxis: data.x_axis,
          scale: data.scale,
          solid: data.solid,
          requireFullSha256: true
        }), 'import "$impLabel": ');
        context.step(data.header, data.active, cadDoc.add(ImportFeature(spec.asset, spec.sha256, spec.format, {
          origin: Vector(spec.ox / context.mmPerUnit, spec.oy / context.mmPerUnit, spec.oz / context.mmPerUnit),
          xAxis: Vector(spec.xx, spec.xy, spec.xz),
          zAxis: Vector(spec.zx, spec.zy, spec.zz),
          scale: spec.scale,
          solid: spec.solid,
          assetStore: context.assetStore
        })));
      case "extrude":
        final data = context.bound(extrudes, node.kind, path);
        final extLabel = HxonPartGraph.labelOf(data.header);
        final src = context.profileInput(data.source, 'extrude "$extLabel" source');
        final opMode = context.valid(PartFeatureSemantics.resolveExtrudeOperation(data.operation,
          node.field("operation") != null, data.mode), 'extrude "$extLabel": ');
        final extent = context.valid(PartFeatureSemantics.resolveExtrudeExtent(context.mmOpt(data.amount),
          context.mmOpt(data.distance),
          data.through_all), 'extrude "$extLabel": ');
        final draftRad = context.valid(PartFeatureSemantics.validateDraftAngleRad(data.draft.value, false),
          'extrude "$extLabel" ');
        final extrusion:{editable:Feature, output:Feature} = switch opMode {
          case ExtrudeNew:
            final fixedDist = switch extent {
              case FixedExtent(d): d;
              case ThroughAllExtent:
                throw ParametricError('extrude "$extLabel": through_all requires a cut/pocket target solid');
            };
            final dir = HxonPartGraph.requireVector(data.direction, 'extrude "$extLabel" direction');
            final solid = cadDoc.add(ExtrudeFeature.along(src, fixedDist, dir, data.reversed, data.symmetric,
              draftRad));
            {
              editable: solid, output: solid
            };
          case ExtrudePad, ExtrudePocket:
            final sketch = src as? ConstrainedSketchFeature
              ?? throw ParametricError("Choose a sketch on a solid face");
            final target = data.target != null
              ? context.bodySolid(data.target, 'extrude "$extLabel" target')
              : context.spendSolid(sketch.support ?? throw ParametricError("Pad and pocket require a face sketch"));
            if (node.field("direction") != null || data.reversed || data.symmetric)
              throw ParametricError("Pad and pocket use the supporting face normal");
            if (opMode == ExtrudePad) {
              final fixedDist = switch extent {
                case FixedExtent(d): d;
                case ThroughAllExtent:
                  throw ParametricError('extrude "$extLabel": through_all is not valid for pad');
              };
              final tool = cadDoc.add(ExtrudeFeature.along(src, fixedDist, sketch.workplane().normal));
              final joined = cadDoc.add(BooleanFeature(target, tool, BooleanOperation.Fuse));
              {
                editable: tool, output: joined
              };
            } else {
              final cut = switch extent {
                case FixedExtent(d): cadDoc.add(PocketFeature.blind(target, sketch, d));
                case ThroughAllExtent: cadDoc.add(PocketFeature.throughAll(target, sketch));
              };
              {
                editable: cut, output: cut
              };
            }
          case ExtrudeCut, ExtrudeFuse, ExtrudeCommon:
            final target = context.bodySolid(data.target, 'extrude "$extLabel"');
            final dir = HxonPartGraph.requireVector(data.direction, 'extrude "$extLabel" direction');
            final tool = switch extent {
              case FixedExtent(d):
                cadDoc.add(ExtrudeFeature.along(src, d, dir, data.reversed, data.symmetric, draftRad));
              case ThroughAllExtent:
                cadDoc.add(ExtrudeFeature.throughAll(src, target, dir, data.reversed, data.symmetric, draftRad));
            };
            asTool(tool, extLabel + ".tool");
            final boolOp = switch opMode {
              case ExtrudeCut: BooleanOperation.Cut;
              case ExtrudeFuse: BooleanOperation.Fuse;
              default: BooleanOperation.Common;
            };
            final combined = cadDoc.add(BooleanFeature(target, tool, boolOp));
            {
              editable: tool, output: combined
            };
        };
        context.step(data.header, data.active, extrusion.output, extrusion.editable);
      case "revolve":
        final data = context.bound(revolves, node.kind, path);
        final src = context.profileInput(data.source, 'revolve "${HxonPartGraph.labelOf(data.header)}" source');
        final frame = context.axisFrame(data.datum_axis, data.axis,
          context.point(data.origin_x, data.origin_y, data.origin_z),
          'revolve "${HxonPartGraph.labelOf(data.header)}"');
        context.step(data.header, data.active,
          cadDoc.add(RevolveFeature(src, frame.origin, frame.direction, data.angle.value)));
      case "linearPattern":
        final data = context.bound(lines, node.kind, path);
        final source = context.bodySolid(data.source, path);
        final countVal = context.valid(PartFeatureSemantics.validatePatternCount(data.count, 2));
        context.step(data.header, data.active,
          cadDoc.add(LinearPatternFeature(source, countVal, context.mm(data.spacing),
          HxonPartGraph.requireVector(data.direction, "pattern direction"))));
      case "circularPattern":
        final data = context.bound(circles, node.kind, path);
        final source = context.bodySolid(data.source, path);
        final countVal = context.valid(PartFeatureSemantics.validatePatternCount(data.count, 2));
        final spanRad = context.valid(PartFeatureSemantics.validateCircularPatternSpanRad(data.span.value));
        final patRadius = context.valid(PartFeatureSemantics.validateCircularPatternRadius(context.mm(data.radius)));
        final frame = context.axisFrame(data.datum_axis, data.axis, Vector(), "pattern");
        final axis = frame.direction;
        final radial = if (data.radial != null) {
          HxonPartGraph.requireVector(data.radial, "pattern radial direction");
        } else {
          final d = PartFeatureSemantics.defaultPatternRadial(axis.x, axis.y, axis.z);
          Vector(d.x, d.y, d.z);
        };
        context.step(data.header, data.active, cadDoc.add(PolarPatternFeature(source, countVal, patRadius, spanRad, {
          origin: frame.origin,
          direction: axis,
          radialDirection: radial,
          orientInstances: data.orient,
          startAngle: data.start.value
        })));
      case "sweep":
        final data = context.bound(sweeps, node.kind, path);
        final profile = context.profileInput(data.profile, path);
        final edge = data.edge_name == null ? null : HxonEdgeSelector.recipe(data.edge_name,
          data.edge_geometry ?? "any");
        if (edge == null && data.edge_geometry != null) throw ParametricError("Choose a named path edge");
        final spine = edge == null ? context.profileInput(data.path, path, true) : context.solidInput(data.path, path);
        if (profile == spine) throw ParametricError("Choose a different path and profile");
        context.step(data.header, data.active, cadDoc.add(SweepFeature(profile, spine, edge)));
      case "loft":
        final data = context.bound(lofts, node.kind, path);
        final sections:Array<Feature> = [];
        for (key in data.sections) {
          final section = context.profileInput(key, path);
          if (sections.contains(section)) throw ParametricError("Each loft section must be distinct");
          sections.push(section);
        }
        final spine = data.spine == null
          ? null : context.profileInput(data.spine, path, true) as? ConstrainedSketchFeature
          ?? throw ParametricError("A loft's spine must be an open path");
        context.step(data.header, data.active, cadDoc.add(LoftFeature(sections, data.ruled, spine)));
      case "helix":
        final data = context.bound(helices, node.kind, path);
        final label = HxonPartGraph.labelOf(data.header);
        final frame = context.axisFrame(data.datum_axis, data.axis,
          context.point(data.origin_x, data.origin_y, data.origin_z),
          'helix "$label"');
        final xAxis = data.x_axis == null ? null : HxonPartGraph.requireVector(data.x_axis, 'helix "$label" x_axis');
        final spec = context.valid(PartFeatureSemantics.resolveHelixSpec({
          radius: context.mm(data.radius),
          endRadius: context.mmOpt(data.end_radius),
          pitch: context.mmOpt(data.pitch),
          height: context.mmOpt(data.height),
          turns: data.turns,
          hasProfile: data.profile != null,
          wireRadius: context.mmOpt(data.wire_radius),
          wireDiameter: context.mmOpt(data.wire_diameter),
          startAngleDeg: data.start_angle.value * (180.0 / Math.PI),
          explicitLeftHanded: data.left_handed,
          segmentsPerTurn: data.segments_per_turn,
          operation: data.operation,
          hasTarget: data.target != null,
          allowOpAliases: false
        }), 'helix "$label": ');
        final profFeat:Null<Feature> = switch spec.section {
          case ProfileSection:
            final profKey = data.profile ?? throw ParametricError('helix "$label" missing profile');
            context.profileInput(profKey, 'helix "$label" profile');
          case WireSection(_):
            null;
        };
        final wireRad:Null<Float> = switch spec.section {
          case ProfileSection: null;
          case WireSection(r): r;
        };
        final helixTool = cadDoc.add(HelixFeature({
          radius: spec.dims.radius,
          endRadius: spec.dims.endRadius,
          pitch: spec.dims.pitch,
          height: spec.dims.height,
          turns: spec.dims.turns,
          wireRadius: wireRad,
          profile: profFeat,
          origin: frame.origin,
          axis: frame.direction,
          xAxis: xAxis,
          startAngleDeg: spec.startAngleDeg,
          leftHanded: spec.leftHanded,
          segmentsPerTurn: spec.segmentsPerTurn
        }));
        final outFeat:Feature = switch spec.operation {
          case NewSolid:
            helixTool;
          case Combine(boolOp):
            final targetKey = data.target
              ?? throw ParametricError('helix "$label" operation "${data.operation}" requires target');
            final targetFeat = context.bodySolid(targetKey, 'helix "$label"');
            asTool(helixTool, label + ".tool");
            cadDoc.add(BooleanFeature(targetFeat, helixTool, context.toBooleanOperation(boolOp)));
        };
        context.step(data.header, data.active, outFeat, helixTool);
      case "rib":
        final data = context.bound(ribs, node.kind, path);
        final label = HxonPartGraph.labelOf(data.header);
        if (PartFeatureSemantics.validateRibSectionRefs(data.path != null, data.profile != null,
          data.source != null) is Err(reason)) {
          throw ParametricError('rib "$label": $reason');
        }
        final section:Feature = if (data.path != null) {
          final p = context.profileInput(data.path, 'rib "$label" path', true);
          if (!(p is ConstrainedSketchFeature && p.openPath))
            throw ParametricError('rib "$label" path requires an open_path constrained sketch');
          p;
        } else if (data.profile != null) {
          context.profileInput(data.profile, 'rib "$label" profile', false);
        } else {
          final srcKey = data.source ?? throw ParametricError('rib "$label" requires path, profile, or source');
          context.profileInput(srcKey, 'rib "$label" source', true);
        };
        final isOpenWeb = section is ConstrainedSketchFeature && section.openPath;
        final depth:Null<Float> = context.mmOpt(data.depth);
        final ribTool = cadDoc.add(RibFeature(section, isOpenWeb, context.mm(data.thickness), depth,
          data.draft.value * (180.0 / Math.PI), data.side, data.reversed));
        // Without a target or a body of its own to join, a rib is a separate solid.
        final outFeat:Feature = if (data.target != null || context.scope.named != null) {
          final targetFeat = context.bodySolid(data.target, 'rib "$label"');
          asTool(ribTool, label + ".tool");
          cadDoc.add(BooleanFeature(targetFeat, ribTool, BooleanOperation.Fuse));
        } else {
          ribTool;
        };
        context.step(data.header, data.active, outFeat, ribTool);
      case "thread":
        final data = context.bound(threads, node.kind, path);
        final label = HxonPartGraph.labelOf(data.header);
        final targetFeat = context.bodySolid(data.target.path, 'thread "$label"');
        final frame = context.axisFrame(data.datum_axis, data.axis,
          context.point(data.origin_x, data.origin_y, data.origin_z),
          'thread "$label"');
        final xAxis = data.x_axis == null ? null : HxonPartGraph.requireVector(data.x_axis, 'thread "$label" x_axis');
        final sideIsInternal = switch data.side.trim().toLowerCase() {
          case "external": false;
          case "internal": true;
          case other: throw ParametricError('thread "$label": unknown side "$other" (expected external or internal)');
        };
        final isInternal = data.is_internal ?? sideIsInternal;
        if (data.is_internal != null && node.field("side") != null && isInternal != sideIsInternal) {
          throw ParametricError('thread "$label": conflicting side="${data.side}" and is_internal=$isInternal');
        }
        final spec = context.valid(PartFeatureSemantics.resolveThreadSpec({
          majorDiameter: context.mmOpt(data.major_diameter),
          diameter: context.mmOpt(data.diameter),
          nominalDiameter: context.mmOpt(data.nominal_diameter),
          minorDiameter: context.mmOpt(data.minor_diameter),
          pitch: context.mm(data.pitch),
          length: context.mm(data.length),
          internal: isInternal,
          explicitLeftHanded: data.left_handed,
          cosmetic: data.cosmetic,
          startAngleDeg: data.start_angle.value * (180.0 / Math.PI),
          segmentsPerTurn: data.segments_per_turn,
          starts: data.starts,
          leadInChamfer: context.mm(data.lead_in_chamfer)
        }), 'thread "$label": ');
        if (spec.cosmetic) {
          // The block label names the thread when it is a metric designation of this size; the dimensions are in mm.
          final majorMm = spec.majorDiameter * context.mmPerUnit;
          final pitchMm = spec.pitch * context.mmPerUnit;
          final named = HxonThreadAttributes.metricSize(label);
          final labelled = named != null && Math.abs(named.major - majorMm) < 1e-6
            && Math.abs(named.pitch - pitchMm) < 1e-6;
          final designation = labelled ? label : 'M${majorMm}x$pitchMm';
          final mark = ThreadSpec(designation, majorMm, pitchMm, {
            starts: spec.starts,
            hand: spec.leftHanded ? ThreadHand.LeftHand : ThreadHand.RightHand,
            internal: spec.internal
          });
          context.step(data.header, data.active,
            cadDoc.add(ThreadFeature(spec, frame.origin, frame.direction, xAxis, targetFeat, mark)));
        } else {
          final threadTool = cadDoc.add(ThreadFeature(spec, frame.origin, frame.direction, xAxis));
          asTool(threadTool, label + ".tool");
          final outFeat = cadDoc.add(BooleanFeature(targetFeat, threadTool, BooleanOperation.Cut));
          context.step(data.header, data.active, outFeat, threadTool);
        }
      case "mirror":
        final data = context.bound(mirrors, node.kind, path);
        final source = context.bodySolid(data.source, path);
        final datum = data.datum_plane == null ? null : context.datumPlaneByRef(data.datum_plane, "mirror datum_plane");
        final planeToken = data.plane;
        final normal = if (datum != null) {
          datum.normal;
        } else if (node.field("normal") == null && planeToken != null) {
          final preset = context.valid(PartFeatureSemantics.parsePlanePreset(planeToken),
            'mirror "${HxonPartGraph.labelOf(data.header)}": ');
          final basis = PartFeatureSemantics.planePresetBasis(preset);
          preset == PlaneXZ ? Vector(0.0, 1.0, 0.0) : Vector(basis.nx, basis.ny, basis.nz);
        } else {
          HxonPartGraph.requireVector(data.normal, "mirror normal");
        };
        final origin = datum != null ? datum.origin : normal.scale(context.mm(data.offset));
        final keepOriginal = context.valid(PartFeatureSemantics.resolveMirrorKeepOriginal(data.mode, data.merge),
          'mirror "${HxonPartGraph.labelOf(data.header)}": ');
        final modeToken = keepOriginal ? "both" : "copy";
        context.step(data.header, data.active, cadDoc.add(MirrorFeature(source, origin, normal, modeToken)));
      case "split":
        final data = context.bound(splits, node.kind, path);
        final splitLabel = HxonPartGraph.labelOf(data.header);
        // A suppressed split leaves one body, whatever it would keep.
        final keepsBoth = PartFeatureSemantics.splitKeepsBoth(data.keep);
        if (!keepsBoth && data.secondary_body != null)
          throw ParametricError('split "$splitLabel": secondary_body requires keep = "both"');
        final target = context.bodySolid(data.target, 'split "$splitLabel"', keepsBoth);
        final datum = data.plane == null ? null : context.datumPlaneByRef(data.plane, 'split "$splitLabel" plane');
        final hasExplicitOrigin = data.origin != null;
        final origArr = data.origin;
        if (origArr != null && origArr.length != 3) {
          throw ParametricError('split "$splitLabel" origin requires 3 components');
        }
        final rawOx = origArr != null ? origArr[0] / context.mmPerUnit : 0.0;
        final rawOy = origArr != null ? origArr[1] / context.mmPerUnit : 0.0;
        final rawOz = origArr != null ? origArr[2] / context.mmPerUnit : 0.0;
        final hasExplicitNormal = node.field("normal") != null;
        final rawNorm = data.normal;
        if (rawNorm.length != 3) throw ParametricError('split "$splitLabel" normal requires 3 components');
        final resolved = context.valid(PartFeatureSemantics.resolveSplitPlane({
          datum: datum != null ? {
            ox: datum.origin.x,
            oy: datum.origin.y,
            oz: datum.origin.z,
            nx: datum.normal.x,
            ny: datum.normal.y,
            nz: datum.normal.z
          } : null,
          hasExplicitOrigin: hasExplicitOrigin,
          rawOx: rawOx,
          rawOy: rawOy,
          rawOz: rawOz,
          hasExplicitNormal: hasExplicitNormal,
          rawNx: rawNorm[0],
          rawNy: rawNorm[1],
          rawNz: rawNorm[2],
          offset: context.mm(data.offset),
          rawKeep: keepsBoth ? "positive" : data.keep
        }), 'split "$splitLabel": ');
        final feat = cadDoc.add(SplitFeature(target, Vector(resolved.ox, resolved.oy, resolved.oz),
          Vector(resolved.nx, resolved.ny, resolved.nz), resolved.keepNegative));
        final targetKey = context.takenKey;
        if (keepsBoth && data.active && targetKey != null) {
          final secondary = data.secondary_body == null
            ? null : context.valid(PartBodyTable.parseName(data.secondary_body), 'split "$splitLabel": ');
          final names = context.valid(context.bodyTable.splitNames(context.scope, targetKey, secondary),
            'split "$splitLabel": ');
          final negative = cadDoc.add(SplitFeature(target, Vector(resolved.ox, resolved.oy, resolved.oz),
            Vector(resolved.nx, resolved.ny, resolved.nz), true));
          negative.label = '$splitLabel (${names.secondary})';
          context.splitHalf = {feature: negative, names: names};
        }
        context.step(data.header, data.active, feat);
      case "boolean":
        final data = context.bound(booleans, node.kind, path);
        final first = context.compileByRef(data.first, 'boolean "${HxonPartGraph.labelOf(data.header)}" first');
        final second = context.compileByRef(data.second, 'boolean "${HxonPartGraph.labelOf(data.header)}" second');
        final op = context.toBooleanOperation(context.valid(PartFeatureSemantics.parseBooleanOp(data.operation, false),
          'boolean "${HxonPartGraph.labelOf(data.header)}": '));
        _ = context.spendSolid(first);
        _ = context.spendSolid(second);
        context.step(data.header, data.active, cadDoc.add(BooleanFeature(first, second, op)));
      case "combine":
        final data = context.bound(combines, node.kind, path);
        final owner = 'combine "${HxonPartGraph.labelOf(data.header)}"';
        final op = context.toBooleanOperation(context.valid(PartFeatureSemantics.parseBooleanOp(data.operation, true),
          '$owner: '));
        final toolNames = context.valid(PartFeatureSemantics.resolveCombineTools(data.target, data.tools), '$owner: ');
        var result = context.spendSolid(context.bodyHead(data.target.trim(), owner));
        for (i in 0...toolNames.length) {
          final tool = context.bodyHead(toolNames[i], owner);
          if (!data.keep_tools) _ = context.spendSolid(tool);
          final step = cadDoc.add(BooleanFeature(result, tool, op));
          final combineId = data.header.id;
          if (i + 1 < toolNames.length) {
            step.label = '${HxonPartGraph.labelOf(data.header)}.step$i';
            if (combineId != null) cadDoc.nameFeature(step, 'hxon-${combineId}__step$i');
          }
          result = step;
        }
        context.step(data.header, data.active, result);
      default:
        throw ParametricError('Unsupported block kind "${node.kind}" at $path');
    };
  }
}
