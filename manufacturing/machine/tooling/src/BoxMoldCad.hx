package materia.machine.tooling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.tooling.casting.CastingMoldPlan.MoldOpenings;
import materia.tooling.casting.MoldCores;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentValues;
import materia.machine.component.PartRecordings;
import materia.machine.structural.CastInsert;
import materia.machine.tooling.SweptRemoval.RemovalMember;
import materia.machine.tooling.SweptRemoval.RemovalReport;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.casting.CoreSupport.SupportHardwareKind;

typedef BoxMoldReview = {
  var assembly:RemovalReport;
  var assemblyPlan:materia.tooling.casting.MoldAssemblyPlanner.MoldAssemblyPlan;
  var demolding:RemovalReport;
  var demoldingMotions:Array<{id:String, x:Float, y:Float, z:Float}>;
  var symmetricDifferenceMm3:Float;
  var validation:Array<materia.tooling.ToolingValidation>;
  var fabrication:materia.tooling.ToolingValidation.FabricationReadiness;
  var rigidGroups:Array<{id:String, members:Array<String>}>;
  var assemblyGroups:Array<{id:String, members:Array<String>}>;
}

private typedef BoxMoldAnalysis = {
  var review:BoxMoldReview;
  var sourceVolumeMm3:Float;
  var reconstructedVolumeMm3:Float;
  var assemblyMotions:Array<{id:String, x:Float, y:Float, z:Float}>;
}

/** CAD realization consumes the neutral plan. Loose screws/clamps are released first;
 * adhesive joints are released explicitly. Cores and supports participate in the
 * appropriate bed/fill withdrawal graph; EPS breakup remains a manual operation.
 */
class BoxMoldCad {
  static function placedBox(b:MoldBox):Part {
    return ToolingBlock.placedBox(b);
  }

  static function recordBox(b:DocumentBuilder, box:MoldBox):Feature {
    return b.boxBetween(box.x, box.x + box.width, box.y, box.y + box.depth, box.z, box.z + box.height);
  }

  public static function reconstructed(p:CastingMoldPlan):Part {
    return PartRecordings.evaluate(b -> {
      final tools:Array<Feature> = [];
      for (c in p.cores) tools.push(recordBox(b, MoldCores.singleBox(c.cavity, c.id)));
      for (f in p.fixtures) tools.push(recordBox(b, CastingMoldPlanner.insertBox(p.document, f.insertId)));
      final body = recordBox(b, p.cavity);
      return tools.length == 0 ? body : b.cutAll(body, tools);
    });
  }

  public static function source(p:CastingMoldPlan):Part {
    return PartRecordings.evaluate(b -> {
      final envelope:Array<Feature> = [for (e in p.document.input.envelope)
        b.placeFrame(b.extrude(b.polygon([for (v in e.profile) Vector(v.x, v.y)]), e.height),
        F.compose(p.document.setup.sourceToMold, e.pose))];
      final body = b.unionAll(envelope);
      final cuts:Array<Feature> = [];
      for (c in materia.casting.CastingCavities.derive(p.document.input.envelope,
        p.document.input.features)) {
        for (piece in materia.casting.CastingCavities.prisms(c)) {
          cuts.push(b.placeFrame(b.extrude(b.polygon([for (v in piece.profile) Vector(v.x, v.y)]), piece.height),
            F.compose(p.document.setup.sourceToMold, piece.pose)));
        }
      }
      return cuts.length == 0 ? body : b.cutAll(body, cuts);
    });
  }

  static function insert(p:CastingMoldPlan):CastInsert return ToolingInsertCad.component(p.document.input.inserts[0]);

  public static function presentation(p:CastingMoldPlan,
      definition:materia.assembly.AssemblyDefinition):materia.presentation.AssemblyPresentation {
    final b = p.cavity;
    final offsets = Map<String, AssemblyVector>();
    for (m in p.panels.members) {
      offsets.set(m.panel.id, switch m.panel.id {
        case "bed":
          AssemblyVector(0.0, 0.0, -b.height * 0.6);
        case "south":
          AssemblyVector(0.0, -b.depth * 0.9, 0.0);
        case "north":
          AssemblyVector(0.0, b.depth * 0.9, 0.0);
        case "east":
          AssemblyVector(b.width * 0.9, 0.0, 0.0);
        case "west":
          AssemblyVector(-b.width * 0.9, 0.0, 0.0);
        case _:
          throw "Unknown box template panel";
      });
    }
    for (i in 0...p.supportPanels.length) {
      offsets.set(p.supportPanels[i].panel.id,
        AssemblyVector(0, 0, (i + 1) * b.height * 0.5));
    }
    for (c in p.cores) {
      offsets.set(c.id, AssemblyVector(0, 0, b.height * 1.3));
      if (c.support.foot != null) {
        offsets.set(materia.tooling.ToolingIds.derive("", c.id, "-foot"),
          AssemblyVector(0, 0, -b.height));
      }
    }
    offsets.set(p.document.input.inserts[0].id, AssemblyVector(b.width * 1.4, -b.depth * 1.4, 0));
    return ToolingExplode.presentation(definition, "box-mold", offsets);
  }

  public static function assembly(p:CastingMoldPlan):MachineAssembly {
    CastingMoldPlanner.validate(p);
    final b = p.cavity;
    final a = PanelKit.assembly(p.panels, "coated particleboard");
    for (index in 0...p.supportPanels.length) {
      final m = p.supportPanels[index];
      final pose = F.compose(F.identity(), m.pose);
      a.addComponent(m.panel.id, ToolingPanel.fromPlan(m.panel), pose);
    }
    for (c in p.cores) {
      final pose = F.compose(F.identity(), c.layers[0].stockToMold);
      final foot = c.support.foot;
      if (foot != null) {
        final fp = F.compose(F.identity(), foot.cutting.stockToMold);
        final id = materia.tooling.ToolingIds.derive("", c.id, "-foot");
        a.addComponent(id, ToolingVolume.fromCoreCutting(id, foot.cutting), fp);
      }
      for (h in c.support.hardware) {
        if (h.kind == SupportHardwareKind.LocatingPin) {
          a.addComponent(h.id,
            ToolingPin(ComponentValues().setNumber("diameter", h.diameter).setNumber("length", h.length)),
            h.pose);
        } else {
          ToolingHardwareCad.throughBolt(a, h.id, h.diameter, h.length, h.pose);
        }
      }
      a.addComponent(c.id, ToolingVolume.fromCoreCutting(c.id, c.layers[0]), pose);
    }
    final i = p.document.input.inserts[0];
    final pose = F.compose(p.document.setup.sourceToMold, i.pose);
    a.addComponent(i.id, insert(p), pose);
    final fixture = p.fixtures[0];
    final t = p.document.recipe.panel.measuredThickness;
    for (fixing in fixture.fixings) {
      final hole = materia.tooling.casting.InsertFixturePlanner.holes(i).filter(h -> h.id == fixing.sourceHoleId)[0];
      final thread = hole.thread ?? throw "Fixture fixing needs a threaded source hole: " + hole.id;
      ToolingHardwareCad.fixtureScrew(a,
        fixing.hardwareId,
        hole,
        ToolingHardwareCad.purchasableFixtureLength(hole,
        t + materia.tooling.casting.InsertFixturePlanner.minimumInsertion(hole)),
        F.fromRotationMatrix(fixing.entry.x, fixing.entry.y, b.z - t, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        fixing.entry);
      final penetration = MoldOpenings.records(p).filter(v -> v.sourceHoleId == hole.id && v.insertId == i.id)[0];
      final plug = penetration.plug;
      if (plug != null) {
        if (plug.materialSpec != "steel") throw "Unsupported nominal bore plug material";
        a.addComponent(materia.tooling.ToolingIds.derive("resin-plug-", hole.id),
          materia.machine.standard.SocketSetScrew
          .forThread(materia.machine.structural.InsertHoles.threadSpec(thread).mating(),
          plug.length),
          F.compose(F.compose(fixing.entry, F.translation(0, 0, hole.depth - plug.length)),
          materia.machine.standard.SocketSetScrew.boreSeat()));
      }
    }
    for (mask in fixture.boreMasks) {
      final hole = materia.tooling.casting.InsertFixturePlanner.holes(i).filter(h -> h.id == mask.sourceHoleId)[0];
      final near = ToolingPin.boreMask(hole, mask.plugLength);
      a.addComponent(mask.hardwareId, near, F.compose(F.compose(pose, hole.frame), ToolingPin.boreSeat(near)));
      final farEndId = mask.farEndId;
      if (farEndId != null) {
        final plugLength = mask.plugLength ?? throw "A far-end bore mask needs a plug length: " + farEndId;
        final far = ToolingPin.boreMask(hole, plugLength);
        a.addComponent(farEndId,
          far,
          F.compose(F.compose(F.compose(pose, hole.frame),
          F.translation(0, 0, hole.depth - plugLength)),
          ToolingPin.boreSeat(far)));
      }
    }
    final poses = a.solvedPoses();
    final bedPose = poses.get("bed");
    if (bedPose == null) throw 'Missing solved pose for "bed"';
    for (row in a.components()) {
      if (!p.panels.members.any(m -> m.panel.id == row.id)) {
        final rowPose = poses.get(row.id);
        if (rowPose == null) throw 'Missing solved pose for "${row.id}"';
        final local = F.compose(F.inverse(bedPose), rowPose);
        a.addMemberConnector("bed", materia.tooling.ToolingIds.derive("", row.id, "-datum"), local);
        a.addMemberConnector(row.id, "tooling-datum", F.identity());
        a.addMate(materia.tooling.ToolingIds.derive("", row.id, "-positioned"),
          "fixed",
          "bed",
          materia.tooling.ToolingIds.derive("", row.id, "-datum"),
          row.id,
          "tooling-datum");
      }
    }
    return a;
  }

  static function cutVolume(p:CastingMoldPlan, panelId:String, opId:String):Part {
    final m = p.panels.members.filter(m -> m.panel.id == panelId)[0];
    final op = m.panel.operations.filter(o -> o.id == opId)[0];
    final t = m.panel.stock.measuredThickness;
    final z0 = op.side == MachiningSide.PositiveZ ? t - op.depth : 0.0;
    final z1 = op.side == MachiningSide.PositiveZ ? t : op.depth;
    return PartRecordings.evaluate(b -> b.placeFrame(PanelCad.recordPrism(b, op, z0, z1), m.pose));
  }

  public static function penetrations(p:CastingMoldPlan):Void {
    CastingMoldPlanner.validate(p);
    final envelope = placedBox(p.cavity);
    defer envelope.close();
    for (record in MoldOpenings.records(p)) {
      final cut = cutVolume(p, record.panelId, record.operationId);
      defer cut.close();
      if (record.kind == OutsideCasting) {
        final overlap = cut.intersect(envelope);
        final v = overlap.volume();
        overlap.close();
        if (v > 1e-5) throw "Outside-casting cut enters cavity: " + record.operationId;
      } else if (record.kind == CoreSealed) {
        final core = p.cores.filter(c -> c.id == record.coreId)[0];
        final foot = core.support.foot;
        if (foot == null || core.support.kind != CoreSupportKind.RoutedSocket) throw "Missing bed locating foot";
        final bounds = cut.shape.bounds();
        final lo = Vector.fromNative(bounds.get_min());
        final hi = Vector.fromNative(bounds.get_max());
        final cb = MoldCores.singleBox(core.cavity,
          core.id);
        if (record.panelId != "bed" || core.support.socketOperationId != record.operationId || lo.x < cb.x
          + record.sealMargin || hi.x > cb.x + cb.width - record.sealMargin || lo.y < cb.y + record.sealMargin
          || hi.y > cb.y + cb.depth - record.sealMargin || Math.abs(hi.z - p.cavity.z) > 1e-7 || Math.abs(lo.z
          - p.cavity.z + core.support.embedDepth) > 1e-7) {
          throw "Core socket escapes sealing footprint";
        }
      } else {
        materia.tooling.casting.DatumFixtures.validatePanelSeal(p, record);
      }
    }
  }

  /** Cover every intended closed face with actual panels; the single fixing seal is
   * represented only by its explicitly checked insert footprint. Fill +Z remains open. */
  static function coverage(p:CastingMoldPlan, panels:Array<Part>):Void {
    final b = p.cavity;
    final s = 0.1;
    final slabs:Array<MoldBox> = [
      {x: b.x - s, y: b.y, z: b.z, width: s, depth: b.depth, height: b.height},
      {x: b.x + b.width, y: b.y, z: b.z, width: s, depth: b.depth, height: b.height},
      {x: b.x, y: b.y - s, z: b.z, width: b.width, depth: s, height: b.height},
      {x: b.x, y: b.y + b.depth, z: b.z, width: b.width, depth: s, height: b.height},
      {x: b.x, y: b.y, z: b.z - s, width: b.width, depth: b.depth, height: s}
    ];
    for (k in 0...slabs.length) {
      final slab = placedBox(slabs[k]);
      final tools = panels.copy();
      final seals:Array<Part> = [];
      defer {
        for (seal in seals) seal.close();
        slab.close();
      }
      if (k == 4) {
        final insert = CastingMoldPlanner.insertBox(p.document, p.fixtures[0].insertId);
        final seal = placedBox({
          x: insert.x,
          y: insert.y,
          z: b.z - s,
          width: insert.width,
          depth: insert.depth,
          height: s
        });
        seals.push(seal);
        tools.push(seal);
        for (core in p.cores) {
          if (core.support.kind == CoreSupportKind.RoutedSocket) {
            final cb = MoldCores.singleBox(core.cavity, core.id);
            final coreSeal = placedBox({
              x: cb.x,
              y: cb.y,
              z: b.z - s,
              width: cb.width,
              depth: cb.depth,
              height: s
            });
            seals.push(coreSeal);
            tools.push(coreSeal);
          }
        }
      }
      final missing = slab.subtractAll(tools);
      final volume = missing.volume();
      missing.close();
      if (volume > 1e-5) throw "Uncovered mold boundary face " + k;
    }
  }

  static function analyze(p:CastingMoldPlan):BoxMoldAnalysis {
    penetrations(p);
    final original = source(p);
    final rebuilt = reconstructed(p);
    var difference = 0.0;
    var sourceVolume = 0.0;
    var rebuiltVolume = 0.0;
    {
      defer {
        original.close();
        rebuilt.close();
      }
      sourceVolume = original.volume();
      rebuiltVolume = rebuilt.volume();
      final missing = original.subtractAll([rebuilt]);
      final excess = rebuilt.subtractAll([original]);
      difference = missing.volume() + excess.volume();
      missing.close();
      excess.close();
      if (difference > 1e-5) throw "Reconstructed casting differs from source";
    }
    final parts:Array<Part> = [];
    final members:Array<RemovalMember> = [];
    final posed = PosedParts();
    defer posed.close();
    try {
      for (m in p.panels.members) {
        final world = posed.posed(ToolingPanel.fromPlan(m.panel), m.pose);
        parts.push(world);
        members.push({
          id: m.panel.id,
          part: world,
          direction: Vector(m.withdrawal.x, m.withdrawal.y, m.withdrawal.z)
        });
      }
      coverage(p, parts);
      final rigidGroups:Array<{id:String, members:Array<String>}> = [];
      for (core in p.cores) {
        final bonded:Array<Part> = [];
        for (m in p.supportPanels) {
          if (core.support.panelIds.contains(m.panel.id)) {
            final world = posed.posed(ToolingPanel.fromPlan(m.panel), m.pose);
            parts.push(world);
            if (core.support.bondedPanelIds.contains(m.panel.id)) bonded.push(world);
            else members.push({id: m.panel.id, part: world, direction: Vector(0, 0, 1)});
          }
        }
        if (bonded.length > 0) {
          final group = Part.fuseAll(bonded);
          final id = materia.tooling.ToolingIds.derive("", core.id, "-bridge-carrier");
          parts.push(group);
          members.push({id: id, part: group, direction: Vector(0, 0, 1)});
          rigidGroups.push({id: id, members: core.support.bondedPanelIds.copy()});
        }
      }
      final casting = reconstructed(p);
      final worldSteel = posed.posed(insert(p),
        F.compose(p.document.setup.sourceToMold, p.document.input.inserts[0].pose));
      var cured:Part;
      {
        defer {
          casting.close();
          worldSteel.close();
        }
        cured = Part.fuseAll([casting, worldSteel]);
      }
      parts.push(cured);
      final core = p.cores[0];
      final foot = core.support.foot;
      final covered = PartRecordings.evaluate(b -> {
        final base = recordBox(b, MoldCores.singleBox(core.cavity, core.id));
        final chosenFoot = foot;
        if (chosenFoot == null) return base;
        final fb = chosenFoot.foam;
        // Occupancy includes the two declared adhesive lines, with the finished
        // EPS foot between them. Both bonds must be released before withdrawal.
        return b.unionAll([
          base,
          recordBox(b, {
            x: fb.x,
            y: fb.y,
            z: p.cavity.z - core.support.embedDepth,
            width: fb.width,
            depth: fb.depth,
            height: core.support.embedDepth
          })
        ]);
      });
      parts.push(covered);
      final direction = core.support.kind == CoreSupportKind.RoutedSocket ? -1.0 : 1.0;
      members.push({id: core.id, part: covered, direction: Vector(0, 0, direction)});
      members.push({id: "cured-casting", part: cured, direction: Vector(0, 0, 1)});
      final demoldingMotions = [for (member in members) {
        id: member.id, x: member.direction.x, y: member.direction.y, z: member.direction.z
      }];
      final demolding = SweptRemoval.analyze(members);
      members.pop();
      final assemblyGroups:Array<{id:String, members:Array<String>}> = [];
      if (core.support.kind == CoreSupportKind.Bridge) {
        // Bond the EPS to the reusable fixture before installing the hanging unit.
        members.pop();
        final id = materia.tooling.ToolingIds.derive("", core.id, "-bridge-carrier");
        var index = -1;
        for (k in 0...members.length) {
          if (members[k].id == id) index = k;
        }
        if (index < 0) throw "Missing hanging fixture group";
        final fixture = members[index];
        members.splice(index, 1);
        final unit = Part.fuseAll([fixture.part, covered]);
        parts.push(unit);
        members.push({
          id: materia.tooling.ToolingIds.derive("", core.id, "-suspended-unit"),
          part: unit,
          direction: Vector(0, 0, 1)
        });
        assemblyGroups.push({
          id: materia.tooling.ToolingIds.derive("", core.id, "-suspended-unit"),
          members: [core.id].concat(core.support.bondedPanelIds)
        });
      } else {
        final last = members[members.length - 1];
        members[members.length - 1] = {id: last.id, part: last.part, direction: Vector(0, 0, 1)};
      }
      final steelBody = placedBox(CastingMoldPlanner.insertBox(p.document, p.fixtures[0].insertId));
      parts.push(steelBody);
      members.push({id: p.fixtures[0].insertId, part: steelBody, direction: Vector(0, 0, 1)});
      // For installation the bed approaches downward first, unlike its downward
      // demolding withdrawal. Reverse the corresponding +Z clearance motion.
      final first = members[0];
      members[0] = {id: first.id, part: first.part, direction: Vector(0, 0, 1)};
      final assemblyReport = SweptRemoval.analyze(members);
      final assemblyMotions = [for (member in members) {
        id: member.id, x: member.direction.x, y: member.direction.y, z: member.direction.z
      }];
      final assemblyPlan = materia.tooling.casting.MoldAssemblyPlanner.build(p,
        assemblyReport,
        assemblyMotions,
        assemblyGroups.concat(rigidGroups));
      for (part in parts) part.close();
      final result:BoxMoldReview = {
        assembly: assemblyReport,
        assemblyPlan: assemblyPlan,
        demolding: demolding,
        demoldingMotions: demoldingMotions,
        symmetricDifferenceMm3: difference,
        validation: p.validation.copy(),
        fabrication: p.fabrication,
        rigidGroups: rigidGroups,
        assemblyGroups: assemblyGroups
      };
      return {
        review: result,
        sourceVolumeMm3: sourceVolume,
        reconstructedVolumeMm3: rebuiltVolume,
        assemblyMotions: assemblyMotions
      };
    } catch (e:Exception) {
      for (part in parts) part.close();
      throw e;
    }
  }
  public static function review(p:CastingMoldPlan):BoxMoldReview return analyze(p).review;

  /** Expose the existing exact case review through the common review record.
   * The single-pocket shop report keeps its existing delivered layout. */
  public static function commonReview(p:CastingMoldPlan):CastingMoldCad.CastingMoldReview {
    final state = analyze(p);
    final review = state.review;
    final fingerprint = CastingMoldPlanner.fingerprint(p);
    final checks = review.validation.concat([for (name in [
      "reconstruction",
      "coverage",
      "assembly-graph",
      "demolding-graph"
    ]) materia.tooling.export.ToolingLoads.check("tooling.cad." + name,
      [p.document.input.id],
      materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass,
      "Exact CAD " + name + " check passed.",
      [fingerprint])]);
    return {
      fingerprint: fingerprint,
      handling: p.handling,
      demoldingSteps: CastingMoldCad.steps(p, review.demolding.removalOrder),
      symmetricDifferenceMm3: review.symmetricDifferenceMm3,
      sourceVolumeMm3: state.sourceVolumeMm3,
      reconstructedVolumeMm3: state.reconstructedVolumeMm3,
      assembly: review.assembly,
      assemblyPlan: review.assemblyPlan,
      demolding: review.demolding,
      permanentGroups: review.rigidGroups,
      assemblyGroups: review.assemblyGroups,
      validation: checks,
      fabrication: materia.tooling.ToolingValidation.ToolingReadiness.evaluate(checks),
      assemblyMotions: state.assemblyMotions,
      demoldingMotions: review.demoldingMotions
    };
  }

}
