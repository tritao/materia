package materia.cad.ui;

import app.core.ui.DraftInput.VcbCommand;
import app.core.ui.SceneSurface.SceneItemView;
import materia.cad.modeling.Vector;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ShapeSnapIndex;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.sketch.edit.DimensionInput;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.PartMoveCopyDraft.PartCopyPattern;
import materia.cad.ui.PartPushPullDraft.PartFacePick;
import materia.cad.ui.PartSolidDraft.SolidDimension;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import materia.cad.ui.PartHandles.PartHandleSpec;

/** Builds the drag-handle specs, and their drag geometry, that `PartHandles` draws over an open part. */
internal class PartHandleSpecs {
  /** A pull or offset shorter than this does nothing. */
  internal static inline final AT_REST_MM:Float = 1e-4;
  /** How closely the view may run along a pull before the ray says nothing about its distance. */
  static inline final END_ON_COS:Float = 0.97;

  public function new(final part:HxonPartProject, final scene:CadPartSceneSurface) {}

  /** Build the 3D handle specs for whichever `PartFeatureDraft` is currently open on `part`. */
  internal function activeHandles():Array<PartHandleSpec> {
    final draft = part.featureDraft;
    if (draft == null || part.editingSketch || part.pickingReference || part.pickingEdges) return [];
    final pull = draft.pushPull;
    if (pull != null) return [pushPullHandle(pull)];
    final emboss = draft.emboss;
    if (emboss != null) return [embossHandle(emboss)];
    final offset = draft.faceOffset;
    if (offset != null) return [faceOffsetHandle(offset)];
    final brep = draft.brep;
    if (brep != null && brep.face != null) return [stretchHandle(brep, brep.face)];
    final item = scene.sceneObject(part.objectId);
    final doc = part.current.partDocument;
    if (item == null || doc == null) return [];
    final cx = item.x;
    final cy = item.y;
    final cz = item.z;
    final unit = doc.part.length_unit;

    if (brep != null) {
      // Radii have no direction of their own: stand their handles side by side over the part.
      return [for (index in 0...brep.values.length) valueHandle(brep, index,
        Vec3(cx + (index - (brep.values.length - 1) * 0.5) * item.width * 0.5, cy, cz + item.depth * 0.5),
        Vec3(0.0, 0.0, 1.0))];
    }

    final length = draft.length;
    if (length != null) {
      final parsed = DimensionInput.parse(length.text, ParameterKind.Length, unit);
      final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 1.0;
      if (length.kind == "extrude" || length.kind == "pad" || length.kind == "pocket") {
        final dir = extrudeAxis(doc, length);
        final sign = (length.kind == "pocket" ? -1.0 : 1.0) * (length.reversed ? -1.0 : 1.0);
        final origin = [cx, cy, cz + item.depth * 0.5 * sign];
        return [{
          id: "length:" + length.id,
          label: length.label,
          origin: origin,
          axis: [dir.x * sign, dir.y * sign, dir.z * sign],
          value: currentMm,
          unit: "mm",
          minValue: 0.1,
          maxValue: 10000.0,
          canFlip: length.canReverse,
          flipped: length.reversed,
          apply: (val, flip, fast) -> part.previewLength(formatNum(val) + " mm", flip, fast)
        }];
      }
      // Fillet / Chamfer radius/distance handle anchored on picked edge midpoint or top corner.
      final anchor = edgeAnchor(item) ?? [cx + item.width * 0.5, cy + item.height * 0.5, cz + item.depth * 0.5];
      return [{
        id: "blend:" + length.id,
        label: length.kind == "fillet" ? "R" : "C",
        origin: anchor,
        axis: [0.57735, 0.57735, 0.57735],
        value: currentMm,
        unit: "mm",
        minValue: 0.05,
        maxValue: 500.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> part.previewLength(formatNum(val) + " mm", false, fast)
      }];
    }

    final solid = draft.solid;
    if (solid != null) {
      final handles = solidHandles(solid, item, unit);
      if (handles.length > 0) return handles;
    }

    final hole = draft.hole;
    if (hole != null) {
      final result:Array<PartHandleSpec> = [];
      final plane = hole.placementPlane;
      final mm = doc.document.metresPerUnit * 1000.0;
      final xField = hole.field("x");
      final yField = hole.field("y");
      final xParsed = xField != null ? DimensionInput.parse(xField.text, ParameterKind.Length, unit) : null;
      final yParsed = yField != null ? DimensionInput.parse(yField.text, ParameterKind.Length, unit) : null;
      final hxMm = xParsed != null && xParsed.ok && Math.isFinite(xParsed.canonical) ? xParsed.canonical : 0.0;
      final hyMm = yParsed != null && yParsed.ok && Math.isFinite(yParsed.canonical) ? yParsed.canonical : 0.0;
      final holeOrigin = if (plane != null) {
        final world = plane.toWorld(Vector(hxMm / mm, hyMm / mm, 0.0));
        [
          world.x * doc.document.metresPerUnit,
          world.y * doc.document.metresPerUnit,
          world.z * doc.document.metresPerUnit
        ];
      } else {
        [cx, cy, cz + item.depth * 0.5];
      };
      final xDir = plane != null ? plane.xDirection.normalized() : Vector.X();
      final yDir = plane != null ? plane.yDirection.normalized() : Vector.Y();
      final normal = plane != null ? plane.normal.normalized() : Vector.Z();

      final diam = hole.field("diameter");
      if (diam != null && diam.editable) {
        final parsed = DimensionInput.parse(diam.text, ParameterKind.Length, unit);
        final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 5.0;
        result.push({id: "hole:diameter:" + hole.id,
          label: "Ø",
          origin: holeOrigin,
          axis: [xDir.x, xDir.y, xDir.z],
          value: currentMm,
          unit: "mm",
          minValue: 0.2,
          maxValue: 1000.0,
          canFlip: false,
          flipped: false,
          apply: (val, _, fast) -> {
            diam.text = formatNum(val) + " mm";
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      final depth = hole.visible("depth") ? hole.field("depth") : null;
      if (depth != null && depth.editable) {
        final parsed = DimensionInput.parse(depth.text, ParameterKind.Length, unit);
        final currentMm = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : 5.0;
        result.push({id: "hole:depth:" + hole.id,
          label: "Depth",
          origin: holeOrigin,
          axis: [-normal.x, -normal.y, -normal.z],
          value: currentMm,
          unit: "mm",
          minValue: 0.2,
          maxValue: 10000.0,
          canFlip: false,
          flipped: false,
          apply: (val, _, fast) -> {
            depth.text = formatNum(val) + " mm";
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      if (hole.style == "counterbore") {
        final cbDepth = hole.field("recess_depth");
        final cbDia = hole.field("recess_diameter");
        if (cbDepth != null && cbDepth.editable) {
          final parsedDep = DimensionInput.parse(cbDepth.text, ParameterKind.Length, unit);
          final currentDepMm = parsedDep.ok && Math.isFinite(parsedDep.canonical) ? parsedDep.canonical : 2.0;
          final parsedDia = cbDia != null ? DimensionInput.parse(cbDia.text, ParameterKind.Length, unit) : null;
          final radM = (parsedDia != null && parsedDia.ok && Math.isFinite(parsedDia.canonical)
            ? parsedDia.canonical * 0.5 : 4.5) * 0.001;
          result.push({id: "hole:cbore-depth:" + hole.id,
            label: "CB Depth",
            origin: [
              holeOrigin[0] + xDir.x * radM,
              holeOrigin[1] + xDir.y * radM,
              holeOrigin[2] + xDir.z * radM
            ],
            axis: [-normal.x, -normal.y, -normal.z],
            value: currentDepMm,
            unit: "mm",
            minValue: 0.1,
            maxValue: 5000.0,
            canFlip: false,
            flipped: false,
            apply: (val, _, fast) -> {
              cbDepth.text = formatNum(val) + " mm";
              return fast ? part.previewFeatureFast() : part.previewFeature();
            }
          });
        }
      }
      if (hole.boltCircleEnabled) {
        final bcd = hole.field("bolt_circle_diameter");
        if (bcd != null && bcd.editable) {
          final parsedBcd = DimensionInput.parse(bcd.text, ParameterKind.Length, unit);
          final currentRadMm = parsedBcd.ok && Math.isFinite(parsedBcd.canonical) ? parsedBcd.canonical * 0.5 : 10.0;
          result.push({id: "hole:bolt-circle:" + hole.id,
            label: "BC R",
            origin: holeOrigin,
            axis: [yDir.x, yDir.y, yDir.z],
            value: currentRadMm,
            unit: "mm",
            minValue: 0.5,
            maxValue: 5000.0,
            canFlip: false,
            flipped: false,
            apply: (val, _, fast) -> {
              bcd.text = formatNum(val * 2.0) + " mm";
              return fast ? part.previewFeatureFast() : part.previewFeature();
            }
          });
        }
      }
      return result;
    }

    final split = draft.split;
    if (split != null && split.offsetEditable) {
      final currentOffMm = split.offsetMm(unit);
      final posMm = split.baseOriginMm.add(split.normal.scale(currentOffMm));
      return [{id: "split:offset:" + split.id,
        label: "Offset",
        origin: [posMm.x * 0.001, posMm.y * 0.001, posMm.z * 0.001],
        axis: [split.normal.x, split.normal.y, split.normal.z],
        value: currentOffMm,
        unit: "mm",
        minValue: -10000.0,
        maxValue: 10000.0,
        canFlip: split.keepEditable,
        flipped: split.keep == "negative",
        apply: (val, flip, fast) -> {
          split.setInput(formatNum(val) + " mm", flip ? "negative" : "positive");
          return fast ? part.previewFeatureFast() : part.previewFeature();
        }
      }];
    }

    final thread = draft.thread;
    if (thread != null && thread.lengthEditable) {
      final currentLenMm = thread.lengthMm(unit);
      final tipMm = thread.originMm.add(thread.axis.scale(currentLenMm));
      return [{id: "thread:length:" + thread.id,
        label: "Length",
        origin: [tipMm.x * 0.001, tipMm.y * 0.001, tipMm.z * 0.001],
        axis: [thread.axis.x, thread.axis.y, thread.axis.z],
        value: currentLenMm,
        unit: "mm",
        minValue: 0.5,
        maxValue: 10000.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> {
          thread.lengthText = formatNum(val) + " mm";
          return fast ? part.previewFeatureFast() : part.previewFeature();
        }
      }];
    }

    final flange = draft.sheetFlange;
    if (flange != null) {
      final result:Array<PartHandleSpec> = [];
      final currentLenMm = flange.lengthMm(unit);
      final currentAbsDeg = flange.angleDeg();
      final sign = flange.flipped ? -1.0 : 1.0;
      final rad = currentAbsDeg * Math.PI / 180.0;
      final legDir = flange.edgeOutward.scale(Math.cos(rad))
        .add(flange.wallNormal.scale(sign * Math.sin(rad))).normalized();
      final sweepDir = flange.wallNormal.scale(sign * Math.cos(rad))
        .subtract(flange.edgeOutward.scale(Math.sin(rad))).normalized();
      final baseOrigin = [
        flange.edgeMidpointMm.x * 0.001,
        flange.edgeMidpointMm.y * 0.001,
        flange.edgeMidpointMm.z * 0.001
      ];
      if (flange.lengthEditable) {
        result.push({id: "sheetFlange:length:" + flange.id,
          label: "Length",
          origin: baseOrigin,
          axis: [legDir.x, legDir.y, legDir.z],
          value: currentLenMm,
          unit: "mm",
          minValue: 0.5,
          maxValue: 5000.0,
          canFlip: flange.angleEditable,
          flipped: flange.flipped,
          apply: (val, flip, fast) -> {
            flange.setInput(formatNum(val) + " mm", flange.angleText, flip);
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      if (flange.angleEditable) {
        final tipOrigin = [
          baseOrigin[0] + legDir.x * currentLenMm * 0.001,
          baseOrigin[1] + legDir.y * currentLenMm * 0.001,
          baseOrigin[2] + legDir.z * currentLenMm * 0.001
        ];
        result.push({id: "sheetFlange:angle:" + flange.id,
          label: "Angle",
          origin: tipOrigin,
          axis: [sweepDir.x, sweepDir.y, sweepDir.z],
          value: currentAbsDeg,
          unit: "deg",
          minValue: 5.0,
          maxValue: 175.0,
          canFlip: false,
          flipped: false,
          apply: (val, _, fast) -> {
            flange.setInput(flange.lengthText, formatNum(val) + " deg", flange.flipped);
            return fast ? part.previewFeatureFast() : part.previewFeature();
          }
        });
      }
      return result;
    }

    final mirror = draft.mirror;
    if (mirror != null) return mirrorHandles(mirror, item, unit);
    final rib = draft.rib;
    if (rib != null) return ribHandles(rib, unit);
    final jog = draft.sheetJog;
    if (jog != null) return jogHandles(jog, unit);
    final hem = draft.sheetHem;
    if (hem != null) return hemHandles(hem, unit);
    final corner = draft.sheetCorner;
    if (corner != null) return cornerHandles(corner, unit);

    return [];
  }

  /** Raises the lettering out of its face, or sinks it in. */
  function embossHandle(emboss:PartEmbossDraft):PartHandleSpec {
    final profile = emboss.face.profile;
    final rest = profile.toWorld(centroid(profile.outer.points));
    final value = emboss.signedDepthMm;
    return {id: "emboss:" + emboss.id,
      label: "Depth",
      origin: rest.add(profile.normal.scale(value)).scale(0.001).toArray(),
      axis: profile.normal.toArray(),
      value: value,
      unit: "mm",
      minValue: -1000.0,
      maxValue: 1000.0,
      canFlip: Math.abs(value) >= AT_REST_MM,
      flipped: false,
      apply: (val, flip, fast) -> {
        emboss.setDepth(flip ? -val : val);
        return previewMoved(emboss.signedDepthMm, fast);
      }
    };
  }

  /** Pulls the face along its normal from the middle of its outline. */
  function pushPullHandle(pull:PartPushPullDraft):PartHandleSpec {
    final profile = pull.face.profile;
    final rest = profile.toWorld(centroid(profile.outer.points));
    final value = pull.signedDistanceMm;
    return {id: "push-pull:" + pull.id,
      label: "Push/Pull",
      origin: rest.add(profile.normal.scale(value)).scale(0.001).toArray(),
      axis: profile.normal.toArray(),
      value: value,
      unit: "mm",
      minValue: -10000.0,
      maxValue: 10000.0,
      canFlip: Math.abs(value) >= AT_REST_MM,
      flipped: false,
      apply: (val, flip, fast) -> {
        final wanted = flip ? -val : val;
        // Setting the same distance again would forget what the drag snapped to.
        if (Math.abs(wanted - pull.signedDistanceMm) > 1e-6) pull.setDistance(wanted);
        return previewMoved(pull.signedDistanceMm, fast);
      },
        follow: ray -> {
      if (Math.abs(ray.dir.dot(profile.normal)) > END_ON_COS) return null;
      pull.updateFromDragRay(ray.origin, ray.dir,
        ShapeSnapIndex.flush(ray.candidates, profile.origin, profile.normal), ray.toleranceMm, ray.gridMm);
      if (pull.inference?.kind == InferenceKind.FlushHeight) return pull.signedDistanceMm;
      // The arrow is grabbed at its tip, beside the face's own origin; measure from where it was grabbed.
      final grabbed = SpatialInference3D.rayLineParameter(ray.startOrigin, ray.startDir, rest, profile.normal)
        ?? ray.startValue;
      final shifted = ray.origin.add(profile.origin.sub(rest))
        .sub(profile.normal.scale(grabbed - ray.startValue));
      pull.updateFromDragRay(shifted, ray.dir, [], 0.0, ray.gridMm);
      return pull.signedDistanceMm;
    }
    };
  }

  function stretchHandle(brep:PartBrepEditDraft, face:PartFacePick):PartHandleSpec {
    final profile = face.profile;
    final rest = profile.toWorld(centroid(profile.outer.points));
    return valueHandle(brep, 0, rest.add(profile.normal.scale(brep.values[0].mm)).scale(0.001), profile.normal);
  }

  /** A typed or dragged length of a B-Rep edit; `origin` is in world metres. */
  function valueHandle(brep:PartBrepEditDraft, index:Int, origin:Vec3, axis:Vec3):PartHandleSpec {
    final value = brep.values[index];
    return {id: "brep:" + value.field + ":" + brep.id,
      label: value.label,
      origin: origin.toArray(),
      axis: axis.toArray(),
      value: value.mm,
      unit: "mm",
      minValue: brep.signed ? -10000.0 : AT_REST_MM,
      maxValue: 10000.0,
      canFlip: brep.signed && Math.abs(value.mm) >= AT_REST_MM,
      flipped: false,
      apply: (val, flip, fast) -> {
        _ = brep.setValue(index, flip ? -val : val);
        return previewMoved(value.mm, fast);
      }
    };
  }

  /** Moves the outline in or out from the middle of its longest side. */
  function faceOffsetHandle(offset:PartFaceOffsetDraft):PartHandleSpec {
    final profile = offset.face.profile;
    final points = profile.outer.points;
    var from = points[0];
    var to = points[1 % points.length];
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      if (between(a, b) > between(from, to) + 1e-9) {
        from = a;
        to = b;
      }
    }
    // The outline runs counterclockwise, so its outside is on the right.
    final length = Math.max(1e-9, between(from, to));
    final outward = profile.xAxis.scale((to.y - from.y) / length)
      .add(profile.yAxis.scale((from.x - to.x) / length));
    final rest = profile.toWorld(Vec2((from.x + to.x) * 0.5, (from.y + to.y) * 0.5));
    final value = offset.signedOffsetMm;
    return {id: "face-offset:" + offset.id,
      label: "Offset",
      origin: rest.add(outward.scale(value)).scale(0.001).toArray(),
      axis: outward.toArray(),
      value: value,
      unit: "mm",
      minValue: -10000.0,
      maxValue: 10000.0,
      canFlip: Math.abs(value) >= AT_REST_MM,
      flipped: false,
      apply: (val, flip, fast) -> {
        final wanted = flip ? -val : val;
        if (Math.abs(wanted - offset.signedOffsetMm) > 1e-6) _ = offset.setOffset(wanted);
        return previewMoved(offset.signedOffsetMm, fast);
      },
        follow: ray -> {
      final grabbed = SpatialInference3D.rayPlane(ray.startOrigin, ray.startDir, profile.origin, profile.normal);
      if (grabbed == null) return null;
      final ownOutline = (at:Vec3) -> Math.abs(at.sub(profile.origin).dot(profile.normal)) < 1e-6
        && Math.abs(FaceTopologyQuery.signedDistance(points, profile.toLocal(at))) < 1e-6;
      final targets = ray.candidates.filter(feature -> switch feature {
        case Vertex(p) | EdgeMidpoint(p, _, _) | ArcCenter(p, _, _): !ownOutline(p);
        case EdgeSegment(_, _) | FacePlane(_, _, _): false;
      });
      _ = offset.updateFromDragRay(ray.origin, ray.dir, targets, ray.toleranceMm, ray.gridMm);
      if (offset.snapCue != null) return offset.signedOffsetMm;
      final shift = grabbed.sub(rest).dot(outward) - ray.startValue;
      _ = offset.updateFromDragRay(ray.origin.sub(outward.scale(shift)), ray.dir, [], 0.0, ray.gridMm);
      return offset.signedOffsetMm;
    }
    };
  }

  static function between(a:Vec2, b:Vec2):Float
    return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

  /** The centre of area of a closed polygon. */
  static function centroid(points:ReadonlyArray<Vec2>):Vec2 {
    final area = FaceTopologyQuery.signedArea(points);
    if (Math.abs(area) < 1e-9) return points[0];
    var x = 0.0;
    var y = 0.0;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      final cross = a.x * b.y - b.x * a.y;
      x += (a.x + b.x) * cross;
      y += (a.y + b.y) * cross;
    }
    return Vec2(x / (6.0 * area), y / (6.0 * area));
  }

  /** Previews a pull or offset, or shows the committed solid when it was brought back to nothing. */
  function previewMoved(value:Float, fast:Bool):Bool
    return Math.abs(value) < AT_REST_MM ? HxonPartDraftSupport.showAtRest(part) : preview(fast);

  /** One arrow per world axis on a solid selected as a whole. Dropping one opens a linear pattern of it. */
  internal function copyHandles():Array<PartHandleSpec> {
    if (part.editingFeature || part.rolledBack || scene.selectedId != part.objectId || !part.hasSolid) return [];
    if (scene.pickedFaceInfo() != null || scene.partEdgeSelection().length > 0) return [];
    final item = scene.sceneObject(part.objectId);
    if (item == null || !part.canAddSolid("linearPattern")) return [];
    final half = [item.width * 0.5, item.height * 0.5, item.depth * 0.5];
    return [for (i => name in ["X", "Y", "Z"]) {
      final axis = [for (k in 0...3) k == i ? 1.0 : 0.0];
      final repeat = (command:Null<VcbCommand>, value:Float) -> switch PartMoveCopyDraft.linear(command, value, axis) {
        case Ok(pattern): PartMoveCopyDraft.open(part, pattern);
        case Err(reason): Err(reason);
      };
      {
        id: "copy:" + name,
        label: "Copy " + name,
        origin: [item.x + axis[0] * half[0], item.y + axis[1] * half[1], item.z + axis[2] * half[2]],
        axis: axis,
        value: 0.0,
        unit: "mm",
        minValue: -10000.0,
        maxValue: 10000.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, _) -> repeat(null, val).isOk(),
        repeat: repeat,
        copies: true
      };
    }];
  }

  /** The draft's main dimension, plus the span of a circular pattern. */
  function solidHandles(solid:PartSolidDraft, item:SceneItemView, unit:String):Array<PartHandleSpec> {
    final result:Array<PartHandleSpec> = [];
    final top = [item.x, item.y, item.z + item.depth * 0.5];
    final primary = solid.dimensions.find(d -> d.editable
      && (d.key == "angle" || d.key == "thickness" || d.key == "spacing" || d.key == "radius"));
    if (primary != null) {
      final axis = primary.key == "spacing" || primary.key == "radius" ? [1.0, 0.0, 0.0] : [0.0, 0.0, 1.0];
      result.push(solidHandle(solid, primary, top, axis, unit));
    }
    final span = solid.dimensions.find(d -> d.editable && d.key == "span");
    if (span != null) {
      result.push(solidHandle(solid, span, [item.x + item.width * 0.5, item.y, top[2]], [0.0, 1.0, 0.0], unit));
    }
    return result;
  }

  function solidHandle(solid:PartSolidDraft, field:SolidDimension, origin:Array<Float>, axis:Array<Float>,
      unit:String):PartHandleSpec {
    final isAngle = field.type == ParameterKind.Angle;
    final parsed = DimensionInput.parse(field.text, field.type, unit);
    final value = if (parsed.ok && Math.isFinite(parsed.canonical)) {
      isAngle ? parsed.shown : parsed.canonical;
    } else {
      isAngle ? 90.0 : 2.0;
    };
    // Deleting a typed count returns to the values the gesture started from.
    final before = [for (item in solid.dimensions) item.text];
    final direction = solid.choices.find(choice -> choice.key == "direction");
    final directionBefore = direction?.value;
    function restore():Void {
      for (i in 0...before.length) solid.dimensions[i].text = before[i];
      if (direction != null && directionBefore != null) direction.value = directionBefore;
    }
    final repeats = solid.kind == "linearPattern" || solid.kind == "circularPattern";
    return {id: "solid:" + solid.id + ":" + field.key,
      label: field.label,
      origin: origin,
      axis: axis,
      value: value,
      unit: isAngle ? "deg" : "mm",
      minValue: if (field.key == "span") -360.0 else if (isAngle) 1.0 else 0.1,
      maxValue: isAngle ? 360.0 : 10000.0,
      canFlip: false,
      flipped: false,
      apply: (val, _, fast) -> {
        if (repeats) restore();
        field.text = formatNum(val) + (isAngle ? " deg" : " mm");
        return preview(fast);
      },
        repeat: repeats ? (command, val) -> {
      restore();
      final pattern = try repeatedPattern(solid, field.key, command, val, unit);
      _ = try PartMoveCopyDraft.applyTo(solid, pattern);
      return preview(false) ? Ok(true) : Err(part.sketchMessage);
    } : null};
  }

  /** What `*N` / `/N` means on a pattern handle holding `value`. */
  static function repeatedPattern(solid:PartSolidDraft, key:String, command:Null<VcbCommand>, value:Float,
      unit:String):Result<PartCopyPattern, String> {
    function read(name:String, fallback:Float):Float {
      final field = solid.dimensions.find(item -> item.key == name);
      if (field == null) return fallback;
      final parsed = DimensionInput.parse(field.text, field.type, unit);
      if (!parsed.ok || !Math.isFinite(parsed.canonical)) return fallback;
      return field.type == ParameterKind.Angle ? parsed.shown : parsed.canonical;
    }
    if (solid.kind == "linearPattern") {
      final direction = solid.choices.find(choice -> choice.key == "direction");
      final along = direction == null ? null : PartMoveCopyDraft.vector(direction.value);
      return PartMoveCopyDraft.linear(command, value, along ?? [1.0, 0.0, 0.0]);
    }
    final start = read("start", 0.0);
    if (key == "span") return PartMoveCopyDraft.circular(command, value, read("radius", 0.0), start);
    // A radius is not a length to repeat, so both counts spread the instances over the authored span.
    final spread = switch command {
      case VcbRepeat(count): VcbDivide(count);
      default: command;
    };
    return PartMoveCopyDraft.circular(spread, read("span", 360.0), value, start);
  }

  function preview(fast:Bool):Bool return fast ? part.previewFeatureFast() : part.previewFeature();

  static function metres(mm:Vector):Array<Float> return [mm.x * 0.001, mm.y * 0.001, mm.z * 0.001];

  static function direction(axis:Vector):Array<Float> return [axis.x, axis.y, axis.z];

  /** The plane offset; its flip toggle keeps or drops the original body. A datum plane pins the offset at zero. */
  function mirrorHandles(mirror:PartMirrorDraft, item:SceneItemView, unit:String):Array<PartHandleSpec> {
    if (!mirror.offsetEditable && !mirror.mergeEditable) return [];
    final value = mirror.offsetMm(unit);
    final normal = mirror.normal;
    // Beside the body rather than at the world origin, which may be far from it.
    final body = Vector(item.x, item.y, item.z).scale(1000.0);
    final away = body.subtract(mirror.planeOriginMm(unit)).dot(normal);
    return [{id: "mirror:offset:" + mirror.id,
      label: mirror.merge ? "Mirror" : "Mirror only",
      origin: metres(body.subtract(normal.scale(away))),
      axis: direction(normal),
      value: value,
      unit: "mm",
      minValue: mirror.offsetEditable ? -10000.0 : value,
      maxValue: mirror.offsetEditable ? 10000.0 : value,
      canFlip: mirror.mergeEditable,
      flipped: !mirror.merge,
      apply: (val, flip, fast) -> {
        // Only a moved handle rewrites the text, so that toggling `merge` leaves the offset as it was typed.
        mirror.setInput(Math.abs(val - mirror.offsetMm(unit)) < 1e-6 ? mirror.offsetText : lengthText(val), !flip);
        return preview(fast);
      }
    }];
  }

  function ribHandles(rib:PartRibDraft, unit:String):Array<PartHandleSpec> {
    final result:Array<PartHandleSpec> = [];
    final thickness = rib.thicknessMm(unit);
    final height = rib.openWeb ? rib.depthMm(unit) : 0.0;
    final across = rib.thicknessAxis();
    final side = rib.side == "negative" ? -1.0 : 1.0;
    final reach = rib.side == "both" ? thickness * 0.5 : thickness;
    if (rib.thicknessEditable) {
      result.push({id: "rib:thickness:" + rib.id,
        label: "T",
        origin: metres(rib.frame.originMm.add(rib.depthAxis().scale(height * 0.5)).add(across.scale(side * reach))),
        axis: direction(across.scale(side)),
        value: thickness,
        unit: "mm",
        minValue: 0.1,
        maxValue: 1000.0,
        canFlip: rib.sideEditable,
        flipped: rib.side == "negative",
        apply: (val, flip, fast) -> {
          rib.thicknessText = lengthText(val);
          if (flip != (rib.side == "negative")) rib.flipSide();
          return preview(fast);
        }
      });
    }
    if (rib.depthEditable) {
      result.push({id: "rib:depth:" + rib.id,
        label: "Height",
        origin: metres(rib.frame.originMm.add(rib.depthAxis().scale(height))),
        axis: direction(rib.depthAxis()),
        value: height,
        unit: "mm",
        minValue: 0.1,
        maxValue: 10000.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> {
          rib.depthText = lengthText(val);
          return preview(fast);
        }
      });
    }
    return result;
  }

  function jogHandles(jog:SheetJogDraft, unit:String):Array<PartHandleSpec> {
    final result:Array<PartHandleSpec> = [];
    final offset = jog.offsetMm(unit);
    final rise = jog.frame.wallNormal.scale(jog.flipped ? -1.0 : 1.0);
    final step = jog.frame.midpointMm.add(rise.scale(offset));
    if (jog.offsetEditable) {
      result.push({id: "sheetJog:offset:" + jog.id,
        label: "Offset",
        origin: metres(step),
        axis: direction(rise),
        value: offset,
        unit: "mm",
        minValue: Math.fceil(jog.minimumOffsetMm(unit) * 100.0) / 100.0,
        maxValue: 5000.0,
        canFlip: jog.sideEditable,
        flipped: jog.flipped,
        apply: (val, flip, fast) -> {
          jog.offsetText = lengthText(val);
          jog.flipped = flip;
          return preview(fast);
        }
      });
    }
    if (jog.heightEditable) {
      final height = jog.heightMm(unit);
      result.push({id: "sheetJog:height:" + jog.id,
        label: "Height",
        origin: metres(step.add(jog.frame.edgeOutward.scale(height))),
        axis: direction(jog.frame.edgeOutward),
        value: height,
        unit: "mm",
        minValue: 0.5,
        maxValue: 5000.0,
        canFlip: false,
        flipped: false,
        apply: (val, _, fast) -> {
          jog.heightText = lengthText(val);
          return preview(fast);
        }
      });
    }
    return result;
  }

  function hemHandles(hem:SheetHemDraft, unit:String):Array<PartHandleSpec> {
    if (!hem.lengthEditable) return [];
    final length = hem.lengthMm(unit);
    final fold = hem.frame.wallNormal.scale(hem.direction() * (hem.thicknessMm + hem.gapMm(unit)));
    // The return runs back over the wall it is folded from.
    final back = hem.frame.edgeOutward.scale(-1.0);
    return [{id: "sheetHem:length:" + hem.id,
      label: "Hem",
      origin: metres(hem.frame.midpointMm.add(fold).add(back.scale(length))),
      axis: direction(back),
      value: length,
      unit: "mm",
      minValue: 0.5,
      maxValue: 1000.0,
      canFlip: hem.flipEditable,
      flipped: hem.flip,
      apply: (val, flip, fast) -> {
        hem.setInput(lengthText(val), flip);
        return preview(fast);
      }
    }];
  }

  function cornerHandles(corner:SheetCornerReliefDraft, unit:String):Array<PartHandleSpec> {
    if (!corner.radiusEditable) return [];
    final radius = corner.radiusMm(unit);
    final inward = corner.frame.inward;
    return [{id: "sheetCorner:radius:" + corner.id,
      label: corner.reliefKind == "rectangular" ? "Half width" : "R",
      origin: metres(corner.frame.cornerMm.add(inward.scale(radius))),
      axis: direction(inward),
      value: radius,
      unit: "mm",
      minValue: 0.1,
      maxValue: 500.0,
      canFlip: false,
      flipped: false,
      apply: (val, _, fast) -> {
        corner.radiusText = lengthText(val);
        return preview(fast);
      }
    }];
  }

  static function lengthText(value:Float):String return formatNum(value) + " mm";

  function extrudeAxis(doc:materia.cad.parametric.DocumentHxon, length:PartLengthDraft):Vector {
    final existing = doc.featureByBlockId(length.id) as? ExtrudeFeature;
    if (existing != null) {
      final v = Vector(existing.x.value, existing.y.value, existing.z.value);
      if (v.length() > 1e-6) return v.normalized();
    }
    final sketch = part.activeSketch;
    if (sketch != null) return sketch.sketch.plane.normal.normalized();
    return Vector.Z();
  }

  function edgeAnchor(item:SceneItemView):Null<Array<Float>> {
    final segments = scene.partEdgeSegments;
    if (segments == null || segments.length == 0) return null;
    final seg = segments[0];
    if (seg.length < 6) return null;
    return [item.x + (seg[0] + seg[3]) * 0.5, item.y + (seg[1] + seg[4]) * 0.5, item.z + (seg[2] + seg[5]) * 0.5];
  }

  internal static function formatNum(v:Float):String {
    final r = v.roundTo(2);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
