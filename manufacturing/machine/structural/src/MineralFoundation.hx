package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingFeature;
import materia.casting.CastingPatterns;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import std.collections.ReadonlyArray;

typedef CastInsertPlacement = {
  final id:String;
  final purpose:materia.casting.InsertSpec.InsertRole;
  final part:CastInsert;
  final pose:AssemblyFrame;
  final openings:Array<CastingOpening>;
}

typedef PostCureInsertPlacement = {
  final id:String;
  final purpose:materia.casting.InsertSpec.InsertRole;
  final part:CastInsert;
  final pose:AssemblyFrame;
}

/** A casting and its separately itemised steel inserts, with matching recesses.
 * Layouts belong to the machine using this assembly, not to the component core.
 */
class MineralFoundation extends MachineAssembly {
  public final body:MineralCasting;

  final inserts:Array<CastInsertPlacement>;
  final declaredLifting:Array<materia.casting.CastingLiftingPoint>;
  final bonded:Array<PostCureInsertPlacement> = [];
  // Components declared by this source as permanent during the pour. Parts
  // added later (such as removable levelling plates) belong to service assembly.
  final pouredMembers:Array<String> = ["casting"];

  public function new(bodyValues:ComponentValues,
      placements:Array<CastInsertPlacement>,
      ?rootInsert:String,
      ?postCure:Array<PostCureInsertPlacement>,
      ?liftingPoints:Array<materia.casting.CastingLiftingPoint>) {
    super();
    if (placements == null) throw "Foundation needs an insert list";
    inserts = [];
    declaredLifting = materia.casting.CastingLiftingPoint.CastingLiftingPoints
      .snapshot(materia.project.CanonicalJson
      .toJsonValue(materia.casting.CastingLiftingPoint.CastingLiftingPoints.records(liftingPoints ?? [])));
    final v = materia.machine.component.ComponentRecipeSupport.resolve(MineralCasting.parameters(), bodyValues);
    final features = CastingPatterns.decode(v.token("features"));
    final ids:Map<String, Bool> = ["casting" => true];
    for (row in placements) {
      if (row == null || row.id == null || row.id == ""
        || ids.exists(row.id) || row.part == null) {
        throw "Foundation inserts need unique ids and steel parts";
      }
      ids.set(row.id, true);
      if (row.openings == null) throw "Foundation insert requires declared recess openings: " + row.id;
      final recess:CastingFeature = {
        id: 'insert-${row.id}',
        kind: InsertRecess,
        geometry: {
          solid: materia.casting.CastingFeature.CastingGeometrySolid.Insert(row.part.bodySpec()),
          pose: F.compose(F.identity(), row.pose)
        },
        openings: [for (opening in row.openings) {
          kind: opening.kind, target: opening.target
        }],
        draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
        cornerRadius: 0,
        owner: row.id,
        adjustable: []
      };
      // Validate references with the complete feature set, including caller features.
      final copy = recess;
      features.push(copy);
      inserts.push({id: row.id, purpose: row.purpose, part: row.part, pose: copy.geometry.pose,
        openings: copy.openings});
    }
    materia.casting.CastingLiftingPoint.CastingLiftingPoints.validate(declaredLifting, [for (row in inserts) {
      id: row.id, role: materia.casting.InsertSpec.InsertRoles.read(row.part.parameterToken("role")),
      spec: row.part.insertSpec()
    }]);
    if (rootInsert != null
      && (rootInsert == "casting" || !ids.exists(rootInsert))) {
      throw "Unknown foundation root insert";
    }
    final embedded:Array<materia.casting.InsertAnchorage.EmbeddedInsertAnchors> = [];
    for (row in inserts) {
      final spec = row.part.insertSpec();
      if (spec.anchorage is Bolted(_, _)) {
        embedded.push({owner: row.id, pose: row.pose, spec: spec});
      }
    }
    if (materia.casting.InsertAnchorage.EmbeddedAnchors
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("embeddedAnchors"))).length
      > 0) {
      throw "Foundation anchor occupancy is derived from its source inserts, not authored twice";
    }
    v.setToken("embeddedAnchors",
      materia.project.CanonicalJson.write(materia.casting.InsertAnchorage.EmbeddedAnchors.records(embedded)));
    v.setToken("features", CastingPatterns.encode(features));
    body = MineralCasting(v);
    validateDatums();
    validateHoleExits();
    withGroup("casting", () -> addComponent("casting", body));
    for (row in inserts) {
      var anchors:Array<InsertAnchorGeometry.InsertAnchorComponent>;
      try anchors = InsertAnchorGeometry.components(row.part.insertSpec()) catch (error:Exception) throw "Insert "
        + row.id + ": " + '$error';
      // An insert with anchor hardware gets its own folder inside its purpose group, so its bolts sit with it.
      final group = anchors.length == 0 ? purposeGroup(row.purpose) : purposeGroup(row.purpose) + "/" + row.id;
      withGroup(group, () -> addComponent(row.id, row.part, row.pose));
      pouredMembers.push(row.id);
      if (row.id == rootInsert) {
        addMemberConnector(row.id, "castingSeat", F.compose(F.inverse(row.pose), body.connector("mount").frame));
        addMate("casting-insert", "fixed", row.id, "castingSeat", "casting", "mount");
      } else {
        addMemberConnector("casting", row.id + "Seat", F.compose(row.pose, row.part.connector("mount").frame));
        addMate(row.id + "-cast-in", "fixed", "casting", row.id + "Seat", row.id, "mount");
      }
      for (hardware in anchors) {
        final id = row.id + "-" + hardware.role;
        if (ids.exists(id)) throw "Duplicate foundation anchor member: " + id;
        ids.set(id, true);
        withGroup(group, () -> addComponent(id, hardware.part, F.compose(row.pose, hardware.pose)));
        pouredMembers.push(id);
        addMemberConnector(row.id, id + "Seat", hardware.pose);
        addMemberConnector(id, "castAnchorSeat", F.identity());
        addMate(id + "-cast-in", "fixed", row.id, id + "Seat", id, "castAnchorSeat");
      }
      exposeConnector(row.id, row.id, "top");
    }
    final bonds = body.postCureBonds();
    final service = postCure ?? [];
    if (bonds.length != service.length) throw "Post-cure receivers and insert placements must agree";
    for (row in service) {
      if (row == null || row.part == null || ids.exists(row.id)) throw "Duplicate or invalid post-cure insert";
      ids.set(row.id, true);
      final matches = bonds.filter(bond -> bond.insertId == row.id);
      if (matches.length != 1) throw "Missing post-cure receiver: " + row.id;
      validateBond(row, matches[0]);
      bonded.push({id: row.id, purpose: row.purpose, part: row.part, pose: F.compose(F.identity(), row.pose)});
      withGroup(purposeGroup(row.purpose), () -> addComponent(row.id, row.part, row.pose));
      addMemberConnector("casting", row.id + "Bond", row.pose);
      addMate(row.id + "-bonded-after-cure", "fixed", "casting", row.id + "Bond", row.id, "mount");
      exposeConnector(row.id, row.id, "top");
    }
    if (rootInsert != null) exposeConnector("mount", rootInsert, "mount");
    else exposeConnector("mount", "casting", "mount");
    FoundationIntegrity.checkGroups(this).throwIfErrors();
  }

  /** Library source purpose owns both an insert and its anchor hardware. */
  public static function purposeGroup(role:String):String return switch role {
    case "table-mount": "tableSeats";
    case "lifting-mount": "liftingPoints";
    case "threaded-anchor": "threadedAnchors";
    case "generic-mount": "mountingSeats";
    case "guide-seat": "guideSeats";
    case "bearing-seat": "bearingSeats";
    case "column-mount": "columnMounts";
    case "leveling-seat": "levelingSeats";
    case "hatch-mount": "hatchMounts";
    case "drive-mount": "driveSeats";
    case "enclosure-mount": "enclosureSeats";
    case "tray-clamp-mount": "trayClampSeats";
    default: throw 'Unknown foundation insert purpose "$role"';
  };

  public function liftingPoints():Array<materia.casting.CastingLiftingPoint> return materia.casting.CastingLiftingPoint.CastingLiftingPoints
    .snapshot(materia.project.CanonicalJson
    .toJsonValue(materia.casting.CastingLiftingPoint.CastingLiftingPoints.records(declaredLifting)));

  function validateBond(row:PostCureInsertPlacement, bond:materia.casting.PostCureBond):Void {
    final spec = row.part.insertSpec();
    var diameter:Float;
    var height:Float;
    switch spec.body {
      case Primitive(Cylinder(d, h)):
        diameter = d;
        height = h;
      default:
        throw "Bonded receiver requires a cylindrical insert: " + row.id;
    }
    final hole = bond.receiver;
    final top = F.transformPoint(F.compose(F.inverse(hole.frame), row.pose), 0, 0, height);
    final bottom = F.transformPoint(F.compose(F.inverse(hole.frame), row.pose), 0, 0, 0);
    if (Math.abs(top.x) + Math.abs(top.y) + Math.abs(bottom.x) + Math.abs(bottom.y) > 1e-7
      || top.z > 0 || bottom.z <= 0 || bottom.z >= hole.depth
      || diameter >= hole.diameter) {
      throw "Bonded insert does not fit its declared receiver: " + row.id;
    }
    final scope = materia.cad.modeling.Scope();
    defer scope.close();
    final raw = MineralCasting(body.values().copy().setToken("buildStage",
      materia.casting.InsertStages.InsertStage.BeforeCasting));
    final casting = scope.own(raw.geometry());
    final tool = scope.own(CastingCavityCad.receiver(hole));
    final common = scope.own(casting.intersect(tool));
    if (Math.abs(common.volume() - tool.volume())
      > 1e-6) {
      throw "Post-cure receiver breaks into a cavity or outside the casting: " + row.id;
    }
    // The declared back-wall rule is physical source geometry, not evidence.
    final rawBack = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]))[0];
    final back:materia.casting.InsertHole = {
      id: rawBack.id,
      frame: rawBack.frame,
      diameter: rawBack.diameter,
      depth: rawBack.depth + hole.limits.minBack,
      extent: rawBack.extent,
      thread: rawBack.thread,
      tapDrill: rawBack.tapDrill,
      threadDepth: rawBack.threadDepth,
      clearanceDiameter: rawBack.clearanceDiameter,
      counterbore: rawBack.counterbore,
      relief: rawBack.relief,
      limits: rawBack.limits
    };
    final backTool = scope.own(CastingCavityCad.receiver(back));
    final backCommon = scope.own(casting.intersect(backTool));
    if (Math.abs(backCommon.volume() - backTool.volume())
      > 1e-6) {
      throw "Post-cure receiver lacks its declared back wall: " + row.id;
    }
    final rawWall = materia.casting.InsertHole.InsertHoleCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue([hole]))[0];
    final wall:materia.casting.InsertHole = {
      id: rawWall.id,
      frame: rawWall.frame,
      diameter: rawWall.diameter + 2 * hole.limits.minWall,
      depth: rawWall.depth,
      extent: rawWall.extent,
      thread: rawWall.thread,
      tapDrill: rawWall.tapDrill,
      threadDepth: rawWall.threadDepth,
      clearanceDiameter: rawWall.clearanceDiameter,
      counterbore: rawWall.counterbore,
      relief: rawWall.relief,
      limits: rawWall.limits
    };
    final wallTool = scope.own(CastingCavityCad.receiver(wall));
    final wallCommon = scope.own(casting.intersect(wallTool));
    if (Math.abs(wallCommon.volume() - wallTool.volume())
      > 1e-6) {
      throw "Post-cure receiver lacks its declared radial wall: " + row.id;
    }
  }

  public function postCureLocations():Array<PostCureInsertPlacement> return [for (row in bonded) {
    id: row.id, purpose: row.purpose, part: row.part, pose: F.compose(F.identity(), row.pose)
  }];

  function validateDatums():Void {
    final scheme = body.foundationDatumScheme();
    final interfaces = body.precisionRequirements();
    if (scheme == null) {
      if (interfaces.length > 0
        || inserts.any(insert -> insert.part.insertSpec().interfaces.length > 0)) {
        diagnostics.warning("casting.datum.missing",
          "casting",
          "Precision interfaces have no source datum scheme.");
      }
      return;
    }
    final unresolved = materia.casting.FoundationDatumScheme.FoundationDatums.validateSource(scheme,
      body.castingEnvelope(), body.castingFeatures(), [for (insert in inserts) {
        final specification = insert.part.insertSpec();
        {
          id: insert.id, pose: insert.pose, holes: specification.holes, interfaces: specification.interfaces
        };
      }], interfaces);
    for (datum in unresolved) {
      diagnostics.warning("casting.datum.unsupported",
        datum.datumId,
        datum.reason + ": " + datum.featureId);
    }
  }

  /** A through thread needs an accessible exit, never a closure buried in resin.
   * The actual finished cavities are authoritative; the insert's own recess is
   * excluded because a point on its boundary cannot establish access behind it.
   */
  function validateHoleExits():Void {
    final cavities = body.finishedCavities();
    for (row in inserts) {
      final specification = row.part.insertSpec();
      final before = materia.casting.InsertStages.holes(specification,
        materia.casting.InsertStages.InsertStage.BeforeCasting);
      for (source in specification.holes) {
        final physical = before.filter(hole -> hole.id == source.id);
        final hole = physical.length == 1 ? physical[0] : source;
        final thread = hole.thread;
        if (hole.extent != Through || thread == null) continue;
        final frame = F.compose(row.pose, hole.frame);
        final exit = F.compose(frame, F.translation(0, 0, hole.depth));
        if (materia.casting.CastingHoleExits.intersectsMaterial(body.castingEnvelope(),
          cavities,
          body.castingFeatures(),
          exit,
          thread.majorDiameter / 2,
          row.id)) {
          throw "Through insert thread exits into casting material: " + row.id + "/" + hole.id;
        }
      }
    }
  }

  /** Physical load-path occupancy in foundation coordinates, before finishing.
   * Keep resin-only geometry separate for mix quantities, fill and section models.
   * Permanent steel and anchors occupy material; temporary tooling does not.
   */
  public function asCastCompositeGeometry():materia.cad.modeling.Part {
    final poses = solvedPoses();
    final members = components();
    final ids = pouredMembers.copy();
    final cache = materia.machine.assembly.PosedParts();
    final owned:Array<materia.cad.modeling.Part> = [];
    defer {
      for (part in owned) part.close();
      cache.close();
    }
    for (member in members) {
      if (ids.contains(member.id)) {
        var part = member.component;
        if ((part is MineralCasting)) {
          part = MineralCasting(part.values().copy().setToken("buildStage",
            materia.casting.InsertStages.InsertStage.BeforeCasting));
        }
        else if ((part is CastInsert)) {
          part = CastInsert(part.values().copy().setToken("buildStage",
            materia.casting.InsertStages.InsertStage.BeforeCasting));
        }
        final memberPose = poses.get(member.id);
        if (memberPose == null) throw 'Missing solved pose for "${member.id}"';
        final placed = cache.posed(part, memberPose);
        owned.push(placed);
        placed.shape.setThreadedFaces([]);
      }
    }
    return materia.cad.modeling.Part.fuseAll(owned);
  }

  public function castingMemberIds():ReadonlyArray<String> return pouredMembers;

  public function insertLocations():Array<CastInsertPlacement> return [for (row in inserts) {
    id: row.id, purpose: row.purpose, part: row.part, pose: F.compose(F.identity(), row.pose),
    openings: [for (opening in row.openings) {
      kind: opening.kind, target: opening.target
    }]
  }];

  public function insertRecessLinks():Array<{recessId:String,
    insertId:String}> return [for (feature in body.castingFeatures()) if (feature.kind == InsertRecess
    && feature.owner != null) {
      recessId: feature.id, insertId: feature.owner
    }];

  public function castingByWeight():{material:String, kg:Float} return body.castingByWeight();
}
