import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import machinekit.design.DesignRequirement;
import machinekit.enclosure.EnclosureCutPanel;

class HobberEnclosureChecks {
  /**
   * The enclosure's scene groups: the shell's frame and door folders, its panels, and its chip tray by function; the host's
   * frame outriggers sit in the frame folder and its tray clamps (each with its bolt) under the tray by bed edge.
   */
  static function checkEnclosureGroups(assembly:MachineAssembly):Void {
    var groups = assembly.functionalGroups(), poses = assembly.solvedPoses(), shell = HobberCell.shellGroup;
    var allowed = [shell("Panels"), shell("Floor tray/"), shell("frame"), shell("door")];
    var counts:Map<String, Int> = [];
    for (id => path in groups) {
      if (!path.startsWith(HobberCell.ENCLOSURE_GROUP)) continue;
      if (![for (a in allowed) path.startsWith(a)].contains(true)) throw 'Enclosure group: $id is in $path';
      counts.set(path, (counts.exists(path) ? counts.get(path) : 0) + 1);
    }
    for (folder in [
      "Panels",
      "Floor tray/Panels",
      "Floor tray/Supports",
      "Floor tray/Seals",
      "Floor tray/Joints",
      "Floor tray/Lips"
    ]) {
      if (!counts.exists(shell(folder))) throw 'Enclosure group: $folder is empty';
    }
    if (counts.get(shell("frame/Base outriggers")) != 4) throw "Enclosure group: expected the four frame outriggers";
    var table = poses.get("machine/bed/tablePlate");
    if (table == null) throw "Enclosure group: missing machine/bed/tablePlate";
    var clamps = 0, nearest = {end: "", distance: Math.POSITIVE_INFINITY}, edges:Map<String, Bool> = [];
    for (id => path in groups) {
      if (id.startsWith("enclosureTrayClamp")) {
        clamps++;
        if (!path.startsWith(shell("Floor tray/Clamps/")))
          throw 'Enclosure group: $id is outside the tray clamps ($path)';
        if (groups.get(id.replace("Clamp", "Bolt")) != path)
          throw 'Enclosure group: $id and its bolt are in different groups';
        edges.set(path, true);
        if (!path.endsWith(" end")) continue;
        var p = poses.get(id);
        if (p == null) throw 'Enclosure group: missing pose for $id';
        var d = Math.sqrt(Math.pow(p.x - table.x, 2) + Math.pow(p.y - table.y, 2));
        if (d < nearest.distance) nearest = {end: path, distance: d};
      }
    }
    if (clamps != 10
      || [for (k in edges.keys()) k].length != 4 || !edges.exists(shell("Floor tray/Clamps/Table end"))
      || !edges.exists(shell("Floor tray/Clamps/Column end"))) {
      throw "Enclosure group: expected 10 tray clamps on two ends and two sides, got "
        + [for (k => v in counts) '$k=$v'].join(", ");
    }
    if (nearest.end
      != shell("Floor tray/Clamps/Table end")) {
      throw "Enclosure group: the clamp nearest the table is in "
        + nearest.end;
    }
  }

  /** Keep the scene tree browsable: no folder holds more than this many parts directly (subfolders group the rest). */
  static inline final MAX_FOLDER_PARTS = 16;

  static function checkFolderSizes(assembly:MachineAssembly):Void {
    var counts:Map<String, Int> = [];
    for (path in assembly.functionalGroups()) counts.set(path, (counts.exists(path) ? counts.get(path) : 0) + 1);
    var large = [for (path => count in counts) if (count > MAX_FOLDER_PARTS) '$path ($count)'];
    if (large.length > 0) throw "Scene folders with more than " + MAX_FOLDER_PARTS + " parts: " + large.join(", ");
    for (folder in ["door/Track", "door/Lower guides", "door/Left leaf/Hanger 1", "door/Right leaf/Hanger 2"]) {
      if (!counts.exists(HobberCell.shellGroup(folder)))
        throw 'Enclosure group: $folder is empty';
    }
  }

  static function checkCastingEnvelopes(machine:FlexsplineHobber):Void {
    var poses = machine.solvedPoses();
    PosedParts.scope(cache -> {
      for (id in ["bed/casting", "column/casting"]) {
        var pose = poses.get(id);
        if (pose == null) throw "Missing casting pose: " + id;
        var part = machine.components().filter(member -> member.id == id)[0].component;
        var declared = HobberEnclosureFit.castingBox(cast(part, machinekit.structural.MineralCasting), pose);
        var actual = cache.box(part, pose);
        var a = [actual.minX, actual.minY, actual.minZ, actual.maxX, actual.maxY, actual.maxZ];
        var b = [declared.minX, declared.minY, declared.minZ, declared.maxX, declared.maxY, declared.maxZ];
        for (i in 0...a.length) {
          if (Math.abs(a[i] - b[i]) > 1e-5) {
            throw "Declared casting envelope differs from installed solid: " + id + " bound " + i + ": " + a[i] + " / "
              + b[i];
          }
        }
      }
    });
  }

  public static function main():Void {
    HobberElectricalChecks.run(new FlexsplineHobber());
    var fitted = HobberEnclosurePreview.cell(), assembly = fitted.assembly, shell = fitted.shell;
    checkCastingEnvelopes(fitted.machine);
    var guardReport = HobberEnclosureGuardChecks.run(assembly, shell.layout.stroke);
    if (assembly.validate().length != 0) throw "Enclosed hobber assembly does not validate";
    checkEnclosureGroups(assembly);
    checkFolderSizes(assembly);
    var model = new cadkit.modeling.AssemblyModel("mm");
    assembly.addTo(model, "");
    var state = model.initialState();
    var parts = assembly.components(),
      machine = [for (p in parts) if (p.id.startsWith("machine/")) p],
      panels = [for (p in parts) if (p.id.startsWith("enclosure")) p];
    var cache = new PosedParts(), checked = 0, samples = 0;
    var verifiedPairs:Map<String, Bool> = [];
    try {
      // All four outriggers must meet an underside extrusion, independently of the tray.
      var mounts = [for (p in panels) if (p.id.startsWith("enclosureBaseMount")) p];
      if (mounts.length != 4) throw "Expected four independent casting-to-frame supports";
      for (m in mounts) {
        var box = cache.box(m.component, state.worldPose(m.id)), contact = false;
        for (p in panels) {
          if (p.id.startsWith("enclosure/frame/side0")) {
            var beam = cache.box(p.component, state.worldPose(p.id));
            if (Math.abs(box.maxZ - beam.minZ) < 0.001 && Math.min(box.maxX,
              beam.maxX) - Math.max(box.minX, beam.minX) > 1 && Math.min(box.maxY,
              beam.maxY) - Math.max(box.minY,
              beam.minY) > 1) {
              contact = true;
            }
          }
        }
        if (!contact) {
          throw "Frame support does not meet lower extrusion: " + m.id + " "
            + materia.project.CanonicalJson.write(box) + " beams "
            + materia.project.CanonicalJson
            .write([for (p in panels) if (p.id.startsWith("enclosure/frame/side0")) cache.box(p.component,
            state.worldPose(p.id))]);
        }
        for (p in panels) {
          if (p.id != m.id) {
            var pose = state.worldPose(p.id);
            if (!PosedParts.apart(box, cache.box(p.component, pose), 0) && cache.overlap(m.component,
              state.worldPose(m.id),
              p.component,
              pose) > 0.001) {
              throw 'Frame mount ${m.id} interferes with ${p.id}';
            }
          }
        }
      }
      var tray = [for (p in panels) if ((switch p.id {
        case "enclosure/trayLeft" | "enclosure/trayRight" | "enclosure/trayFront" | "enclosure/trayRearLeft"
          | "enclosure/trayRearRight" | "enclosure/trayRearCentre": true;
        default: false;
      })) p];
      if (tray.length != 6) throw "Tray must have six separately removable blanks";
      for (p in tray) {
        var panel = cast(p.component, machinekit.enclosure.EnclosurePanel),
          box = cache.box(p.component,
            state.worldPose(p.id));
        if (panel.construction.id != "compact-laminate-13"
          || Math.abs(box.minZ - (shell.layout.input.floorZ - 2)) > 0.001 || Math.abs(box.maxZ
          - (shell.layout.input.floorZ + 11)) > 0.001) {
          throw "Incorrect laminate tray stack: " + p.id;
        }
      }
      var trayBox = cache.box(tray[0].component, state.worldPose(tray[0].id));
      var supports = [for (p in panels) if (p.id.startsWith("enclosure/tray") && p.id.endsWith("Support")) p];
      if (supports.length != 4) throw "Expected four separate tray support angles";
      for (p in supports) {
        var box = cache.box(p.component, state.worldPose(p.id));
        if (Math.abs(box.maxZ + machinekit.enclosure.TraySeat.GASKET - trayBox.minZ)
          > 0.001) {
          throw "Tray is not seated on " + p.id;
        }
        for (other in panels) {
          if (other.id != p.id) {
            var pose = state.worldPose(other.id);
            if (!PosedParts.apart(box, cache.box(other.component, pose), 0) && cache.overlap(p.component,
              state.worldPose(p.id),
              other.component,
              pose) > 0.001) {
              throw 'Tray support ${p.id} interferes with ${other.id}';
            }
          }
        }
      }
      var clamps = [for (p in panels) if (p.id.startsWith("enclosureTrayClamp")) p];
      if (clamps.length != 10) throw "Expected ten tray clamps";
      for (p in clamps) {
        var contact = false;
        for (tile in panels) {
          if (tray.contains(tile)) {
            var pose = state.worldPose(tile.id),
              lift = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.translation(0, 0, -0.1),
                state.worldPose(p.id));
            if (cache.overlap(p.component, lift, tile.component, pose) > 1) contact = true;
            if (cache.overlap(p.component,
              state.worldPose(p.id), tile.component, pose) > 0.001) {
              throw "Clamp penetrates tray: " + p.id;
            }
          }
        }
        if (!contact) throw "Clamp toe misses all tray pieces: " + p.id;
      }
      for (p in panels) {
        if (p.id.startsWith("enclosureTrayClamp")
          || p.id.startsWith("enclosureTrayBolt")) {
          var bolt = p.id.startsWith("enclosureTrayBolt");
          var suffix = bolt ? p.id.removePrefix("enclosureTrayBolt") : p.id.removePrefix("enclosureTrayClamp");
          var ownSeat = "machine/bed/trayClampSeat" + suffix;
          for (m in machine) {
            var pp = state.worldPose(p.id), mp = state.worldPose(m.id);
            if (PosedParts.apart(cache.box(p.component, pp), cache.box(m.component, mp), 0)) continue;
            var volume = cache.overlap(p.component, pp, m.component, mp);
            var allowed = bolt && m.id == ownSeat ? 51.84 + 0.001 : 0.001;
            if (volume > allowed) throw 'Tray hardware collision ${p.id} / ${m.id}: $volume mm3';
          }
        }
      }
      var trayParts =
        [for (p in panels) if (p.id.startsWith("enclosure/tray") || p.id.startsWith("enclosureTray")) p];
      for (i in 0...trayParts.length) {
        for (j in i + 1...trayParts.length) {
          var p = trayParts[i], q = trayParts[j], pp = state.worldPose(p.id), qp = state.worldPose(q.id);
          if (!PosedParts.apart(cache.box(p.component, pp), cache.box(q.component, qp), 0) && cache.overlap(p.component,
            pp,
            q.component,
            qp) > 0.001) {
            throw 'Tray construction interference: ${p.id} / ${q.id}';
          }
        }
      }
      // Undo clamps/cover and cut the joint sealant before lifting one blank; frame stays assembled.
      for (tile in tray) {
        for (step in 1...6) {
          var pose = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.translation(0, 0,
            step * 5),
            state.worldPose(tile.id));
          for (other in parts) {
            if (other.id != tile.id && !other.id.startsWith("enclosureTray")) {
              var otherPose = state.worldPose(other.id);
              if (!PosedParts.apart(cache.box(tile.component,
                pose), cache.box(other.component, otherPose), 0) && cache.overlap(tile.component,
                pose,
                other.component,
                otherPose) > 0.001) {
                throw 'Tray removal obstructed: ${tile.id} / ${other.id} at lift ' + step * 5;
              }
            }
          }
        }
      }
      // The bay lid uses the machine's declared path, including its carriage park.
      var source = fitted.machine, baySamples = 0;
      for (requirement in source.serviceRemovals()) {
        if (requirement is ServiceRemoval("xMotorBayLid", moving, steps,
          prerequisites, park)) {
          for (coordinate in park) state.setJoint("machine/" + coordinate.joint, coordinate.value);
          state.forwardKinematics();
          var movingIds = [for (id in moving) "machine/" + id];
          var removedIds = movingIds.concat([for (id in prerequisites) "machine/" + id]);
          var offset = materia.assembly.AssemblyFrames.identity();
          for (legIndex => leg in steps) {
            for (sample in 1...11) {
              var shift = materia.assembly.AssemblyFrames.compose(offset,
                materia.assembly.AssemblyFrames.translation(leg.direction[0] * leg.distance * sample / 10,
                leg.direction[1] * leg.distance * sample / 10,
                leg.direction[2] * leg.distance * sample / 10));
              for (p in machine) {
                if (movingIds.contains(p.id)) {
                  var pp = materia.assembly.AssemblyFrames.compose(shift, state.worldPose(p.id));
                  for (q in parts) {
                    if (!removedIds.contains(q.id)) {
                      var qp = state.worldPose(q.id);
                      if (!PosedParts.apart(cache.box(p.component, pp), cache.box(q.component, qp), 0)
                        && cache.overlap(p.component, pp, q.component, qp) > 0.001) {
                        throw 'Motor bay lid removal obstructed: ${p.id} / ${q.id}, leg $legIndex sample $sample';
                      }
                    }
                  }
                }
              }
              baySamples++;
            }
            offset = materia.assembly.AssemblyFrames.compose(offset,
              materia.assembly.AssemblyFrames.translation(leg.direction[0] * leg.distance,
              leg.direction[1] * leg.distance, leg.direction[2] * leg.distance));
          }
        }
      }
      if (baySamples != 30) throw "Missing motor bay lid service path";
      var ranges = [for (t in source.travel) [t.lower, t.upper]];
      for (x in ranges[0]) {
        for (y in ranges[1]) {
          for (z in ranges[2]) {
            for (a in [-Math.PI / 12, 0.0, Math.PI / 12]) {
              state.setJoint("machine/X", x);
              state.setJoint("machine/" + FlexsplineHobber.Y, y);
              state.setJoint("machine/Z", z);
              state.setJoint("machine/" + FlexsplineHobber.A, a);
              for (door in [0.0, shell.layout.stroke]) {
                state.setJoint("enclosure/door/slide", door);
                state.forwardKinematics();
                for (p in panels) {
                  for (m in machine) {
                    var pp = state.worldPose(p.id), mp = state.worldPose(m.id);
                    if (PosedParts.apart(cache.box(p.component, pp), cache.box(m.component, mp), 0)) continue;
                    // Static contacts recur at every axis sample: verify each exact posed pair once.
                    var key = p.id + "|" + m.id + "|" + materia.project.CanonicalJson.write(pp) + "|"
                      + materia.project.CanonicalJson.write(mp);
                    if (verifiedPairs.exists(key)) continue;
                    checked++;
                    var volume = cache.overlap(p.component, pp, m.component, mp);
                    var ownThread = p.id.startsWith("enclosureTrayBolt")
                      && m.id == "machine/bed/trayClampSeat" + p.id.removePrefix("enclosureTrayBolt");
                    if (volume > (ownThread ? 51.841 : 0.001)) {
                      throw 'Enclosure collision ${p.id} / ${m.id}: $volume mm3 at X$x Y$y Z$z A$a door$door; machine bounds '
                        + materia.project.CanonicalJson.write(cache.box(m.component,
                        mp));
                    }
                    verifiedPairs.set(key, true);
                  }
                }
                samples++;
              }
            }
          }
        }
      }
      // Check both leaves and their suspension against stationary shell/track/shoes.
      var leaves = [for (p in panels) if (p.id == "enclosure/door/leaf" || p.id == "enclosure/door/leftLeaf") p],
        doorSweepPairs = 0;
      if (leaves.length != 2) throw "Expected two opposed door leaves";
      var moving = [for (p in panels) if (p.id.startsWith("enclosure/door/right")
        || p.id.startsWith("enclosure/door/left") || p.id == "enclosure/door/leaf") p];
      var movingIds = [for (p in moving) p.id];
      for (step in 0...21) {
        state.setJoint("enclosure/door/slide", shell.layout.stroke * step / 20);
        state.forwardKinematics();
        if (Math.abs(state.joint("enclosure/door/leftSlide") + state.joint("enclosure/door/slide"))
          > 1e-8) {
          throw "Door leaves lost synchronization";
        }
        for (prefix in ["right", "left"]) {
          var channel = [for (p in moving) if (p.id == "enclosure/door/" + prefix + "LowerChannel") p][0];
          var box = cache.box(channel.component, state.worldPose(channel.id)), engaged = false;
          for (p in panels) {
            if (p.id.startsWith("enclosure/door/guide")) {
              var shoe = cache.box(p.component, state.worldPose(p.id)), centre = (shoe.minX + shoe.maxX) / 2;
              if (centre - 3 >= box.minX && centre + 3 <= box.maxX) engaged = true;
            }
          }
          if (!engaged) throw 'Lower guide disengaged from $prefix leaf at sample $step';
        }
        for (leaf in moving) {
          var pose = state.worldPose(leaf.id);
          for (p in panels) {
            if (!movingIds.contains(p.id)) {
              var other = state.worldPose(p.id);
              if (PosedParts.apart(cache.box(leaf.component, pose), cache.box(p.component, other), 0)) continue;
              doorSweepPairs++;
              if (cache.overlap(leaf.component,
                pose, p.component, other) > 0.001) {
                throw 'Door travel ${leaf.id} interferes with ${p.id} at sample $step';
              }
            }
          }
        }
      }
      state.setJoint("enclosure/door/slide", shell.layout.stroke);
      state.forwardKinematics();
      var b = shell.layout.input.loading;
      var corridor = machinekit.component.PartRecordings.evaluate(doc -> doc.boxBetween(b.minX, b.maxX, b.minY, b.maxY,
        b.minZ, b.maxZ));
      for (p in panels) {
        var posed = cache.posed(p.component,
          state.worldPose(p.id)),
          common = corridor.intersect(posed),
          volume = common.volume();
        common.close();
        posed.close();
        if (volume > 0.001) throw 'Loading reservation obstructed by ${p.id}';
      }
      corridor.close();
      for (access in shell.serviceAccess) {
        var accessBounds = access.bounds,
          space = machinekit.component.PartRecordings.evaluate(doc -> doc.boxBetween(accessBounds.minX,
            accessBounds.maxX, accessBounds.minY, accessBounds.maxY,
            accessBounds.minZ, accessBounds.maxZ));
        for (p in panels) {
          if (p.id != "enclosure/" + access.panelId) {
            var solid = cache.posed(p.component,
              state.worldPose(p.id)),
              common = space.intersect(solid),
              volume = common.volume();
            common.close();
            solid.close();
            if (volume > 0.001) throw 'Service opening ${access.panelId} obstructed by ${p.id}';
          }
        }
        space.close();
      }
      var port = new EnclosureCutPanel(600, 800, "steel-2", 0, 0, 0, 400, 100), geometry = port.geometry();
      var expected = (600 * 800 - Math.PI * 2500) * 2;
      if (Math.abs(geometry.volume() - expected) > 0.01) throw "Mist hole not cut through panel";
      geometry.close();
      if (Math.abs(port.massProperties().mass - (expected * 1e-9 * 7850)) > 1e-9) throw "Cut panel mass ignored hole";
      var proxy:Null<machinekit.component.CollisionHullFacet> = machinekit.component.CollisionHullFacet.of(port);
      if (proxy == null || proxy.hulls.length != 4) throw "Cut panel proxy filled its opening";
      var rebuilt = MachineAssembly.decode(assembly.encode(), hobber.HobberComponents.registry());
      if (rebuilt.components().length != parts.length) throw "Enclosure save/reopen lost components";
      cache.close();
      println('Hobber enclosure passed: $samples machine/door samples, $checked exact near-pair checks, loading corridor, port, mass and save/reopen');
      // Export only after acceptance, using the checked fit rather than sizing against a different model.
      var scene = HobberScenePresentation.build(assembly,
        fitted.machine, shell.layout.stroke),
        root = std.fs.Files.workingDirectory().toString();
      while (!std.fs.Files.metadata(root
        + "/machines/flexspline-hobber/machine/FlexsplineHobber.hx").isOk()) {
        root =
          ({var _p = std.fs.Path.of(root).parent();
        _p?.toString() ?? "";
        });
      }
      var out = root + "/machines/flexspline-hobber/build/enclosure";
      std.fs.Files.createDirectory(({var _p = std.fs.Path.of(out).parent();
      _p?.toString() ?? "";
      })).unwrap();
      std.fs.Files.createDirectory(out).unwrap();
      std.fs.Files.write(out + "/hobber.mtrg", materia.project.SceneArtifact.encode(scene)).unwrap();
      var cuts = ["part,width_mm,depth_mm,thickness_mm,construction"];
      for (p in tray) {
        var panel = cast(p.component, machinekit.enclosure.EnclosurePanel);
        cuts.push([
          p.id,
          '${panel.width}',
          '${panel.height}',
          '${panel.construction.thicknessMm()}',
          panel.construction.id
        ].join(","));
      }
      std.fs.Files.writeText(out + "/tray-cut-list.csv", cuts.join("\n") + "\n").unwrap();
      std.fs.Files.writeText(out + "/guard-checks.json",
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(guardReport), "  ")).unwrap();
      std.fs.Files.writeText(out + "/layout.json",
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(fitted.report), "  ")).unwrap();
      std.fs.Files.writeText(out + "/checks.json",
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
          samples: samples,
          exactNearPairs: checked,
          doorTravelSamples: 21,
          doorSweepPairs: doorSweepPairs,
          lowerGuidesEngaged: true,
          baseSupports: 4,
          traySupports: 4,
          trayPieces: 6,
          trayClamps: 10,
          bayLidSamples: baySamples,
          clampMachineClear: true,
          trayLiftClearanceMm: 25,
          trayConstructionClear: true,
          trayStackMm: [4, 2, 13, 11],
          frameSupportContacts: true,
          traySupportContacts: true,
          loadingCorridorClear: true,
          saveReopen: true
        }),
        "  ")).unwrap();
    } catch (error:Exception) {
      cache.close();
      throw error;
    }
  }
}
