package materia.cad.ir;

import materia.cad.ir.FeatureGraphGeometry2D.Pt2;
import materia.cad.ir.FeatureGraphOpBuilders.FeatureGraphBuildState;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.cad.ir.SolidEdit.RadiusStop;
import materia.cad.ir.SolidEdit.SolidEdits;
import materia.component.Blueprint.BlueprintFeature;

/** Encoders for the edits of `SolidEdits`. */
class FeatureGraphEditOps {
  public static function encodeFaceEdit(state:FeatureGraphBuildState, kind:String, f:BlueprintFeature, tag:String,
      tagPrefix:String):Result<Int, String> {
    final fields = f.fields;
    final owner = 'FeatureGraph $kind "${f.id}"';
    final srcIdx = try source(state, f, owner);
    final madeBy = FeatureGraphFieldReader.readString(fields, ["made_by"]);
    final faces = switch SolidEdits.resolveFaces({
      faces: FeatureGraphFieldReader.readStringList(fields, ["faces"]),
      indices: null,
      madeBy: madeBy,
      selector: FeatureGraphFieldReader.readString(fields, ["select"]),
      radius: FeatureGraphFieldReader.readOptionalLength(fields, ["radius"])
    }) {
      case Ok(found): found;
      case Err(reason): return Err('$owner: $reason');
    };
    var flags = 0;
    var radius = 0.0;
    final picks = switch faces {
      case Picked(names): names;
      case MadeBy(id): ['$tagPrefix$id:'];
      case Selected(selector, wanted):
        flags = selectorFlag(selector);
        radius = wanted ?? 0.0;
        [];
    };
    final offset = kind == "offset_face";
    final distance = offset
      ? switch SolidEdits.resolveOffset(faces, FeatureGraphFieldReader.readOptionalLength(fields, ["distance"])) {
        case Ok(OffsetFaces(_, value)): value;
        case Ok(_): return Err('$owner has no distance');
        case Err(reason): return Err('$owner: $reason');
      }
        : 0.0;
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(offset
      ? FeatureGraphOpCode.OFFSET_FACE : FeatureGraphOpCode.DELETE_FACE, {
        target: srcIdx,
        p0: offset ? distance : radius,
        p1: offset ? radius : 0.0,
        flags: flags,
        tag: tag,
        tagFields: picks
      })));
  }

  /** A fillet with a radius law, or one that rounds a whole face. */
  public static function encodeFillet(state:FeatureGraphBuildState, f:BlueprintFeature,
      tag:String):Result<Int, String> {
    final fields = f.fields;
    final owner = 'FeatureGraph fillet "${f.id}"';
    final srcIdx = try source(state, f, owner);
    if (fields.exists("mode")) {
      final mode = FeatureGraphFieldReader.readString(fields, ["mode"]);
      if (mode != "full_round") return Err('$owner: unknown mode "$mode"');
      final faces = FeatureGraphFieldReader.readStringList(fields, ["faces"]) ?? [];
      if (SolidEdits.resolveFullRound(faces.length > 0 ? faces[0] : null, faces.slice(1)) is Err(reason))
        return Err('$owner: $reason');
      state.consumed.set(srcIdx, true);
      return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.FILLET, {
        target: srcIdx,
        flags: FeatureGraphOpCode.FILLET_FLAG_FULL_ROUND,
        tag: tag,
        tagFields: faces
      })));
    }
    final law = try readLaw(fields.get("law"), owner);
    if (law.length < 2 || law[0].x != 0.0 || law[law.length - 1].x != 1.0)
      return Err('$owner: the radius law runs from 0 to 1');
    final between:Array<RadiusStop> = [for (stop in law.slice(1, law.length - 1)) {u: stop.x, radius: stop.y}];
    if (SolidEdits.resolveRadiusLaw(law[0].y, law[law.length - 1].y, between) is Err(reason)) {
      return Err('$owner: $reason');
    }
    final selector = try FeatureGraphFieldReader.readEdgeSelectorFlags(fields, owner);
    final axis = fields.exists("axis")
      ? try FeatureGraphFieldReader.readUnitVec3(fields, ["axis"], {x: 0.0, y: 0.0, z: 1.0}, '$owner axis')
      : {x: 0.0, y: 0.0, z: 0.0};
    final loop = state.profileLoopCounts.length;
    FeatureGraphGeometry2D.appendProfileLoop(state.profileXy, state.profileLoopCounts, state.profileLoopZ, law, 0.0);
    state.consumed.set(srcIdx, true);
    return Ok(state.pushOp(FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.FILLET, {
      target: srcIdx,
      a: axis,
      profileLoopOffset: loop,
      profileLoopCount: 1,
      flags: selector | FeatureGraphOpCode.FILLET_FLAG_VARIABLE,
      tag: tag,
      tagFields: FeatureGraphFieldReader.readStringList(fields, ["picks"]) ?? []
    })));
  }

  static function source(state:FeatureGraphBuildState, f:BlueprintFeature, owner:String):Result<Int, String> {
    final id = FeatureGraphFieldReader.readString(f.fields, ["source", "target"]);
    final index = id != null ? (state.idToOpIndex.get(id) ?? -1) : state.lastSolidIdx;
    return index < 0 ? Err('$owner missing source feature') : Ok(index);
  }

  static function readLaw(value:Null<std.expression.Value>, owner:String):Result<Array<Pt2>, String> {
    final law:Array<Pt2> = [];
    if (value is List(stops)) {
      for (stop in stops) {
        switch stop {
          case List([Number(u, _), Number(radius, _)]): law.push({x: u, y: radius});
          default: return Err('$owner: each stop of the radius law is [position, radius]');
        }
      }
    }
    return Ok(law);
  }

  static function selectorFlag(selector:String):Int return switch selector {
    case "top": FeatureGraphOpCode.FACE_SELECT_TOP;
    case "bottom": FeatureGraphOpCode.FACE_SELECT_BOTTOM;
    case "front": FeatureGraphOpCode.FACE_SELECT_FRONT;
    case "back": FeatureGraphOpCode.FACE_SELECT_BACK;
    case "left": FeatureGraphOpCode.FACE_SELECT_LEFT;
    case "right": FeatureGraphOpCode.FACE_SELECT_RIGHT;
    case "hole": FeatureGraphOpCode.FACE_SELECT_HOLE;
    case "boss": FeatureGraphOpCode.FACE_SELECT_BOSS;
    default: FeatureGraphOpCode.FACE_SELECT_FILLET;
  }
}
