package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.tooling.ToolingIds;
import materia.tooling.casting.InsertFixturePlanner.InsertPlatePlan;

typedef InsertFixtureReview = {
  var removal:SweptRemoval.RemovalReport;
  var releaseBeforeTranslation:Array<String>;
  var directions:Array<{id:String, x:Float, y:Float, z:Float}>;
}

/** Shared CAD realization of a source-hole carrier: all steel comes from the source input. */
class InsertFixtureCad {
  static function add(assembly:MachineAssembly,
      root:String, id:String, part:MachineComponent, pose:AssemblyFrame):Void {
    final rootPose = assembly.solvedPoses().get(root);
    if (rootPose == null) throw 'Missing solved pose for "$root"';
    assembly.addComponent(id, part, pose);
    assembly.addMemberConnector(root, ToolingIds.derive("", id, "-seat"), F.compose(F.inverse(rootPose), pose));
    assembly.addMemberConnector(id, "fixture-seat", F.identity());
    assembly.addMate(ToolingIds.derive("", id, "-position"),
      "fixed",
      root,
      ToolingIds.derive("", id, "-seat"),
      id,
      "fixture-seat");
  }

  /** Exact removal graph after the explicitly required unscrewing operations.
   * Insert/casting solids are stationary obstacles; only tooling is swept.
   */
  public static function check(plan:InsertPlatePlan):InsertFixtureReview return checkAssembly(plan,
    assembly(plan, true),
    []);

  public static function checkAssembly(plan:InsertPlatePlan,
      assembly:MachineAssembly,
      additional:Array<{id:String, direction:materia.cad.modeling.Vector}>):InsertFixtureReview {
    materia.tooling.casting.InsertFixturePlanner.validatePlate(plan);
    final poses = assembly.solvedPoses();
    final fixedIds = [for (insert in plan.document.input.inserts) ToolingIds.derive("insert-", insert.id)];
    fixedIds.push("cured-casting");
    final directions = Map<String, materia.cad.modeling.Vector>(), release:Array<String> = [];
    final threadMates = Map<String, String>();
    for (site in plan.sites) {
      threadMates.set(site.id, ToolingIds.derive("insert-", site.insertId));
      if (site.plug != null) {
        threadMates.set(ToolingIds.derive("", site.id, "-far-end"),
          ToolingIds.derive("insert-", site.insertId));
      }
    }
    for (mask in plan.masks) {
      final insert = plan.document.input.inserts.filter(row -> row.id == mask.insertId)[0];
      final hole = insert.holes.filter(row -> row.id == mask.protection.sourceHoleId)[0];
      if (hole.thread != null) {
        threadMates.set(mask.protection.hardwareId, ToolingIds.derive("insert-", insert.id));
        if (mask.protection.farEndId != null) {
          threadMates.set(mask.protection.farEndId,
            ToolingIds.derive("insert-", insert.id));
        }
      }
    }
    for (member in plan.assembly.members) {
      directions.set(member.panel.id,
        materia.cad.modeling.Vector(member.withdrawal.x, member.withdrawal.y, member.withdrawal.z));
    }
    for (i in 0...2) directions.set("fixture-locator-" + i, materia.cad.modeling.Vector(0, 0, -1));
    for (i in 0...plan.clampPoints.length) {
      final id = "fixture-clamp-" + i;
      release.push(id);
      release.push(id + "-nut");
      directions.set(id, materia.cad.modeling.Vector(0, 0, 1));
      directions.set(id + "-top-washer", materia.cad.modeling.Vector(0, 0, 1));
      directions.set(id + "-bottom-washer", materia.cad.modeling.Vector(0, 0, -1));
      directions.set(id + "-nut", materia.cad.modeling.Vector(0, 0, -1));
    }
    for (site in plan.sites) {
      final axis = F.transformVector(site.entry, 0, 0, -1);
      final direction = materia.cad.modeling.Vector(axis.x, axis.y, axis.z);
      directions.set(site.id, direction);
      directions.set(ToolingIds.derive("", site.id, "-washer"), direction);
      release.push(site.id);
      if (site.plug != null) {
        final id = ToolingIds.derive("", site.id, "-far-end");
        directions.set(id, direction.scale(-1));
        release.push(id);
      }
    }
    for (mask in plan.masks) {
      final axis = mask.protection.withdrawal;
      final direction = materia.cad.modeling.Vector(axis.x, axis.y, axis.z);
      directions.set(mask.protection.hardwareId, direction);
      release.push(mask.protection.hardwareId);
      final farEndId = mask.protection.farEndId;
      if (farEndId != null) {
        directions.set(farEndId, direction.scale(-1));
        release.push(farEndId);
      }
    }
    for (row in additional) {
      if (directions.exists(row.id)
        || fixedIds.contains(row.id)) {
        throw "Duplicate fixture removal direction: " + row.id;
      }
      directions.set(row.id, row.direction);
    }
    final cache = materia.machine.assembly.PosedParts(), owned:Array<materia.cad.modeling.Part> = [];
    final moving:Array<SweptRemoval.RemovalMember> = [], fixed:Array<{id:String, part:materia.cad.modeling.Part}> = [];
    var report:SweptRemoval.RemovalReport;
    {
      defer {
        for (part in owned) part.close();
        cache.close();
      }
      var min = materia.cad.modeling.Vector(Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY),
        max = materia.cad.modeling.Vector(Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY);
      for (row in assembly.components()) {
        final rowPose = poses.get(row.id);
        if (rowPose == null) throw 'Missing solved pose for "${row.id}"';
        final part = cache.posed(row.component, rowPose);
        owned.push(part);
        // Derived removal volumes carry geometry, not threaded-face manufacturing annotations.
        // This is an owned posed copy; source shapes and their attributes are unchanged.
        part.shape.setThreadedFaces([]);
        final bounds = part.shape.bounds(),
          lo = materia.cad.modeling.Vector.fromNative(bounds.get_min()),
          hi = materia.cad.modeling.Vector.fromNative(bounds.get_max());
        min = materia.cad.modeling.Vector(Math.min(min.x, lo.x), Math.min(min.y, lo.y), Math.min(min.z, lo.z));
        max = materia.cad.modeling.Vector(Math.max(max.x, hi.x), Math.max(max.y, hi.y), Math.max(max.z, hi.z));
        final direction = directions.get(row.id);
        if (direction == null) {
          if (!fixedIds.contains(row.id)) throw "Unknown fixture removal member: " + row.id;
          fixed.push({id: row.id, part: part});
        } else {
          moving.push({id: row.id, part: part, direction: direction});
        }
      }
      report = SweptRemoval.analyze(moving);
      final travel = max.subtract(min).length() + 1;
      for (member in moving) {
        final swept = SweptRemoval.sweep(member.part, member.direction.scale(travel));
        defer swept.close();
        for (obstacle in fixed) {
          // Thread engagement is released by the declared unscrewing operation.
          // Its source thread/coaxial entry and depth budget were validated above;
          // the tap-drill B-rep is not a helical thread-clearance model.
          if (threadMates.get(member.id) != obstacle.id && SweptRemoval.intersectionVolume(swept,
            obstacle.part) > report.contactVolumeToleranceMm3) {
            throw "Fixture tooling trapped by stationary source: "
              + member.id + " / " + obstacle.id;
          }
        }
      }
      report = {
        blocking: report.blocking,
        removalOrder: report.removalOrder,
        assemblyOrder: report.assemblyOrder,
        travelMm: Math.max(report.travelMm, travel),
        contactVolumeToleranceMm3: report.contactVolumeToleranceMm3
      };
    }
    std.Comparison.sort(release);
    final ids = [for (id in directions.keys()) id];
    std.Comparison.sort(ids);
    return {removal: report, releaseBeforeTranslation: release, directions: [for (id in ids) {
      final direction = directions.get(id);
      if (direction == null) throw "Missing fixture withdrawal direction";
      {
        id: id, x: direction.x, y: direction.y, z: direction.z
      };
    }]};
  }

  /** Explicit fastener release precedes the translation checks; the insert stays in the casting. */
  public static function assembly(plan:InsertPlatePlan, cured:Bool = false):MachineAssembly {
    materia.tooling.casting.InsertFixturePlanner.validatePlate(plan);
    final assembly = PanelKit.assembly(plan.assembly);
    final lower = plan.assembly.members[0];
    final root = lower.panel.id;
    final hardware = plan.document.recipe.hardware;
    final thickness = plan.document.recipe.panel.measuredThickness;
    var pinIndex = 0;
    assembly.group("Locators");
    for (at in [plan.primary, plan.secondary]) {
      final pin = ToolingPin(ComponentValues().setNumber("diameter",
        hardware.fixturePinDiameter).setNumber("length",
        2 * thickness + hardware.fixturePinEmbed));
      add(assembly, root, "fixture-locator-" + pinIndex++, pin, F.compose(lower.pose, F.translation(at.x, at.y, 0)));
    }
    assembly.group("Clamps");
    for (i in 0...plan.clampPoints.length) {
      final at = plan.clampPoints[i];
      ToolingHardwareCad.throughBolt(assembly,
        "fixture-clamp-" + i,
        hardware.supportScrewDiameter,
        2 * thickness,
        F.compose(lower.pose, F.translation(at.x, at.y, 2 * thickness)));
    }
    assembly.group("Inserts");
    for (insert in plan.document.input.inserts) {
      final pose = F.compose(plan.document.setup.sourceToMold, insert.pose);
      add(assembly, root, ToolingIds.derive("insert-", insert.id), ToolingInsertCad.component(insert), pose);
    }
    assembly.group("Insert fastening");
    for (site in plan.sites) {
      final washer = materia.machine.standard.FlatWasher.metric(site.thread.designation);
      if (Math.abs(washer.thickness - site.washerThickness)
        > 1e-7) {
        throw "Fixture washer differs from selected source-thread hardware";
      }
      final stock = plan.options.screwStock.filter(choice -> materia.tooling.ToolingCodec.canonical(choice.thread)
        == materia.tooling.ToolingCodec.canonical(site.thread))[0];
      final nominal = materia.machine.standard.SocketHeadCapScrew.catalog().get(site.thread.designation);
      if (Math.abs(Math.min(site.screwLength, stock.threadedLength) - Math.min(site.screwLength, nominal.threadLength))
        > 1e-7) {
        throw "Fixture screw threaded span differs from selected source hardware: " + site.id;
      }
      final head = F.compose(site.entry, F.fromRotationMatrix(0, 0, -thickness, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
      final source = plan.document.input.inserts.filter(row -> row.id == site.insertId)[0];
      final hole = materia.tooling.casting.InsertFixturePlanner.holes(source).filter(row -> row.id
        == site.sourceHoleId)[0];
      ToolingHardwareCad.fixtureScrew(assembly,
        site.id,
        hole,
        site.screwLength - site.washerThickness,
        head,
        site.entry);
      if (site.plug != null) {
        final plug = site.plug;
        add(assembly,
          root,
          ToolingIds.derive("", site.id, "-far-end"),
          materia.machine.standard.SocketSetScrew
          .forThread(materia.machine.structural.InsertHoles.threadSpec(site.thread).mating(),
          plug.length),
          F.compose(F.compose(site.entry, F.translation(0, 0, hole.depth - plug.length)),
          materia.machine.standard.SocketSetScrew.boreSeat()));
      }
    }
    assembly.group("Bore masks");
    for (mask in plan.masks) {
      final insert = plan.document.input.inserts.filter(row -> row.id == mask.insertId)[0];
      final hole = insert.holes.filter(row -> row.id == mask.protection.sourceHoleId)[0];
      final entry = F.compose(plan.document.setup.sourceToMold, F.compose(insert.pose, hole.frame));
      final near = ToolingPin.boreMask(hole, mask.protection.plugLength);
      add(assembly, root, mask.protection.hardwareId, near, F.compose(entry, ToolingPin.boreSeat(near)));
      final farEndId = mask.protection.farEndId;
      if (farEndId != null) {
        final plugLength = mask.protection.plugLength
          ?? throw "A far-end bore mask needs a plug length: " + farEndId;
        final far = ToolingPin.boreMask(hole, plugLength);
        add(assembly,
          root,
          farEndId,
          far,
          F.compose(F.compose(entry, F.translation(0, 0, hole.depth - plugLength)),
          ToolingPin.boreSeat(far)));
      }
    }
    assembly.group("Casting");
    if (cured) {
      add(assembly,
        root,
        "cured-casting",
        ToolingSourceCasting.fromInput(plan.document.input),
        plan.document.setup.sourceToMold);
    }
    // Standard hardware helpers place world occurrences; bind them in the same reference frame.
    final poses = assembly.solvedPoses();
    final rootPose = poses.get(root);
    if (rootPose == null) throw 'Missing solved pose for "$root"';
    for (row in assembly.components()) {
      if (!row.id.startsWith("fixture-clamp-")
        && !plan.sites.any(site -> row.id == site.id || row.id == ToolingIds.derive("",
        site.id,
        "-washer"))) {
        continue;
      }
      final rowPose = poses.get(row.id);
      if (rowPose == null) throw 'Missing solved pose for "${row.id}"';
      assembly.addMemberConnector(root,
        ToolingIds.derive("", row.id, "-seat"),
        F.compose(F.inverse(rootPose), rowPose));
      assembly.addMemberConnector(row.id, "fixture-seat", F.identity());
      assembly.addMate(ToolingIds.derive("", row.id, "-position"),
        "fixed",
        root,
        ToolingIds.derive("", row.id, "-seat"),
        row.id,
        "fixture-seat");
    }
    return assembly;
  }
}
