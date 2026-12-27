package materia.casting;

/** Component paths name the part owning the interface; machine axes name joints.
 * Both can be qualified when an assembly is nested, without interpreting labels.
 */
@:wire enum InterfaceMember {
  @:id(1) ComponentInterface(memberId:String, interfaceId:String);
  @:id(2) MachineAxis(axisId:String);
}

/** Geometric relations use the member's actual kind: plane-line parallelism
 * means a perpendicular plane normal and line direction; plane-line squareness
 * means parallel normal and direction. Normals are not substituted for planes.
 */
@:wire enum InterfaceRelationshipKind implements Equatable {
  @:id(1) Coplanar;
  @:id(2) Parallel;
  @:id(3) Perpendicular;
  @:id(4) Distance(separationMm:Float);
  @:id(5) Straightness;
  @:id(6) InPlaneParallelism;
  @:id(7) InPlaneSquareness;
}

/** Angular budgets retain their declared measurement length rather than silently
 * interpreting micrometres per 300 mm as an absolute position tolerance.
 */
@:wire enum RelationshipTolerance {
  @:id(1) Linear(maxDeviationMm:Float);
  /** Lateral rise over a gage span measured along the ideal reference direction;
   * its angular slope is maxDeviationMm/spanMm (tan of the allowed angle).
   */
  @:id(2) PerLength(maxDeviationMm:Float, spanMm:Float);
}

enum abstract MetrologyMethod(String) to String {
  var IndicatorReversal = "indicator-reversal";
  var ElectronicLevel = "electronic-level";
  var AxisMasterIndicator = "axis-master-indicator";
  var GraniteSquareIndicator = "granite-square-indicator";
  var AutocollimatorReversal = "autocollimator-reversal";
  var LaserStraightness = "laser-straightness";
}

@:wire typedef InterfaceMetrology = {
  @:id(1) var method:MetrologyMethod;
  @:id(2) var instrumentReference:CastingInput.CastingTextInput;
  /** Physical measurement uncertainty, in mm at the tolerance's declared span.
   * Unresolved means missing evidence, never an unbounded design tolerance.
   */
  @:id(3) var uncertaintyMm:CastingInput;
}

@:wire typedef InterfaceRelationship = {
  @:id(1) var id:String;
  @:id(2) var kind:InterfaceRelationshipKind;
  @:id(3) var members:Array<InterfaceMember>;
  @:id(4) var tolerance:RelationshipTolerance;
  @:id(5) var metrology:InterfaceMetrology;
}

/** The assembly supplies ownership; interface names are local to their source. */
typedef ScopedInterfaceRequirement = {
  var member:InterfaceMember;
  var requirement:InterfaceRequirement;
}

class InterfaceRelationships {
  /** Resolve both directions of the source/assembly contract. A relationship must
   * name existing interfaces and each participating interface must reference it.
   * This checks declarations only, never measured alignment or uncertainty.
   */
  public static function validateReferences(relationships:Array<InterfaceRelationship>,
      interfaces:Array<ScopedInterfaceRequirement>,
      axisIds:Array<String>):Void {
    final sources:Map<String, InterfaceRequirement> = [];
    for (source in interfaces) {
      final requirement = InterfaceRequirement.InterfaceRequirements.copy([source.requirement])[0];
      final interfaceId = switch source.member {
        case ComponentInterface(_, id):
          id;
        case MachineAxis(_):
          throw "Machine axis cannot own an interface requirement";
      };
      if (interfaceId != requirement.id) throw "Scoped interface ID differs from requirement: " + requirement.id;
      final key = memberKey(source.member);
      if (sources.exists(key)) throw "Duplicate scoped interface: " + key;
      sources.set(key, requirement);
    }
    final axes:Map<String, Bool> = [];
    for (axis in axisIds) {
      CastingRecordCodec.referencePath(axis);
      if (axes.exists(axis)) throw "Duplicate machine axis: " + axis;
      axes.set(axis, true);
    }
    final resolved:Map<String, InterfaceRelationship> = [];
    for (relationship in copy(relationships)) {
      resolved.set(relationship.id, relationship);
      for (member in relationship.members) {
        switch member {
          case MachineAxis(axis):
            if (!axes.exists(axis)) throw "Unknown relationship machine axis: " + relationship.id + ": " + axis;
          default:
            final key = memberKey(member);
            final source = sources.get(key);
            if (source == null) throw "Unknown relationship interface: " + relationship.id + ": " + key;
            if (!source.relationshipIds.contains(relationship.id))
              throw "Interface omits participating relationship: " + relationship.id + ": " + key;
        }
      }
    }
    for (key => value in sources) {
      final source = value;
      for (id in source.relationshipIds) {
        final relationship = resolved.get(id);
        if (relationship == null) throw "Unknown interface relationship: " + key + ": " + id;
        var found = false;
        for (member in relationship.members) {
          if (memberKey(member) == key) found = true;
        }
        if (!found) throw "Interface references unrelated relationship: " + key + ": " + id;
      }
    }
  }

  public static function snapshot(raw:std.json.JsonValue):Array<InterfaceRelationship> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid interface relationship list";
    if (rows.length > 512) throw "Too many interface relationships";
    final result:Array<InterfaceRelationship> = [];
    final seen:Map<String, Bool> = [];
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "interface relationship");
      CastingRecordCodec.jsonFields(row, ["id", "kind", "members", "tolerance", "metrology"]);
      final id = CastingRecordCodec.jsonString(row, "id");
      CastingFeatureCodec.identifier(id);
      if (seen.exists(id)) throw "Duplicate interface relationship: " + id;
      seen.set(id, true);
      final kindRaw = CastingRecordCodec.jsonField(row, "kind");
      final kind = readKind(kindRaw ?? std.json.JsonValue.Null);
      final members:Array<InterfaceMember> = [];
      final keys:Array<String> = [];
      final rawMembers = CastingRecordCodec.jsonArray(row, "members");
      if (rawMembers.length > 128) throw "Too many relationship members: " + id;
      for (value in rawMembers) {
        final member = readMember(value);
        final key = memberKey(member);
        if (keys.contains(key)) throw "Duplicate relationship member: " + id;
        keys.push(key);
        members.push(member);
      }
      final validCount = switch kind {
        case Straightness:
          members.length == 1;
        case Distance(_), Perpendicular, InPlaneSquareness:
          members.length == 2;
        case Coplanar, Parallel, InPlaneParallelism:
          members.length >= 2;
      };
      if (!validCount) throw "Invalid relationship member count: " + id;
      members.sort((a, b) -> std.Comparison.compare(memberKey(a), memberKey(b)));
      final tolRaw = CastingRecordCodec.jsonField(row, "tolerance");
      final tolerance = readTolerance(tolRaw ?? std.json.JsonValue.Null);
      final angular = switch kind {
        case Parallel, Perpendicular, InPlaneParallelism, InPlaneSquareness:
          true;
        default:
          false;
      };
      final perLength = switch tolerance {
        case PerLength(_, _):
          true;
        case Linear(_):
          false;
      };
      if (angular != perLength) throw "Relationship tolerance needs the correct linear/angular basis: " + id;
      final m = CastingRecordCodec.requireFieldObject(row, "metrology", "relationship metrology");
      CastingRecordCodec.jsonFields(m, ["method", "instrumentReference", "uncertaintyMm"]);
      final instrumentRaw = CastingRecordCodec.jsonField(m, "instrumentReference");
      final uncertaintyRaw = CastingRecordCodec.jsonField(m, "uncertaintyMm");
      final instrument = CastingInput.CastingInputs.text(instrumentRaw ?? std.json.JsonValue.Null);
      final uncertainty = CastingInput.CastingInputs.number(uncertaintyRaw ?? std.json.JsonValue.Null);
      if (uncertainty is Known(value)) {
        if (value <= 0) throw "Measurement uncertainty must be positive: " + id;
      }
      result.push({
        id: id,
        kind: kind,
        members: members,
        tolerance: tolerance,
        metrology: {
          method: readMethod(CastingRecordCodec.jsonString(m, "method")),
          instrumentReference: instrument,
          uncertaintyMm: uncertainty
        }
      });
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }

  public static function records(relationships:Array<InterfaceRelationship>):Array<std.json.JsonValue> {
    final result:Array<std.json.JsonValue> = [];
    final ordered = relationships.copy();
    ordered.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (r in ordered) {
      final members = r.members.copy();
      members.sort((a, b) -> std.Comparison.compare(memberKey(a), memberKey(b)));
      result.push(materia.project.CanonicalJson.toJsonValue({
        id: r.id,
        kind: kindRecord(r.kind),
        members: [for (m in members) memberRecord(m)],
        tolerance: toleranceRecord(r.tolerance),
        metrology: {
          method: (r.metrology.method: String),
          instrumentReference: CastingInput.CastingInputs.textRecord(r.metrology.instrumentReference),
          uncertaintyMm: CastingInput.CastingInputs.record(r.metrology.uncertaintyMm)
        }
      }));
    }
    return result;
  }

  public static function copy(rows:Array<InterfaceRelationship>):Array<InterfaceRelationship>
    return snapshot(std.json.JsonValue.List(records(rows)));

  /** Definition ID remains stable in source requirements; only physical member paths move. */
  public static function remapMembers(relationship:InterfaceRelationship,
      map:(String) -> String):InterfaceRelationship {
    final source = copy([relationship])[0];
    final result:InterfaceRelationship = {id: source.id,
      kind: source.kind,
      members: [for (member in source.members) switch member {
        case ComponentInterface(part, face):
          ComponentInterface(map(part), face);
        case MachineAxis(axis):
          MachineAxis(map(axis));
      }],
        tolerance: source.tolerance,
        metrology: source.metrology};
    return copy([result])[0];
  }

  public static function maxDeviation(t:RelationshipTolerance):Float return switch t {
    case Linear(mm), PerLength(mm, _):
      mm;
  };

  /** Null is missing physical evidence; a negative value cannot qualify the relationship. */
  public static function uncertaintyMargin(r:InterfaceRelationship):Null<Float> {
    final uncertainty = r.metrology.uncertaintyMm;
    return switch uncertainty {
      case Known(value):
        maxDeviation(r.tolerance) - value;
      case Unresolved(_):
        null;
    };
  }

  public static function memberKey(member:InterfaceMember):String
    return materia.project.CanonicalJson.encode(memberRecord(member));

  public static function readMember(raw:std.json.JsonValue):InterfaceMember {
    final obj = CastingRecordCodec.requireObject(raw, "interface relationship member");
    final kind = CastingRecordCodec.jsonString(obj, "kind");
    final result = switch kind {
      case "component-interface":
        CastingRecordCodec.jsonFields(obj, ["kind", "memberId", "interfaceId"]);
        ComponentInterface(CastingRecordCodec.jsonString(obj, "memberId"),
          CastingRecordCodec.jsonString(obj, "interfaceId"));
      case "machine-axis":
        CastingRecordCodec.jsonFields(obj, ["kind", "axisId"]);
        MachineAxis(CastingRecordCodec.jsonString(obj, "axisId"));
      default:
        throw "Unknown interface relationship member";
    };
    memberRecord(result);
    return result;
  }

  public static function memberRecord(m:InterfaceMember):std.json.JsonValue return switch m {
    case ComponentInterface(member, face):
      CastingRecordCodec.referencePath(member);
      CastingFeatureCodec.identifier(face);
      materia.project.CanonicalJson.toJsonValue({
        kind: "component-interface",
        memberId: member,
        interfaceId: face
      });
    case MachineAxis(axis):
      CastingRecordCodec.referencePath(axis);
      materia.project.CanonicalJson.toJsonValue({
        kind: "machine-axis",
        axisId: axis
      });
  };

  static function readKind(raw:std.json.JsonValue):InterfaceRelationshipKind {
    final obj = CastingRecordCodec.requireObject(raw, "interface relationship kind");
    final kind = CastingRecordCodec.jsonString(obj, "kind");
    if (kind == "distance") {
      CastingRecordCodec.jsonFields(obj, ["kind", "separationMm"]);
      final distance = CastingRecordCodec.jsonNumber(obj, "separationMm");
      if (distance < 0) throw "Relationship separation cannot be negative";
      return Distance(distance);
    }
    CastingRecordCodec.jsonFields(obj, ["kind"]);
    return switch kind {
      case "coplanar":
        Coplanar;
      case "parallel":
        Parallel;
      case "perpendicular":
        Perpendicular;
      case "straightness":
        Straightness;
      case "in-plane-parallelism":
        InPlaneParallelism;
      case "in-plane-squareness":
        InPlaneSquareness;
      default:
        throw "Unknown interface relationship kind";
    };
  }

  public static function kindRecord(kind:InterfaceRelationshipKind):std.json.JsonValue return switch kind {
    case Coplanar:
      materia.project.CanonicalJson.toJsonValue({kind: "coplanar"});
    case Parallel:
      materia.project.CanonicalJson.toJsonValue({kind: "parallel"});
    case Perpendicular:
      materia.project.CanonicalJson.toJsonValue({kind: "perpendicular"});
    case Distance(mm):
      materia.project.CanonicalJson.toJsonValue({kind: "distance", separationMm: mm});
    case Straightness:
      materia.project.CanonicalJson.toJsonValue({kind: "straightness"});
    case InPlaneParallelism:
      materia.project.CanonicalJson.toJsonValue({kind: "in-plane-parallelism"});
    case InPlaneSquareness:
      materia.project.CanonicalJson.toJsonValue({kind: "in-plane-squareness"});
  };

  static function readTolerance(raw:std.json.JsonValue):RelationshipTolerance {
    final obj = CastingRecordCodec.requireObject(raw, "relationship tolerance");
    final kind = CastingRecordCodec.jsonString(obj, "kind");
    final mm = CastingRecordCodec.jsonNumber(obj, "maxDeviationMm");
    if (mm <= 0) throw "Relationship tolerance must be positive";
    return switch kind {
      case "linear":
        CastingRecordCodec.jsonFields(obj, ["kind", "maxDeviationMm"]);
        Linear(mm);
      case "per-length":
        CastingRecordCodec.jsonFields(obj, ["kind", "maxDeviationMm", "spanMm"]);
        final span = CastingRecordCodec.jsonNumber(obj, "spanMm");
        if (span <= 0) throw "Relationship evaluation span must be positive";
        PerLength(mm, span);
      default:
        throw "Unknown relationship tolerance basis";
    };
  }

  public static function toleranceRecord(t:RelationshipTolerance):std.json.JsonValue return switch t {
    case Linear(mm):
      materia.project.CanonicalJson.toJsonValue({kind: "linear", maxDeviationMm: mm});
    case PerLength(mm, span):
      materia.project.CanonicalJson.toJsonValue({kind: "per-length", maxDeviationMm: mm, spanMm: span});
  };

  public static function readMethod(token:String):MetrologyMethod return switch token {
    case "indicator-reversal":
      IndicatorReversal;
    case "electronic-level":
      ElectronicLevel;
    case "axis-master-indicator":
      AxisMasterIndicator;
    case "granite-square-indicator":
      GraniteSquareIndicator;
    case "autocollimator-reversal":
      AutocollimatorReversal;
    case "laser-straightness":
      LaserStraightness;
    default:
      throw "Unknown interface metrology method";
  };
}
