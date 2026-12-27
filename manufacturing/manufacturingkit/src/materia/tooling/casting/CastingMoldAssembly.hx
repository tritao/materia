package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.BoxAlgebra;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.tooling.ToolingDocument;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.casting.CastingMoldPlan.CastingMoldOptions;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.MoldFixtures;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.casting.MoldPanels.RaisedWalls;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelJoints;

/** Multi-core bridge, EPS access, and rigid-former allocation builder for `CastingMoldPlanner`. */
class CastingMoldAssembly {
  public static function build(d:ToolingDocument,
      o:CastingMoldOptions,
      geometryChecks:Array<materia.tooling.ToolingValidation>):CastingMoldPlan {
    final e = CastingMoldSupport.shellBounds(d);
    final r = d.recipe;
    final t = r.panel.measuredThickness;
    final l = r.minimumLigament;
    final exactRegions = CastingMoldSupport.requiresRegions(d);
    if (o.precision.length != d.input.inserts.length) throw "Every insert needs a precision process record";
    final strategies = CastingStrategies.resolve(d);
    final reusable = strategies.filter(v -> v.strategy == CoreStrategy.ReusableFormer);
    for (index in 0...reusable.length) {
      for (other in index + 1...reusable.length) {
        final a = reusable[index];
        final b = reusable[other];
        if (a.priority == b.priority && MoldRegions.overlaps(MoldRegions.feature(d, a.featureId),
          MoldRegions.feature(d, b.featureId),
          1e-7,
          a.featureId)) {
          throw "Overlapping reusable formers require distinct priorities: " + a.featureId + ", "
            + b.featureId;
        }
      }
    }
    final sideEPS = Map<String, Bool>();
    final epsVolumes = Map<String, String>();
    final bodies = Map<String, MoldBox>();
    final low = e.z;
    var raisedWalls = RaisedWalls.EastWest;
    for (i in d.input.inserts) {
      final b = CastingMoldSupport.insertStockBounds(d, i.id);
      final face = InsertFixturePlanner.mountingFace(i, d.setup.sourceToMold, r.hardware);
      final normal = F.transformVector(face,
        0,
        0,
        1);
      // Dry cross-carriers span X. Keep their supporting side walls at
      // the fill rim when source steel sits below the raised-wall lap.
      if (normal.z > 1 - 1e-8
        && face.z >= e.z + e.height + l - 1e-7 && face.z < e.z + e.height + t / 2) {
        raisedWalls = RaisedWalls.NorthSouth;
      }
      bodies.set(i.id, b);
      // The bed follows the source envelope, not proud finishing stock.
      if (o.precision.count(p -> p.insertId == i.id) != 1) throw "Missing or duplicate insert process record";
    }
    final b:MoldBox = {x: e.x, y: e.y, z: low, width: e.width, depth: e.depth, height: e.z + e.height - low};
    final result = CastingMoldSupport.seed(d,
      o,
      e,
      b,
      geometryChecks.concat(InterfaceQualification.source(d.input).concat(InsertQualifications.postCure(d.input)))
      .concat(InsertQualifications.manufacturing(d.input.inserts)).concat(ReplicationJigs.analyze(d.input,
      o.replicationJigs,
      o.precision)).concat(FoundationJointQualification.analyze(d.input,
      o.foundationJointProcesses)),
      raisedWalls);
    final panels = result.panels;
    MoldPanelReceivers.add(result);
    final ordered = CastingMoldSupport.ownershipOrder(d.input.features, strategies);
    final postObstacles = CastingMoldSupport.bedPostObstacles(d);
    // Bed and wall fixtures establish material ownership before EPS stock is
    // cut. Upward cross-carriers still wait for the shared bridge layout.
    final earlyFixtures = Map<String, Bool>();
    for (insert in d.input.inserts) {
      final face = InsertFixturePlanner.mountingFace(insert, d.setup.sourceToMold, r.hardware, result.panels.members);
      final normal = F.transformVector(face, 0, 0, 1);
      if (normal.z < -1 + 1e-8 || DatumFixtures.panelOnFace(result.panels.members, face) != null) {
        CastingMoldFormers.addFixture(result, {
          document: d,
          envelope: e,
          body: b,
          bodies: bodies,
          ordered: ordered,
          strategies: strategies,
          postObstacles: postObstacles
        }, insert);
        earlyFixtures.set(insert.id, true);
      }
    }
    final fixtureReservations = [for (volume in MoldFixtures.allVolumes(result)) for (piece in volume.pieces) piece];
    var epsBoxes:Array<MoldBox> = [];
    var insertBoxes:Array<MoldBox> = [];
    final epsRegions:Array<materia.casting.CastingRegion> = [];
    final allocatedEPSFeatures = Map<String, Bool>();
    final insertRegions = [for (insert in d.input.inserts) MoldRegions.insert(d, insert.id)];
    for (region in insertRegions) {
      final boxes = MoldRegions.boxes(region);
      if (boxes != null) insertBoxes = insertBoxes.concat(boxes);
    }
    for (network in EPSAccessNetworks.plan(d,
      strategies,
      [for (id in allocatedEPSFeatures.keys()) id],
      fixtureReservations)) {
      final core = EPSAccessNetworks.add(result, network);
      for (id in network.featureIds) allocatedEPSFeatures.set(id, true);
      epsRegions.push(MoldCores.occupied(core));
      final boxes = MoldRegions.boxes(MoldCores.occupied(core));
      if (boxes != null) epsBoxes = epsBoxes.concat(boxes);
    }
    for (f in d.input.features) {
      if (f.kind != CastingFeatureKind.InsertRecess && !allocatedEPSFeatures.exists(f.id)) {
        final s = strategies.filter(s -> s.featureId == f.id)[0];
        if (s.strategy == CoreStrategy.SacrificialEPS) {
          final cavity = MoldRegions.feature(d, f.id);
          final boxes = MoldRegions.boxes(cavity);
          final fillWithdrawal = s.withdrawal != null && s.withdrawal.z > 1 - 1e-8;
          if (boxes == null || boxes.length != 1) {
            final bounds = MoldCores.stockBounds(cavity, f.id);
            final internal = bounds.x > e.x
              && bounds.x + bounds.width < e.x + e.width && bounds.y > e.y && bounds.y + bounds.depth < e.y + e.depth;
            if (Math.abs(bounds.z + bounds.height - b.z - b.height) > 1e-7 || (!internal && !fillWithdrawal)) {
              if (s.withdrawal == null) throw "EPS core has no declared access or cast-in supports: " + f.id;
              // Exact access allocation below is shared with rigid formers;
              // it retains the full cavity, neck and registration profile.
              sideEPS.set(f.id, true);
              continue;
            }
            for (reserved in insertRegions.concat(epsRegions)) {
              if (MoldRegions.overlaps(cavity,
                reserved, 1e-7, f.id)) {
                throw "Intersecting EPS/insert cavities need an explicit allocation: " + f.id;
              }
            }
            final cores = MoldCoreLayers.build(cavity, f.id, r);
            for (core in cores) result.cores.push(core);
            result.features.push({featureId: f.id, kind: EPSFeature, memberIds: [for (core in cores) core.id]});
            epsRegions.push(cavity);
            continue;
          }
          final cb = CastingMoldSupport.featureBox(d, f);
          final fillOpen = Math.abs(cb.z + cb.height - b.z - b.height) <= 1e-7 && (fillWithdrawal
            || (cb.x > e.x && cb.x + cb.width < e.x + e.width && cb.y > e.y && cb.y + cb.depth < e.y + e.depth));
          if (!fillOpen) {
            if (s.withdrawal == null) throw "EPS core has no declared access or cast-in supports: " + f.id;
            sideEPS.set(f.id, true);
            continue;
          }
          if (exactRegions) {
            for (reserved in insertRegions.concat(epsRegions)) {
              if (MoldRegions.overlaps(cavity,
                reserved,
                1e-7,
                f.id)) {
                throw "Intersecting EPS/insert cavities need an explicit allocation: " + f.id;
              }
            }
          }
          if (BoxAlgebra.volume(BoxAlgebra.subtract([cb], insertBoxes.concat(epsBoxes)))
            < CastingMoldSupport.volume(cb) - 1e-5) {
            throw "Intersecting EPS/insert cavities need an explicit allocation";
          }
          final core = MoldCoreLayers.box(cb, f.id, r, CoreSupportKind.Bridge);
          final id = core.id;
          result.cores.push(core);
          result.features.push({featureId: f.id, kind: EPSFeature, memberIds: [id]});
          epsBoxes.push(cb);
          epsRegions.push(cavity);
        } else if (s.strategy == CoreStrategy.Unsupported) {
          result.features.push({featureId: f.id, kind: UnsupportedFeature, memberIds: []});
          CastingMoldSupport.request(result,
            "unsupported-" + f.id,
            ReleaseAlternative,
            [f.id],
            "No supported tooling route is declared for this feature. Select an available exact source-region former or supported ruled EPS, or revise the source.",
            "tooling.feature.unsupported." + f.id,
            true);
        }
      }
    }
    CoreSupports.sharedBridges(result.cavity, r, result.cores, result.supportPanels, result.hardware, raisedWalls);
    // Priority is explicit: inserts, EPS and datum supports are reserved first;
    // rigid formers then resolve by descending authored priority and sorted IDs.
    for (i in d.input.inserts) {
      if (!earlyFixtures.exists(i.id)) {
        CastingMoldFormers.addFixture(result, {
          document: d,
          envelope: e,
          body: b,
          bodies: bodies,
          ordered: ordered,
          strategies: strategies,
          postObstacles: postObstacles
        }, i);
      }
    }

    final fixtures:Array<MoldBox> = [];
    for (volume in MoldFixtures.allVolumes(result)) {
      for (p in volume.pieces) fixtures.push(p);
    }
    final occupied = insertBoxes.concat(epsBoxes).concat(fixtures);
    final previous:Array<MoldBox> = [];
    final occupiedRegions = insertRegions.concat([for (box in fixtures) MoldRegions.box(box)]).concat(epsRegions);
    if (!CastingMoldSupport.requiresRegions(d)) {
      final backing = BoxAlgebra.subtract([b], [e].concat(occupied));
      for (group in BoxAlgebra.groups(backing)) {
        final id = "bed-backing-" + result.formers.length;
        result.formers.push({
          volume: {id: id, material: FormerStock, cuts: [], regions: [], profiles: [], pieces: group},
          draftDegrees: 0,
          featureIds: [],
          withdrawal: {x: 0, y: 0, z: -1}
        });
      }
    }

    final previousRegions:Array<materia.casting.CastingRegion> = [];
    final claims:Array<{id:String, priority:Int, region:materia.casting.CastingRegion}> = [];
    function claim(id:String, priority:Int, region:materia.casting.CastingRegion):Void {
      if (exactRegions) {
        for (earlier in claims) {
          if (earlier.priority == priority && MoldRegions.overlaps(earlier.region,
            region,
            1e-7,
            id)) {
            throw "Overlapping reusable formers require distinct priorities: " + earlier.id + ", " + id;
          }
        }
      }
      claims.push({id: id, priority: priority, region: region});
    }

    for (f in ordered) {
      if (f.kind != CastingFeatureKind.InsertRecess) {
        final s = strategies.filter(s -> s.featureId == f.id)[0];
        if (s.strategy != CoreStrategy.ReusableFormer && !sideEPS.exists(f.id)) continue;
        final sourceRegion = MoldRegions.feature(d, f.id);
        final sourceBoxes = MoldRegions.boxes(sourceRegion);
        if (sourceBoxes == null || sourceBoxes.length != 1
          || (sideEPS.exists(f.id) && s.withdrawal != null && Math.abs(s.withdrawal.x) < 1 - 1e-7)) {
          final pull = s.withdrawal;
          if (pull == null || !MoldFormerAccess.supported(d,
            f, pull)) {
            throw "Non-box former needs a supported withdrawal: " + f.id;
          }
          final allocated = CastingMoldSupport.reservedDifference(sourceRegion,
            occupiedRegions.concat(previousRegions));
          final ids:Array<String> = [];
          var blank = sourceRegion;
          if (MoldRegions.volume(allocated, f.id) > 1e-7) {
            final id = materia.tooling.ToolingIds.derive("former-", f.id, "-0");
            final volume:MoldVolume = {
              id: id,
              material: FormerStock,
              pieces: [],
              profiles: [],
              cuts: [],
              regions: [allocated]
            };
            final exclusions = occupiedRegions.concat(previousRegions);
            final extension = sideEPS.exists(f.id) && pull.z < -1 + 1e-7 ? MoldFormerAccess.registeredBedAccess(result,
              f,
              volume,
              exclusions) : MoldFormerAccess.add(result,
              f,
              pull,
              volume,
              exclusions,
              sideEPS.exists(f.id));
            blank = materia.casting.CastingRegion.Union([sourceRegion].concat(extension));
            claim(f.id, s.priority, blank);
            result.formers.push({volume: volume, featureIds: [f.id], withdrawal: pull, draftDegrees: f.draft.degrees});
            if (sideEPS.exists(f.id)) epsVolumes.set(id, f.id);
            ids.push(id);
          }
          result.features.push({featureId: f.id, kind: FormerFeature, memberIds: ids});
          previousRegions.push(blank);
          continue;
        }
        final cb = CastingMoldSupport.featureBox(d, f);
        if (cb == null) throw "Missing former intersection";
        final direction = s.withdrawal;
        if (direction == null) throw "Former needs a withdrawal";
        var add = [cb];
        final profiles:Array<materia.tooling.casting.CastingMoldPlan.MoldVolumeProfile> = [];
        if (Math.abs(direction.x) > 0.9) {
          final side = direction.x > 0 ? e.x + e.width : e.x;
          final wall = panels.members.filter(m -> m.panel.id == (direction.x > 0 ? "east" : "west"))[0];
          final extended:MoldBox = direction.x > 0 ? {
            x: cb.x,
            y: cb.y,
            z: cb.z,
            width: b.x + b.width + t - cb.x,
            depth: cb.depth,
            height: cb.height
          } : {
            x: b.x - t,
            y: cb.y,
            z: cb.z,
            width: cb.x + cb.width - (b.x - t),
            depth: cb.depth,
            height: cb.height
          };
          add = [extended];
          final flange:MoldBox = {
            x: direction.x > 0 ? side + t : side - t - r.hardware.formerFlangeThickness,
            y: cb.y - r.hardware.formerFlangeMargin,
            z: cb.z - r.hardware.formerFlangeMargin,
            width: r.hardware.formerFlangeThickness,
            depth: cb.depth + 2 * r.hardware.formerFlangeMargin,
            height: cb.height + 2 * r.hardware.formerFlangeMargin
          };
          add.push(flange);
          final inverse = F.inverse(wall.pose);
          final a = F.transformPoint(inverse, side, cb.y, cb.z);
          final c = F.transformPoint(inverse,
            side,
            cb.y + cb.depth,
            cb.z + cb.height);
          final op = PanelJoints.operation(materia.tooling.ToolingIds.derive("access-", f.id),
            InsideProfile,
            PanelContours.relievedRectangle((a.x + c.x) / 2,
            (a.y + c.y) / 2,
            Math.abs(c.x - a.x),
            Math.abs(c.y - a.y),
            r.routerDiameter / 2),
            t,
            r.routerDiameter, {
              side: MachiningSide.PositiveZ,
              through: true,
              relief: r.routerDiameter
            });
          profiles.push({
            panelId: wall.panel.id,
            operationId: op.id,
            contour: op.contour,
            pose: wall.pose,
            depth: t,
            subtract: occupiedRegions.concat([for (piece in previous) MoldRegions.box(piece)])
          });
          wall.panel.operations.push(op);
          final wallIndex = panels.members.indexOf(wall);
          panels.members[wallIndex] = {
            panel: withContactOpenings(wall.panel, wall.panel.contactOpenings.concat([op.id])),
            pose: wall.pose,
            withdrawal: wall.withdrawal
          };
          result.openings.push({
            panelId: wall.panel.id,
            operationId: op.id,
            kind: ToolingOpening,
            sealingIds: [],
            protection: null,
            sealSpec: r.hardware.sealMaterial
          });
        }
        final blank = materia.casting.CastingRegion.Union([for (piece in add) MoldRegions.box(piece)]
          .concat([for (profile in profiles) MoldRegions.profile(profile)]));
        claim(f.id, s.priority, blank);
        final pieces = BoxAlgebra.subtract(add,
          occupied.concat(previous));
        var ids:Array<String> = [];
        final groups = BoxAlgebra.groups(pieces);
        if (profiles.length > 0
          && groups.length != 1) {
          throw "Access former needs an explicit split for its sealing profile: " + f.id;
        }
        for (index in 0...groups.length) {
          final remaining = exactRegions
            ? CastingMoldSupport.reservedDifference(materia.casting.CastingRegion.Union([for (piece in groups[index])
            MoldRegions.box(piece)]),
            occupiedRegions.concat(previousRegions)) : null;
          if (remaining != null && MoldRegions.volume(remaining, f.id) <= 1e-7) continue;
          final id = materia.tooling.ToolingIds.derive("former-", f.id, "-" + index);
          if (sideEPS.exists(f.id)) epsVolumes.set(id, f.id);
          ids.push(id);
          result.formers.push({
            volume: {
              id: id,
              material: FormerStock,
              cuts: [],
              regions: remaining == null ? [] : [remaining],
              profiles: profiles,
              pieces: remaining == null ? groups[index] : []
            },
            draftDegrees: f.draft.degrees,
            featureIds: [f.id],
            withdrawal: {x: direction.x, y: direction.y, z: direction.z}
          });
        }
        if (ids.length == 0) {
          // A feature wholly consumed by earlier tooling still keeps explicit ownership.
          ids = [for (former in result.formers) if (former.volume.pieces.any(p -> BoxAlgebra.intersection(p,
            cb) != null)) former.volume.id];
          // Final ownership below also includes reserved EPS, inserts and supports.
        }
        result.features.push({featureId: f.id, kind: FormerFeature, memberIds: ids});
        for (p in pieces) previous.push(p);
        previousRegions.push(blank);
        for (openIndex in 0...result.openings.length) {
          final open = result.openings[openIndex];
          if (open.operationId == materia.tooling.ToolingIds.derive("access-", f.id)) {
            final sealingIds = ids.copy();
            for (volume in MoldFixtures.allVolumes(result)) {
              if (volume.pieces.any(p -> BoxAlgebra.intersection(p,
                cb) != null)) {
                sealingIds.push(volume.id);
              }
            }
            result.openings[openIndex] = withSealingIds(open, sealingIds);
          }
        }
      }
    }
    for (memberIndex in 0...panels.members.length) {
      final m = panels.members[memberIndex];
      panels.members[memberIndex] = {panel: PanelCodec.copy(m.panel), pose: m.pose, withdrawal: m.withdrawal};
    }
    for (featureIndex in 0...result.features.length) {
      final feature = result.features[featureIndex];
      if (feature.kind == FormerFeature) {
        final source = d.input.features.filter(f -> f.id == feature.featureId)[0];
        final cavity = MoldRegions.feature(d,
          source.id);
        final memberIds:Array<String> = [];
        for (former in result.formers) {
          if (MoldRegions.overlaps(CastingMoldSupport.formerRegion(former), cavity, 1e-7,
            source.id)) {
            memberIds.push(former.volume.id);
            if (!former.featureIds.contains(source.id)) former.featureIds.push(source.id);
          }
        }
        for (core in result.cores) {
          if (MoldRegions.overlaps(core.cavity,
            cavity, 1e-7, source.id)) {
            memberIds.push(core.id);
          }
        }
        for (volume in MoldFixtures.allVolumes(result)) {
          if (volume.pieces.any(v -> MoldRegions.overlaps(MoldRegions.box(v),
            cavity,
            1e-7,
            source.id))) {
            memberIds.push(volume.id);
          }
        }
        for (insert in d.input.inserts) {
          if (MoldRegions.overlaps(MoldRegions.insert(d, insert.id),
            cavity,
            1e-7,
            source.id)) {
            memberIds.push(materia.tooling.ToolingIds.derive("insert-",
              insert.id));
          }
        }
        std.Comparison.sort(memberIds);
        var kind = feature.kind;
        if (memberIds.length == 0) {
          kind = UnsupportedFeature;
          CastingMoldSupport.request(result,
            "unallocated-" + source.id,
            ReleaseAlternative,
            [source.id],
            "Feature has no supported physical tooling owner; choose an explicit alternative.",
            "tooling.feature.unsupported." + source.id,
            true);
        }
        result.features[featureIndex] = {featureId: feature.featureId, kind: kind, memberIds: memberIds};
      }
    }
    final converted = Map<String, String>();
    for (former in result.formers) {
      // Shared cavity attribution is not construction ownership. A rigid
      // higher-priority tool may also bound a neighbouring EPS feature.
      final owner = epsVolumes.get(former.volume.id);
      if (owner == null) continue;
      final wall = result.openings.filter(open -> open.sealingIds.contains(former.volume.id));
      if (wall.length != 1) {
        throw "Side EPS needs one registered access panel: " + owner + " ("
          + wall.length + ": " + [for (opening in wall) opening.panelId + "/" + opening.operationId].join(", ") + ")";
      }
      final id = materia.tooling.ToolingIds.derive("core-", former.volume.id);
      final direction = former.withdrawal;
      // The profile frame is a neutral datum. Whole-band extrusion proofs
      // qualify its wire sections; it is not a sampled motion check.
      final normal = {x: -direction.x, y: -direction.y, z: -direction.z};
      final axis = materia.casting.CastingBounds.axis(normal);
      if (axis == null) throw "EPS access former needs an axial stock frame: " + owner;
      final rotation = if (axis == 0)(if (normal.x > 0) [0.0,
        0, 1, 1, 0, 0, 0, 1, 0] else [
          0.0,
          0,
          -1,
          -1,
          0,
          0,
          0,
          1,
          0
        ]) else if (axis == 1)(if (normal.y > 0) [
          1.0,
          0,
          0,
          0,
          0,
          1,
          0,
          -1,
          0
        ] else [
          1.0,
          0,
          0,
          0,
          0,
          -1,
          0,
          1,
          0
        ]) else if (normal.z > 0) [
          1.0,
          0,
          0,
          0,
          1,
          0,
          0,
          0,
          1
        ] else [
          1.0,
          0,
          0,
          0,
          -1,
          0,
          0,
          0,
          -1
        ];
      final stockFrame = F.fromRotationMatrix(0, 0, 0, rotation);
      final baseCore = MoldCoreLayers.registeredFlange(MoldRegions.tooling(former.volume),
        owner,
        id,
        r,
        stockFrame,
        wall[0].panelId);
      final core:materia.tooling.casting.CastingMoldPlan.CastingMoldCore = {
        id: baseCore.id,
        featureId: baseCore.featureId,
        cavity: baseCore.cavity,
        foamEnvelope: baseCore.foamEnvelope,
        layers: baseCore.layers,
        coveringThickness: baseCore.coveringThickness,
        support: withRegistrationProfiles(baseCore.support, former.volume.profiles)
      };
      result.cores.push(core);
      converted.set(former.volume.id, id);
    }
    for (featureIndex in 0...result.features.length) {
      final feature = result.features[featureIndex];
      result.features[featureIndex] = {
        featureId: feature.featureId,
        kind: sideEPS.exists(feature.featureId) ? EPSFeature : feature.kind,
        memberIds: [for (id in feature.memberIds) converted.exists(id) ? converted.get(id) : id]
      };
    }
    for (openIndex in 0...result.openings.length) {
      final open = result.openings[openIndex];
      result.openings[openIndex] = withSealingIds(open,
        [for (id in open.sealingIds) converted.exists(id) ? converted.get(id) : id]);
    }
    final updated = withFormers(result, result.formers.filter(former -> !converted.exists(former.volume.id)));
    if (CastingMoldSupport.requiresRegions(d)) {
      // Allocate source access necks before envelope fillers, so an exact
      // bed/side access is never occupied twice by backing and a core.
      final reserved = occupiedRegions.concat([for (core in updated.cores) MoldCores.occupied(core)])
        .concat([for (former in updated.formers) CastingMoldSupport.formerRegion(former)]);
      CastingMoldFormers.addEnvelopeFormers(updated,
        CastingMoldSupport.reservedDifference(MoldRegions.box(b), [MoldRegions.envelope(d)].concat(reserved)));
    }
    CastingMoldFormers.splitBoardContacts(updated);
    return CastingMoldFormers.finish(withCoreUnits(updated,
      CastingMoldSupport.coreUnits(d.input, updated.cores, updated.features)),
      strategies);
  }

  static function withContactOpenings(panel:materia.tooling.panel.PanelPlan,
      contactOpenings:Array<String>):materia.tooling.panel.PanelPlan return {
        id: panel.id,
        revision: panel.revision,
        stock: panel.stock,
        operations: panel.operations,
        minimumLigament: panel.minimumLigament,
        contactFace: panel.contactFace,
        contactOpenings: contactOpenings,
        labelSide: panel.labelSide,
        labelX: panel.labelX,
        labelY: panel.labelY
      };

  static function withSealingIds(open:materia.tooling.casting.CastingMoldPlan.MoldOpening,
      sealingIds:Array<String>):materia.tooling.casting.CastingMoldPlan.MoldOpening return {
        panelId: open.panelId,
        operationId: open.operationId,
        kind: open.kind,
        sealingIds: sealingIds,
        sealSpec: open.sealSpec,
        protection: open.protection
      };

  static function withRegistrationProfiles(support:materia.tooling.casting.CoreSupport,
      registrationProfiles:Array<materia.tooling.casting.CastingMoldPlan.MoldVolumeProfile>):materia.tooling
    .casting.CoreSupport return {
      kind: support.kind,
      assemblyByLayer: support.assemblyByLayer,
      breakoutAfterLift: support.breakoutAfterLift,
      adhesiveSpec: support.adhesiveSpec,
      adhesiveThickness: support.adhesiveThickness,
      fitClearance: support.fitClearance,
      embedDepth: support.embedDepth,
      bondAreaMm2: support.bondAreaMm2,
      bridgeBondAreaMm2: support.bridgeBondAreaMm2,
      clampBearingAreaMm2: support.clampBearingAreaMm2,
      socketOperationId: support.socketOperationId,
      registrationProfiles: registrationProfiles,
      foot: support.foot,
      panelIds: support.panelIds,
      bondedPanelIds: support.bondedPanelIds,
      hardware: support.hardware,
      padClosure: support.padClosure
    };

  static function withFormers(plan:CastingMoldPlan,
      formers:Array<materia.tooling.casting.CastingMoldPlan.MoldFormer>):CastingMoldPlan return {
        construction: plan.construction,
        id: plan.id,
        document: plan.document,
        sourceFingerprint: plan.sourceFingerprint,
        options: plan.options,
        handling: plan.handling,
        envelope: plan.envelope,
        cavity: plan.cavity,
        panels: plan.panels,
        supportPanels: plan.supportPanels,
        cores: plan.cores,
        coreUnits: plan.coreUnits,
        formers: formers,
        seals: plan.seals,
        fixtures: plan.fixtures,
        features: plan.features,
        openings: plan.openings,
        hardware: plan.hardware,
        changeRequests: plan.changeRequests,
        validation: plan.validation,
        fabrication: plan.fabrication
      };

  static function withCoreUnits(plan:CastingMoldPlan,
      coreUnits:Array<materia.tooling.casting.CastingMoldPlan.CastingCoreUnit>):CastingMoldPlan return {
        construction: plan.construction,
        id: plan.id,
        document: plan.document,
        sourceFingerprint: plan.sourceFingerprint,
        options: plan.options,
        handling: plan.handling,
        envelope: plan.envelope,
        cavity: plan.cavity,
        panels: plan.panels,
        supportPanels: plan.supportPanels,
        cores: plan.cores,
        coreUnits: coreUnits,
        formers: plan.formers,
        seals: plan.seals,
        fixtures: plan.fixtures,
        features: plan.features,
        openings: plan.openings,
        hardware: plan.hardware,
        changeRequests: plan.changeRequests,
        validation: plan.validation,
        fabrication: plan.fabrication
      };
}
