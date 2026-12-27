import hobber.HobberComponents;
import hobber.HobberDrives;
import hobber.HobberMadePart;
import hobber.HobberZSaddle;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import materia.assembly.AssemblyFrames as F;

/** Physical load paths and recipe reconstruction, independent of scene collision exclusions. */
class HobberDesignChecks {
  static function requirePose(poses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>,
      id:String):materia.assembly.AssemblyRecord.AssemblyFrame {
    var pose = poses.get(id);
    if (pose == null) throw 'missing pose for $id';
    return pose;
  }
  public static function run(machine:FlexsplineHobber):Int {
    var cache = new PosedParts(), poses = machine.solvedPoses(), members = machine.components(), count = 0;
    {
      defer cache.close();
      var seat = F.compose(requirePose(poses, "spindle/arbor"), machine.spindle.arbor.connector("hobCentre").frame);
      var cutter = F.compose(requirePose(poses, "hob"), machine.hob.connector("centre").frame);
      count++;
      if (Math.abs(seat.x - cutter.x) + Math.abs(seat.y - cutter.y) + Math.abs(seat.z - cutter.z)
        > 1e-7) {
        throw "arbor hob seat differs from actual cutter datum";
      }
      // Independent standard-taper probes in the assembled gauge frame. These
      // detect a wrong taper, translation or spindle/holder orientation.
      var arbMember = members.filter(m -> m.id == "spindle/arbor")[0];
      var rotorMember = members.filter(m -> m.id == "spindle/shaft")[0];
      var arbSolid = cache.posed(arbMember.component, requirePose(poses, arbMember.id));
      var rotorSolid = cache.posed(rotorMember.component, requirePose(poses, rotorMember.id));
      var gauge = requirePose(poses, arbMember.id);
      for (z in [-40.0, -30.0, -20.0, -10.0, -1.0]) {
        for (angle in [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]) {
          var radius = 31.75 / 2 + z * 7 / 48;
          for (side in [-1.0, 1.0]) {
            var probe = machinekit.component.PartRecordings
              .evaluate(b -> b.placeFrame(b.cylinderZ(0.03, z, z + 0.05, (radius + side * 0.1) * Math.cos(angle),
              (radius + side * 0.1) * Math.sin(angle)), gauge));
            var holderVol = arbSolid.intersectionVolume(probe);
            var socketVol = rotorSolid.intersectionVolume(probe);
            probe.close();
            count++;
            if ((holderVol > 0.0001) != (side < 0)) throw "assembled BT30 arbor leaves standard taper";
            count++;
            if ((socketVol > 0.0001) != (side > 0)) throw "assembled BT30 socket leaves standard taper";
          }
        }
      }
      arbSolid.close();
      rotorSolid.close();
      var canonical = F.inverse(hobber.HobberSkeleton.reference().workFrame()), centre = F.compose(canonical, cutter);
      for (id in ["Ymodule/railLeft", "Ymodule/railRight"]) {
        var frame = F.compose(canonical,
          requirePose(poses, id)),
          normal = F.transformVector(frame, 0, 1, 0),
          axis = F.transformVector(frame,
            0,
            0,
            1);
        count++;
        if (Math.abs(frame.x - centre.x - 68) > 1e-8 || Math.abs(normal.x + 1) + Math.abs(normal.y) + Math.abs(normal.z)
          > 1e-8 || Math.abs(axis.y + 1) + Math.abs(axis.x) + Math.abs(axis.z)
          > 1e-8) {
          throw "Y guides must lie on the radial vertical face, 68 mm behind hob";
        }
      }
      var face = F.compose(canonical, requirePose(poses, "swivel/output"));
      var mount = F.compose(canonical, requirePose(poses, "swivel/housing"));
      count++;
      if (Math.abs(face.x - centre.x - hobber.HobberSkeleton.reference().swivelNativeX) > 1e-8
        || Math.abs(mount.x - face.x) > 1e-8 || face.x >= centre.x + HobberZSaddle.SWIVEL_PLATE_FRONT - 2) {
        throw "swivel output face must be in front of the Z saddle plate by its running gap";
      }
      var screw = F.compose(canonical, requirePose(poses, "Xscrew"));
      count++;
      if (Math.abs(screw.y) > 1e-8
        || Math.abs(screw.z - 180) > 1e-8) {
        throw "X screw must lie centrally in recessed bed channel";
      }
      var zScrew = F.compose(canonical,
        requirePose(poses, "Zscrew")),
        zl = F.compose(canonical, requirePose(poses, "railZLeft")),
        zr = F.compose(canonical,
          requirePose(poses, "railZRight"));
      var zd = F.transformVector(zScrew, 0, 0, 1);
      count++;
      if (Math.abs(zScrew.y - (zl.y + zr.y) / 2 - hobber.HobberSkeleton.reference().zAxisY()) > 1e-8
        || Math.abs(zScrew.x - zl.x - 15) > 1e-8
        || Math.abs(zd.z + 1) > 1e-8) {
        throw "Z screw must lie behind the guide plane, offset clear of the A actuator housing, and point down";
      }
      var zFixed = F.compose(canonical, requirePose(poses, "Zfixed")),
        zFloating = F.compose(canonical, requirePose(poses, "Zfloating"));
      count++;
      if (zFixed.z <= zFloating.z) throw "Z fixed bearing must be at the top";
      var motor = F.compose(canonical, requirePose(poses, "Xmotor"));
      count++;
      if (motor.x < screw.x) throw "X motor must be at rear end of central drive";
      for (m in members) {
        if ((m.component is HobberMadePart)) {
          count++;
          if ((switch m.component.designId {
            case "A-yoke" | "Y-saddle" | "X-bridge" | "Z-saddle": true;
            default: false;
          })) {
            throw "retired overhead saddle installed";
          }
        }
      }
      for (contact in machine.mountContacts) {
        var first = members.filter(m -> m.id == contact.parent)[0],
          second = members.filter(m -> m.id == contact.child)[0];
        var a = cache.posed(first.component, requirePose(poses, first.id)),
          b = cache.posed(second.component,
            requirePose(poses, second.id));
        var gap = 0.0;
        {
          defer {
            a.close();
            b.close();
          }
          gap = a.distance(b);
        }
        count++;
        if (gap > 0.000001) throw 'unsupported mount ${first.id}/${second.id}: $gap mm gap';
      }
      for (m in members) {
        if ((m.component is HobberMadePart)) {
          count++;
          if (cache.local(m.component).solidCount() != 1) throw 'disconnected designed weldment ${m.id}';
        }
      }
      for (m in members) {
        if ((m.component is machinekit.motion.LinearRailBlock)) {
          var blockRest = m.id.removePrefix("block");
          var axis = m.id.startsWith("Ymodule/") ? "Y" : blockRest == "" ? "" : blockRest.slice(blockRest.startIndex(),
            blockRest.indexAfter(blockRest.startIndex())),
            railId = HobberDrives.railMember(axis, m.id.contains("Left") ? "Left" : "Right");
          var rail = cast(members.filter(p -> p.id == railId)[0].component, machinekit.motion.LinearRail);
          var block = cast(m.component, machinekit.motion.LinearRailBlock);
          count++;
          if (block.drawing
            != machinekit.motion.LinearRailBlock.SUPPLIER) {
            throw "hobber must use full supplier carriage geometry";
          }
          count++;
          if (rail.drawing
            != machinekit.motion.LinearRail.MEASURED) {
            throw "rails must use the measured supplier running section";
          }
          var relative = F.compose(F.inverse(requirePose(poses, railId)),
            requirePose(poses, m.id)),
            travel = machine.travel.filter(t -> t.id == axis)[0];
          count++;
          if (Math.abs(relative.x) + Math.abs(relative.y) > 1e-7) throw 'block off guide datum ${m.id}';
          var lo = relative.z + travel.lower - travel.initial - block.spec.blockLength / 2 - rail.spec.railEndMargin;
          var hi = rail.length
            - (relative.z + travel.upper - travel.initial + block.spec.blockLength / 2) - rail.spec.railEndMargin;
          count++;
          if (lo < 5 || hi < 5) throw 'guide lacks declared 5 mm overtravel ${m.id}: $lo/$hi';
        }
      }
      // Verify physical nut/carrier travel, including reserve beyond both soft stops.
      // Use the full mechanism lower bound even when this fixture imposes a higher cutting stop.
      var xTravel = machine.travel.filter(t -> t.id == "X")[0];
      var screwPart = cast(members.filter(m -> m.id == "Xscrew")[0].component, machinekit.motion.HzMotionDrawingScrew);
      var nutPart = cast(members.filter(m -> m.id == "Xnut")[0].component, machinekit.motion.BallNut);
      for (x in [hobber.HobberSkeleton.reference().xMin - 5, xTravel.upper + 5]) {
        // Translation vector only; keep the mounted part's existing orientation.
        var delta = F.transformVector(hobber.HobberSkeleton.reference().workFrame(), x - xTravel.initial, 0, 0);
        var nutPose = F.compose(F.translation(delta.x, delta.y, delta.z), requirePose(poses, "Xnut"));
        var relative = F.compose(F.inverse(requirePose(poses, "Xscrew")), nutPose);
        var n0 = F.compose(relative, F.translation(0, 0, 0)),
          n1 = F.compose(relative,
            F.translation(0, 0, nutPart.bodyLength + nutPart.flangeThickness));
        count++;
        if (Math.min(n0.z, n1.z) < screwPart.fixedEnd + 10 - 1e-7 || Math.max(n0.z,
          n1.z) > screwPart.totalLength - screwPart.floatingEnd
          - 10 + 1e-7) {
          throw 'X nut lacks 10 mm race allowance at reserve travel $x';
        }
        for (id in ["Xnut", "Xbridge"]) {
          var moving = members.filter(m -> m.id == id)[0],
            pose = F.compose(F.translation(delta.x, delta.y, delta.z),
              requirePose(poses, id));
          for (supportId in ["Xfixed", "Xfloating"]) {
            var fixed = members.filter(m -> m.id == supportId)[0];
            var a = cache.posed(moving.component, pose),
              b = cache.posed(fixed.component, requirePose(poses, supportId));
            var gap = a.distance(b);
            a.close();
            b.close();
            count++;
            if (gap
              < 10 - 1e-7) {
              throw 'X carrier/support clearance below 10 mm at reserve travel $x: $id/$supportId $gap';
            }
          }
        }
      }
      // A point contact can pass while a rail seat overhangs a well. Check its full backing volume.
      var foundations:Array<{kind:String, foundation:machinekit.structural.MineralFoundation}> = [
        {kind: "bed", foundation: machine.bed},
        {kind: "column", foundation: machine.column}
      ];
      for (item in foundations) {
        var foundation = item.foundation;
        var localPoses = foundation.solvedPoses();
        var castingPose = requirePose(localPoses, "casting");
        var body = cache.posed(foundation.body, castingPose);
        var pouredIds = foundation.castingMemberIds();
        var pouredMembers:Array<{part:cadkit.modeling.Part, box:machinekit.assembly.PosedParts.PartBox}> = [];
        defer {
          for (m in pouredMembers) m.part.close();
          body.close();
        }
        // Build posed before-casting poured members (exact operands of asCastCompositeGeometry).
        // By set distributivity, slab \ (U_i M_i) == (((slab \ M_1) \ M_2) ...), so only
        // AABB-overlapping poured members need to be subtracted from each backing slab.
        for (member in foundation.components()) {
          if (pouredIds.contains(member.id)) {
            var comp = member.component;
            if ((comp is machinekit.structural.MineralCasting)) {
              comp = new machinekit.structural.MineralCasting(comp.values().copy().setToken("buildStage",
                materia.casting.InsertStages.InsertStage.BeforeCasting));
            }
            else if ((comp is machinekit.structural.CastInsert)) {
              comp = new machinekit.structural.CastInsert(comp.values().copy().setToken("buildStage",
                materia.casting.InsertStages.InsertStage.BeforeCasting));
            }
            var placed = cache.posed(comp, requirePose(localPoses, member.id));
            placed.shape.setThreadedFaces([]);
            var stripped = placed.shape.withoutNames();
            placed.close();
            stripped.key = null;
            var clean = new cadkit.modeling.Part(stripped);
            pouredMembers.push({part: clean, box: PosedParts.boxOf(clean)});
          }
        }
        function unsupportedVolume(slab:cadkit.modeling.Part):Float {
          var s = slab.shape.withoutNames();
          s.key = null;
          var current = new cadkit.modeling.Part(s);
          defer current.close();
          var curBox = PosedParts.boxOf(current);
          for (pm in pouredMembers) {
            if (PosedParts.apart(curBox, pm.box, 0.01)) continue;
            var nextShape = current.shape.cut(pm.part.shape);
            nextShape.key = null;
            current.close();
            current = new cadkit.modeling.Part(nextShape);
            if (current.volume() <= 1e-6) return 0.0;
            curBox = PosedParts.boxOf(current);
          }
          return current.volume();
        }
        if (item.kind == "bed") {
          var drive = foundation.insertLocations().filter(p -> p.id == "driveSeat")[0];
          var dims = drive.part.boxDimensions(drive.id);
          var slab = machinekit.component.PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(-dims.width / 2,
            dims.width / 2, -dims.depth / 2, dims.depth / 2, -50, 0),
            drive.pose));
          var volume = unsupportedVolume(slab);
          slab.close();
          count++;
          if (volume > 0.001) throw 'X drive insert lacks 50 mm full-footprint casting backing: $volume mm3';
          for (probe in HobberDriveSupportChecks.ribProbes(body)) {
            count++;
            if (probe.missingMm3 > 0.001) throw 'Missing casting load path ${probe.label}: ${probe.missingMm3} mm3';
          }
        }
        if (item.kind == "column") {
          var drive = foundation.insertLocations().filter(p -> p.id == "driveSeat")[0];
          var dims = drive.part.boxDimensions(drive.id);
          var slab = machinekit.component.PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(-dims.width / 2,
            dims.width / 2, -dims.depth / 2, dims.depth / 2, -125, 0),
            drive.pose));
          var volume = unsupportedVolume(slab);
          slab.close();
          count++;
          if (volume > 0.001) throw 'Central Z drive seat lacks 125 mm full casting backing: $volume mm3';
        }
        for (row in foundation.insertLocations()) {
          if (row.id == "railLeft" || row.id == "railRight") {
            var backing = item.kind == "bed" ? row.pose.z : 10.0;
            var dims = row.part.boxDimensions(row.id);
            var slab = machinekit.component.PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(-dims.width / 2,
              dims.width / 2, -dims.depth / 2, dims.depth / 2, -backing, 0),
              requirePose(localPoses, row.id)));
            var missing = unsupportedVolume(slab);
            slab.close();
            count++;
            if (missing > 0.001) throw 'rail insert ${item.kind}/${row.id} lacks full casting backing: $missing mm3';
          }
        }
      }
      // Tray drops in from above with bed guides and table fitted, before the moving column/head.
      var tray = members.filter(m -> m.id == "chipTray")[0].component;
      for (lift in [0.0, 25, 50, 100, 200, 400]) {
        var trayPose = F.compose(F.translation(0, 0, lift), requirePose(poses, "chipTray"));
        for (m in members) {
          if (m.id.startsWith("bed/") || m.id.startsWith("railX") || m.id.startsWith("table/")
            || m.id == "XdriveFixedBar" || m.id == "XdriveFloatingBar" || m.id == "Xfixed"
            || m.id == "Xfloating" || m.id == "Xscrew") {
            var overlap = cache.overlap(tray, trayPose, m.component, requirePose(poses, m.id));
            count++;
            if (overlap
              > 0.001) {
              throw 'chip tray cannot be installed vertically past ${m.id} at lift $lift mm: $overlap mm3';
            }
          }
        }
      }
      var rebuilt = MachineAssembly.decode(machine.encode(),
        HobberComponents.registry()),
        restored = rebuilt.solvedPoses();
      count++;
      if (rebuilt.components().length != members.length) throw "redesigned machine lost members in persistence";
      for (m in members) {
        var original:materia.assembly.AssemblyRecord.AssemblyFrame = requirePose(poses, m.id);
        var copy:materia.assembly.AssemblyRecord.AssemblyFrame = requirePose(restored, m.id);
        count++;
        if (Math.abs(original.x - copy.x) + Math.abs(original.y - copy.y) + Math.abs(original.z - copy.z)
          > 1e-7) {
          throw 'restored mount moved ${m.id}';
        }
        for (axis in 0...3) {
          var u = F.transformVector(original,
            axis == 0 ? 1 : 0, axis == 1 ? 1 : 0, axis == 2 ? 1 : 0),
            v = F.transformVector(copy,
              axis == 0 ? 1 : 0,
              axis == 1 ? 1 : 0,
              axis == 2 ? 1 : 0);
          count++;
          if (Math.abs(u.x - v.x) + Math.abs(u.y - v.y) + Math.abs(u.z - v.z)
            > 1e-7) {
            throw 'restored mount rotated ${m.id}';
          }
        }
      }
    }
    return count;
  }
}
