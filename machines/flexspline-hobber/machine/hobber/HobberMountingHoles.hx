package hobber;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertManufacturing.InsertHoleRoute;
import materia.machine.structural.CastInsert;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.InsertMountPattern;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;

/** Purchased-part connectors own mounting-hole positions. A separate source
 * fixture thread lies between those stations, preserving the undecided service
 * drilling route until the accuracy allocation is supplied. */
class HobberMountingHoles {
  public static function derive(skeleton:HobberSkeleton, kind:String,
      rows:Array<CastInsertPlacement>):Array<CastInsertPlacement> {
    final result = rows.copy();
    for (placed in skeleton.rails(kind, rows)) {
      final indices = [for (index in 0...result.length) if (result[index].id == placed.insertId) index];
      if (indices.length != 1) throw "Placed bought part needs one source seat: " + placed.insertId;
      final index = indices[0];
      final row = result[index];
      final clearance = placed.rail.mountingHole();
      final toInsert = F.compose(F.inverse(F.compose(skeleton.foundationDatum(kind), row.pose)), placed.pose);
      final part = InsertMountPattern.derive(row.part,
        {
          component: placed.rail,
          path: "hobber-" + kind + "/" + placed.memberId,
          fingerprint: skeleton.railFingerprint(placed),
          placement: toInsert,
          connectors: [for (connector in placed.rail.mountingConnectors()) connector.name]
        },
        {
          thread: placed.rail.mountingThread(),
          clearanceDiameter: clearance?.diameter,
          clearanceReference: clearance?.reference,
          permitted: [BeforeCasting, TransferAfterCasting],
          allocation: {
            placementOffsetMm: Unresolved("RM0 insert placement offset"),
            placementAngleRad: Unresolved("RM0 insert angular placement"),
            assemblyAdjustmentMm: Unresolved("RM0 assembly lateral adjustment"),
            cureBowMm: Unresolved("RM0 cure bow"),
            machiningErrorMm: Unresolved("RM0 drill and guide accuracy"),
            pitchAccumulationMm: Unresolved("RM0 mounting pitch accumulation"),
            requiredMarginMm: Unresolved("RM0 required clearance margin")
          }
        });
      result[index] = {
        id: row.id,
        purpose: row.purpose,
        pose: row.pose,
        openings: row.openings,
        part: addFixture(skeleton, row.id, part)
      };
    }
    if (kind == "column") {
      for (placed in skeleton.rails(kind, rows)) {
        for (index in 0...result.length) {
          if (result[index].id == placed.insertId) {
            final row = result[index];
            result[index] = {
              id: row.id,
              purpose: row.purpose,
              pose: row.pose,
              openings: row.openings,
              part: addBellowsHoles(skeleton, row, placed.contact.y < 0 ? -1 : 1)
            };
          }
        }
      }
    }
    // The drive pad bar's screws: the pad declares its pattern (`HobberPadBolts`), the cast insert under it is tapped to suit.
    for (index in 0...result.length) {
      if (result[index].id == "driveSeat") {
        final row = result[index];
        result[index] = {
          id: row.id,
          purpose: row.purpose,
          pose: row.pose,
          openings: row.openings,
          part: addPadHoles(skeleton, kind, row)
        };
      }
    }
    if (kind == "column") {
      for (pad in skeleton.columnSolePads()) {
        for (index in 0...result.length) {
          if (result[index].id == pad.id) {
            final row = result[index];
            result[index] = {
              id: row.id,
              purpose: row.purpose,
              pose: row.pose,
              openings: row.openings,
              part: addSoleHoles(skeleton, row, pad)
            };
          }
        }
      }
    }
    return result;
  }

  /** The made upper bracket owns its source drilling pattern. Transfer after
   * indicating it on the existing rail insert; no independent hole list. */
  static function addBellowsHoles(skeleton:HobberSkeleton, row:CastInsertPlacement, side:Int):CastInsert {
    final mount = skeleton.zBellowsFixedUpperMount();
    final face = mount.fasteningFaces().filter(f -> f.id == "column")[0];
    final toInsert = F.compose(F.inverse(F.compose(skeleton.foundationDatum("column"), row.pose)),
      F.compose(skeleton.zBellowsPose(side, true, true), face.frame));
    final part = row.part;
    final spec = part.insertSpec();
    final thickness = part.boxDimensions(row.id).height;
    final size = switch face.role {
      case Clamped(thread, _, _, _): if (thread == null) throw "Bellows bracket needs its selected thread";
        thread;
      case _: throw "Bellows source must follow a clamped face";
    };
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads
      .coarse(threadNominalMm(size))
      .mating());
    var n = 0;
    final holes = face.holes;
    if (holes == null) throw "Bellows bracket face has no holes";
    for (point in holes) {
      final h = InsertHoles.records(InsertHoles.tappedBlind(choice, thickness))[0];
      final holeId = "bellowsUpper" + (++n);
      final frame = F.compose(F.compose(toInsert, F.translation(point.x, point.y, 0)),
        F.fromRotationMatrix(0, 0, 0, [
          1.0,
          0,
          0,
          0,
          -1,
          0,
          0,
          0,
          -1
        ]));
      spec.holes.push({
        id: holeId,
        frame: frame,
        diameter: h.diameter,
        depth: h.depth,
        extent: h.extent,
        thread: h.thread,
        tapDrill: h.tapDrill,
        threadDepth: h.threadDepth,
        clearanceDiameter: h.clearanceDiameter,
        counterbore: h.counterbore,
        relief: h.relief,
        limits: h.limits
      });
      switch spec.origin {
        case Fabricated(m): m.holeRoutes.push({holeId: holeId, route: TransferAfterCasting});
        case _: throw "Bellows bracket needs a made insert";
      }
    }
    return CastInsert(part.values().copy().setToken("holes",
      InsertHoles.fromNeutral(spec.holes)).setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(spec.origin))));
  }

  /** Reserve the sole joint's transferred service threads before choosing
   * cast anchors. The clamped face owns the pattern; no second hole list. */
  static function addSoleHoles(skeleton:HobberSkeleton, row:CastInsertPlacement,
      pad:HobberSkeleton.ColumnSolePad):CastInsert {
    final face = HobberXCarriage.columnSoleFace(skeleton, pad);
    final size = switch face.role {
      case Clamped(thread, _, _, _): if (thread == null) throw "Sole joint needs a selected thread";
        thread;
      case _: throw "Sole source needs its clamped joint face";
    };
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads
      .coarse(threadNominalMm(size))
      .mating());
    final part = row.part;
    final spec = part.insertSpec();
    final thickness = part.boxDimensions(row.id).height;
    final toInsert = F.compose(F.inverse(F.compose(skeleton.foundationDatum("column"), row.pose)), face.frame);
    var n = 0;
    final holes = face.holes;
    if (holes == null) throw "Sole joint face has no holes";
    for (point in holes) {
      final q = F.transformPoint(toInsert, point.x, point.y, 0);
      if (Math.abs(q.z - thickness) > 1e-6) throw "Sole joint source drilling misses insert top: " + row.id;
      final h = InsertHoles.records(InsertHoles.tappedBlind(choice, thickness))[0];
      final holeId = "soleJoint" + (++n);
      spec.holes.push({
        id: holeId,
        frame: AssemblyFrame(q.x, q.y, h.frame.z, h.frame.qx, h.frame.qy, h.frame.qz, h.frame.qw),
        diameter: h.diameter,
        depth: h.depth,
        extent: h.extent,
        thread: h.thread,
        tapDrill: h.tapDrill,
        threadDepth: h.threadDepth,
        clearanceDiameter: h.clearanceDiameter,
        counterbore: h.counterbore,
        relief: h.relief,
        limits: h.limits
      });
      switch spec.origin {
        case Fabricated(manufacturing): manufacturing.holeRoutes.push({
          holeId: holeId,
          route: TransferAfterCasting
        });
        case Catalogue(_): throw "Sole source must be a made insert";
      }
    }
    return CastInsert(part.values().copy().setToken("holes", InsertHoles.fromNeutral(spec.holes))
      .setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(spec.origin))));
  }

  /** Source threads follow each short bar's clamped joint, not a second list.
   * Guard feet have their own threads in the insert, off both ground bars. */
  static function addPadHoles(skeleton:HobberSkeleton, kind:String, row:CastInsertPlacement):CastInsert {
    final d = kind == "bed" ? HobberDrives.x(skeleton) : HobberDrives.z(skeleton);
    final part = row.part;
    final spec = part.insertSpec();
    final inverse = F.inverse(F.compose(skeleton.foundationDatum(kind), row.pose));
    final thickness = part.boxDimensions(row.id).height;
    for (support in ["fixed", "floating"]) {
      final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads
        .coarse(threadNominalMm(HobberPadBolts.thread(d, support))).mating());
      var n = 0;
      for (point in HobberPadBolts.points(d, support)) {
        final q = F.transformPoint(inverse, point.x, point.y, point.z);
        if (Math.abs(q.z - thickness) > 1e-6) throw "Ground bar misses insert plane";
        final h = InsertHoles.records(InsertHoles.tappedBlind(choice, thickness))[0];
        final holeId = support + "Bar" + (++n);
        spec.holes.push({
          id: holeId,
          frame: AssemblyFrame(q.x, q.y, h.frame.z, h.frame.qx, h.frame.qy, h.frame.qz, h.frame.qw),
          diameter: h.diameter,
          depth: h.depth,
          extent: h.extent,
          thread: h.thread,
          tapDrill: h.tapDrill,
          threadDepth: h.threadDepth,
          clearanceDiameter: h.clearanceDiameter,
          counterbore: h.counterbore,
          relief: h.relief,
          limits: h.limits
        });
        switch spec.origin {
          case Fabricated(m): m.holeRoutes.push({holeId: holeId, route: BeforeCasting});
          case _: throw "Ground bar needs made insert";
        }
      }
    }
    if (kind == "bed") {
      for (face in HobberChipCover.insertReceivers(skeleton)) {
        final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(3).mating());
        final q = F.transformPoint(F.compose(inverse, face.frame), 0, 0, 0);
        final h = InsertHoles.records(InsertHoles.tappedBlind(choice, thickness))[0];
        spec.holes.push({
          id: face.id,
          frame: AssemblyFrame(q.x, q.y, h.frame.z, h.frame.qx, h.frame.qy, h.frame.qz, h.frame.qw),
          diameter: h.diameter,
          depth: h.depth,
          extent: h.extent,
          thread: h.thread,
          tapDrill: h.tapDrill,
          threadDepth: h.threadDepth,
          clearanceDiameter: h.clearanceDiameter,
          counterbore: h.counterbore,
          relief: h.relief,
          limits: h.limits
        });
        switch spec.origin {
          case Fabricated(m): m.holeRoutes.push({holeId: face.id, route: BeforeCasting});
          case _: throw "Guard needs made insert";
        }
      }
    }
    return CastInsert(part.values().copy().setToken("holes", InsertHoles.fromNeutral(spec.holes))
      .setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(spec.origin))));
  }

  static function addFixture(skeleton:HobberSkeleton, id:String, part:CastInsert):CastInsert {
    final spec = part.insertSpec();
    final stations = [for (hole in spec.holes) hole.frame.y];
    std.Comparison.sort(stations);
    final gaps:Array<Float> = [];
    for (index in 1...stations.length) {
      if (stations[index] - stations[index - 1]
        > 1e-7) {
        gaps.push((stations[index] + stations[index - 1]) / 2);
      }
    }
    gaps.sort((a, b) -> {
      final distance = std.Comparison.compare(Math.abs(a), Math.abs(b));
      return distance == 0 ? std.Comparison.compare(a, b) : distance;
    });
    if (gaps.length == 0) throw "No inter-station land for the declared fixture thread: " + id;
    final thickness = part.boxDimensions(id).height;
    final h = InsertHoles.records(skeleton.fixtureHoles(thickness))[0];
    spec.holes.push({
      id: h.id,
      frame: AssemblyFrame(h.frame.x, gaps[0], h.frame.z, h.frame.qx, h.frame.qy, h.frame.qz, h.frame.qw),
      diameter: h.diameter,
      depth: h.depth,
      extent: h.extent,
      thread: h.thread,
      tapDrill: h.tapDrill,
      threadDepth: h.threadDepth,
      clearanceDiameter: h.clearanceDiameter,
      counterbore: h.counterbore,
      relief: h.relief,
      limits: h.limits
    });
    switch spec.origin {
      case Fabricated(manufacturing):
        manufacturing.holeRoutes.push({holeId: h.id, route: BeforeCasting});
      case Catalogue(_):
        throw "A catalogue insert cannot acquire a fabricated fixture thread: " + id;
    }
    return CastInsert(part.values().copy().setToken("holes",
      InsertHoles.fromNeutral(spec.holes)).setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(spec.origin))));
  }

  static function threadNominalMm(size:String):Float {
    final rest = size == "" ? "" : size.slice(size.indexAfter(size.startIndex()));
    return Float.parse(rest.trim()).unwrapOr(Float.NaN);
  }
}
