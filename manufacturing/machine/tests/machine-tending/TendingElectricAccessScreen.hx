import TendingElectricAccessSupport.AccessBody;
import TendingElectricAccessSupport.AccessHit;
import TendingElectricAccessSupport.AccessResult;
import TendingElectricAccessSupport.AccessStation;
import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.robotics.CobotArm;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.Manipulator;
import std.bytes.Bytes;

/** Inputs for geometric screening and bounded IK route sampling. */
typedef TendingElectricAccessScreenRequest = {
  var profile:String;
  var directory:String;
  var setback:Float;
  var sides:Array<String>;
  var stations:Array<AccessStation>;
  var priorRows:Array<TendingAccessRow>;
  var results:Array<AccessResult>;
  var cell:EnclosedBenchMill;
  var arm:CobotArm;
  var layout:TendingReach.TendingReachResult;
  var reference:{offset:Array<Float>, flange:Array<Float>, grasp:Array<Float>};
  var toolBytes:Bytes;
  var fixtureScene:SceneArtifactData;
  var fs:AssemblyState;
  var armScene:SceneArtifactData;
  var armState:AssemblyState;
  var manipulator:Manipulator;
  var tool:SceneArtifactData;
  var ts:AssemblyState;
  var exact:Null<TendingExactCad>;
  var world:NativeCollisionWorld;
  var toolBody:Int;
  var armBodies:Array<AccessBody>;
  var fixturePoses:(AccessStation) -> Void;
  var toolPose:(AssemblyFrame, Float) -> Void;
  var setActiveSide:(String) -> Void;
  var hits:(AccessStation, String, Bool) -> Array<AccessHit>;
}

/** Geometric screening and bounded IK route sampling for `TendingElectricAccess`. */
class TendingElectricAccessScreen {
  public static function run(req:TendingElectricAccessScreenRequest):Bool {
    final profile = req.profile;
    final directory = req.directory;
    final setback = req.setback;
    final sides = req.sides;
    final stations = req.stations;
    final priorRows = req.priorRows;
    final results = req.results;
    final cell = req.cell;
    final arm = req.arm;
    final layout = req.layout;
    final reference = req.reference;
    final toolBytes = req.toolBytes;
    final fixtureScene = req.fixtureScene;
    final fs = req.fs;
    final armScene = req.armScene;
    final armState = req.armState;
    final manipulator = req.manipulator;
    final tool = req.tool;
    final ts = req.ts;
    final exact = req.exact;
    final world = req.world;
    final toolBody = req.toolBody;
    final armBodies = req.armBodies;
    final fixturePoses = req.fixturePoses;
    final toolPose = req.toolPose;
    final setActiveSide = req.setActiveSide;
    final hits = req.hits;
    for (station in stations) {
      fixturePoses(station);
      for (side in sides) {
        for (heading in 0...4) {
          setActiveSide(side);
          final blankLocal = TendingStockDatum.local(reference, profile);
          final blankInTool = AssemblyFrames.compose(ts.worldPose(side + "-blank-60"), blankLocal);
          final desiredBlank = AssemblyFrames.compose(station.pose,
            TendingElectricAccessSupport.yaw(heading * Math.PI / 2));
          final wrist = AssemblyFrames.compose(desiredBlank, AssemblyFrames.inverse(blankInTool));
          // Independent mesh/unit check: both profiles must still place a flat
          // 60 x 60 x 20 mm blank on the station's bottom datum.
          final stockMesh = TendingElectricAccessSupport.find(tool, side + "-blank-60");
          final stockPose = AssemblyFrames.compose(wrist, ts.worldPose(side + "-blank-60"));
          final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
          final hi = [
            Math.NEGATIVE_INFINITY,
            Math.NEGATIVE_INFINITY,
            Math.NEGATIVE_INFINITY
          ];
          for (i in 0...stockMesh.vertexCount) {
            final p = AssemblyFrames.transformPoint(stockPose,
              stockMesh.vertices.getDouble(i * 24),
              stockMesh.vertices.getDouble(i * 24 + 8),
              stockMesh.vertices.getDouble(i * 24 + 16));
            lo[0] = Math.min(lo[0], p.x);
            lo[1] = Math.min(lo[1], p.y);
            lo[2] = Math.min(lo[2], p.z);
            hi[0] = Math.max(hi[0], p.x);
            hi[1] = Math.max(hi[1], p.y);
            hi[2] = Math.max(hi[2], p.z);
          }
          final expectedLow = [station.pose.x - 30, station.pose.y - 30, station.pose.z];
          final expectedHigh = [station.pose.x + 30, station.pose.y + 30, station.pose.z + 20];
          for (i in 0...3) {
            if (Math.abs(lo[i] - expectedLow[i]) > 0.001
              || Math.abs(hi[i] - expectedHigh[i]) > 0.001) {
              throw "Stock mesh/target frames or units disagree";
            }
          }
          var resultHits:Array<AccessHit> = [];
          var resultSamples = 0;
          var resultPath:Array<AssemblyFrame> = [];
          toolPose(wrist, 17);
          resultHits = hits(station, side, true);
          resultSamples++;
          if (resultHits.length == 0) {
            toolPose(wrist, 25);
            resultHits = hits(station, side, true);
            resultSamples++;
          }
          if (resultHits.length == 0) {
            resultPath = TendingElectricAccessSupport.route(wrist, station, tool, ts, cell, side);
            if (resultPath.length == 0) {
              resultHits = [{
                first: "screen/complete-tool-envelope",
                second: "cell/door-aperture",
                distanceMm: 0
              }];
            }
            for (opening in [17.0, 25.0]) {
              for (i in 0...resultPath.length) {
                toolPose(resultPath[i], opening);
                final found = hits(station, side, TendingElectricAccessSupport.nearSeat(resultPath[i], wrist));
                resultSamples++;
                if (found.length > 0) {
                  resultHits = found;
                  break;
                }
              }
              if (resultHits.length > 0) break;
            }
          }
          final result:AccessResult = {
            profile: profile,
            station: station.id,
            side: side,
            yawDegrees: heading * 90,
            geometricClear: resultHits.length == 0,
            ikStatus: "not attempted",
            samples: resultSamples,
            hits: resultHits,
            q: [],
            routeQ: [],
            wrist: wrist,
            path: resultPath,
            blockedAt: null,
            openingAtSnapshot: 17,
            geometryHits: resultHits.copy()
          };
          results.push(result);
        }
      }
      final clear = [for (r in results) if (r.profile == profile
        && r.station == station.id && r.geometricClear) r].length;
      TendingElectricAccessSupport.progress('Geometry $profile/${station.id}: $clear of ${sides.length*4} headings clear');
    }
    if (std.process.Environment.arguments().contains("--geometry-only")) {
      for (j in 0...6) armState.setJoint("j" + (j + 1), layout.parkPose[j]);
      final parked = AssemblyFrames.compose(layout.armPlacement, armState.worldPose("toolFlange"));
      toolPose(parked, 17);
      TendingElectricAccessSupport.snapshot({
        path: directory + "/layout.mtrg",
        fixtures: fixtureScene,
        fs: fs,
        arm: armScene,
        armState: armState,
        placement: layout.armPlacement,
        tool: tool,
        ts: ts,
        wrist: parked,
        hits: [],
        includeArm: true,
        hidden: null
      });
      std.fs.Files.writeText(directory + "/geometry-report.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          status: "Tool/fixture screen only; no IK or arm motion approval",
          traySetbackMm: setback,
          results: results
        }),
        "  ")).unwrap();
      exact?.close();
      world.dispose();
      return true;
    }
    // Bounded IK and arm/environment checks on the clearest heading at each station.
    // Failures do not trigger placement search or rewrite the pneumatic certificate.
    for (station in stations) {
      for (side in sides) {
        final candidates =
          [for (r in results) if (r.profile == profile && r.station == station.id && r.side == side) r];
        candidates.sort((a, b) -> std.Comparison.compare(a.hits.length, b.hits.length));
        var selected = candidates[0];
        setActiveSide(side);
        fixturePoses(station);
        for (body in armBodies) {
          world.setBodyStatic(body.body, false);
          world.setBodyRule(toolBody, body.body, Check, Allowed);
        }
        final seeds:Array<Array<Float>> = [];
        final wanted = if (station.id
          == "vise-seat") "vise" else if (station.id == "vise-load") "vise-load" else station.id.split("Tray").join("");
        for (pose in layout.poses) {
          if (pose.name == wanted) seeds.push(pose.position);
        }
        final preferredRows = priorRows.copy();
        preferredRows.reverse();
        for (previous in preferredRows) {
          if (previous.profile == profile
            && previous.station == station.id && previous.side == side) {
            if (previous.q.length == 6 && previous.ikStatus != "not attempted") seeds.unshift(previous.q.copy());
          }
        }
        seeds.push(arm.ready());
        final alternative = arm.ready();
        alternative[0] = Math.PI;
        seeds.push(alternative);
        final elbow = arm.ready();
        for (j in 1...5) elbow[j] = -elbow[j];
        seeds.push(elbow);
        final elbowBack = elbow.copy();
        elbowBack[0] = Math.PI;
        seeds.push(elbowBack);
        if (std.process.Environment.arguments().contains("--extended-ik-seeds")) {
          final relative = TendingElectricAccessSupport.metric(layout.armPlacement)
            .inverse()
            .compose(TendingElectricAccessSupport.metric(candidates[0].wrist));
          final bearing = Math.atan2(relative.translation().y, relative.translation().x);
          for (base in [bearing, bearing + Math.PI]) {
            for (shoulder in [-Math.PI / 2, 0.0, Math.PI / 2]) {
              for (elbowAngle in [
                -Math.PI / 2,
                Math.PI / 2
              ]) {
                for (roll in [
                  -Math.PI / 2,
                  Math.PI / 2
                ]) {
                  for (pitch in [
                    -Math.PI / 2,
                    Math.PI / 2
                  ]) {
                    seeds.push([
                      Math.atan2(Math.sin(base), Math.cos(base)),
                      shoulder,
                      elbowAngle,
                      roll,
                      pitch,
                      0.0
                    ]);
                  }
                }
              }
            }
          }
        }
        var seed = seeds[0];
        var solved = false;
        var bestHitCount = 1000000;
        // A fixture-clear heading may still fold the forearm through the tool.
        // Explore all headings before accepting a colliding endpoint from one seed.
        for (candidate in candidates) {
          if (bestHitCount == 0) break;
          final endpointSeeds = seeds.copy();
          var branchSeedsAdded = false;
          for (initial in endpointSeeds) {
            final target = TendingElectricAccessSupport.metric(layout.armPlacement)
              .inverse()
              .compose(TendingElectricAccessSupport.metric(candidate.wrist));
            final solution = manipulator.solve(target, initial, IkOptions(0.0000001, 0.000001, 200).reaching());
            if (!solution.converged) continue;
            for (j in 0...6) armState.setJoint("j" + (j + 1), solution.q[j]);
            final mounted = AssemblyFrames.compose(layout.armPlacement, armState.worldPose("toolFlange"));
            for (body in armBodies) {
              world.setBodyPose(body.body,
                TendingElectricAccessSupport.cp(AssemblyFrames.compose(layout.armPlacement,
                armState.worldPose(body.id))));
            }
            toolPose(mounted, 17);
            final count = hits(station, side, true).length;
            if (count > 0 && !branchSeedsAdded) {
              branchSeedsAdded = true;
              final mirror = solution.q.copy();
              mirror[1] += mirror[2];
              mirror[3] += mirror[2];
              mirror[2] = -mirror[2];
              endpointSeeds.push(mirror);
              final wristFlip = solution.q.copy();
              wristFlip[3] += Math.PI;
              wristFlip[4] = -wristFlip[4];
              wristFlip[5] += Math.PI;
              endpointSeeds.push(wristFlip);
              final both = mirror.copy();
              both[3] += Math.PI;
              both[4] = -both[4];
              both[5] += Math.PI;
              endpointSeeds.push(both);
            }
            if (count < bestHitCount) {
              selected = candidate;
              seed = solution.q;
              solved = true;
              bestHitCount = count;
            }
            if (count == 0) break;
          }
        }
        final selectedIndex = results.indexOf(selected);
        if (solved) {
          selected = {
            profile: selected.profile,
            station: selected.station,
            side: selected.side,
            yawDegrees: selected.yawDegrees,
            geometricClear: selected.geometricClear,
            ikStatus: "endpoint solved",
            samples: selected.samples,
            hits: selected.hits,
            q: seed,
            routeQ: selected.routeQ,
            wrist: selected.wrist,
            path: selected.path,
            blockedAt: selected.blockedAt,
            openingAtSnapshot: selected.openingAtSnapshot,
            geometryHits: selected.geometryHits
          };
          for (i in 0...6) armState.setJoint("j" + (i + 1), seed[i]);
          final actual = AssemblyFrames.compose(layout.armPlacement, armState.worldPose("toolFlange"));
          final dx = actual.x - selected.wrist.x;
          final dy = actual.y - selected.wrist.y;
          final dz = actual.z - selected.wrist.z;
          final dot = Math.abs(actual.qx * selected.wrist.qx
            + actual.qy * selected.wrist.qy + actual.qz * selected.wrist.qz + actual.qw * selected.wrist.qw);
          if (Math.sqrt(dx * dx + dy * dy + dz * dz) > 0.06 || 2 * Math.acos(Math.min(1,
            dot)) > 0.0003) {
            throw "IK/assembly flange position or orientation disagree";
          }
          for (body in armBodies) {
            world.setBodyPose(body.body,
              TendingElectricAccessSupport.cp(AssemblyFrames.compose(layout.armPlacement,
              armState.worldPose(body.id))));
          }
          toolPose(actual, 17);
          final checked = hits(station, side, true);
          if (checked.length > 0) {
            selected = {
              profile: selected.profile,
              station: selected.station,
              side: selected.side,
              yawDegrees: selected.yawDegrees,
              geometricClear: false,
              ikStatus: "endpoint solved; conservative clearance flag",
              samples: selected.samples,
              hits: checked,
              q: selected.q,
              routeQ: selected.routeQ,
              wrist: selected.wrist,
              path: selected.path,
              blockedAt: selected.blockedAt,
              openingAtSnapshot: selected.openingAtSnapshot,
              geometryHits: selected.geometryHits
            };
          }
          if (selected.geometricClear && selected.path.length > 0) {
            final template:AccessResult = TendingElectricAccessSupport.copyResult(selected);
            final endSeeds = [selected.q.copy()];
            // A clear endpoint does not establish a clear approach. Test the other
            // bounded elbow/base seeds too, deduplicating the resulting joint branches.
            final routeInitials = seeds.copy();
            if (station.vise) {
              final mirror = selected.q.copy();
              mirror[1] += mirror[2];
              mirror[3] += mirror[2];
              mirror[2] = -mirror[2];
              routeInitials.unshift(mirror);
            }
            var bestProgress = -1;
            var seedIndex = 0;
            var initialIndex = 0;
            while (seedIndex < endSeeds.length || (station.vise && initialIndex < routeInitials.length)) {
              if (seedIndex >= endSeeds.length) {
                final initial = routeInitials[initialIndex++];
                final solution = manipulator.solve(TendingElectricAccessSupport.metric(layout.armPlacement)
                  .inverse()
                  .compose(TendingElectricAccessSupport.metric(selected.wrist)),
                  initial,
                  IkOptions(0.0000001, 0.000001, 200).reaching());
                if (!solution.converged) continue;
                var duplicate = false;
                for (existing in endSeeds) {
                  var difference = 0.0;
                  for (j in 0...6) {
                    difference = Math.max(difference,
                      Math.abs(Math.atan2(Math.sin(existing[j] - solution.q[j]),
                      Math.cos(existing[j] - solution.q[j]))));
                  }
                  if (difference < 0.01) duplicate = true;
                }
                if (duplicate) continue;
                endSeeds.push(solution.q.copy());
              }
              final endSeed = endSeeds[seedIndex++];
              var trialHits:Array<AccessHit> = [];
              var trialQ = endSeed.copy();
              final trialRouteQ:Array<Array<Float>> = [];
              var trialIkStatus = template.ikStatus;
              var trialSamples = template.samples;
              var trialGeometricClear = template.geometricClear;
              var trialBlockedAt = template.blockedAt;
              var trialOpeningAtSnapshot = template.openingAtSnapshot;
              seed = endSeed.copy();
              if (seedIndex == 1) {
                for (previous in priorRows) {
                  if (previous.profile == profile
                    && previous.station == station.id && previous.side == side
                    && previous.yawDegrees == template.yawDegrees) {
                    final savedRoute = previous.routeQ;
                    if (savedRoute != null && savedRoute.length > 0) {
                      seed = savedRoute[0].copy();
                      break;
                    }
                  }
                }
              }
              var routeClear = true;
              var progressIndex = -1;
              for (i in 0...template.path.length) {
                progressIndex = i;
                final target = TendingElectricAccessSupport.metric(layout.armPlacement)
                  .inverse()
                  .compose(TendingElectricAccessSupport.metric(template.path[i]));
                final solution = manipulator.solve(target, seed, IkOptions(0.0000001, 0.000001, 200).reaching());
                if (!solution.converged) {
                  trialIkStatus = 'no route IK at sample $i';
                  routeClear = false;
                  break;
                }
                var jump = 0.0;
                for (j in 0...6) jump = Math.max(jump, Math.abs(solution.q[j] - seed[j]));
                if (i > 0 && jump > 0.35) {
                  trialIkStatus = 'joint branch jump at sample $i';
                  routeClear = false;
                  break;
                }
                seed = solution.q;
                trialRouteQ.push(seed.copy());
                for (j in 0...6) armState.setJoint("j" + (j + 1), seed[j]);
                final mounted = AssemblyFrames.compose(layout.armPlacement, armState.worldPose("toolFlange"));
                for (body in armBodies) {
                  world.setBodyPose(body.body,
                    TendingElectricAccessSupport.cp(AssemblyFrames.compose(layout.armPlacement,
                    armState.worldPose(body.id))));
                }
                for (opening in [17.0, 25.0]) {
                  toolPose(mounted, opening);
                  final found = hits(station, side, TendingElectricAccessSupport.nearSeat(mounted, template.wrist));
                  trialSamples++;
                  if (found.length > 0) {
                    trialHits = found;
                    trialGeometricClear = false;
                    trialIkStatus = 'conservative clearance flag at route sample $i';
                    trialBlockedAt = mounted;
                    trialOpeningAtSnapshot = opening;
                    trialQ = seed;
                    routeClear = false;
                    break;
                  }
                }
                if (!routeClear) break;
              }
              if (routeClear) {
                trialIkStatus = "sampled route solved and clear";
                trialQ = seed.copy();
              }
              if (routeClear || progressIndex > bestProgress) {
                selected = {
                  profile: template.profile,
                  station: template.station,
                  side: template.side,
                  yawDegrees: template.yawDegrees,
                  geometricClear: trialGeometricClear,
                  ikStatus: trialIkStatus,
                  samples: trialSamples,
                  hits: trialHits,
                  q: trialQ,
                  routeQ: trialRouteQ,
                  wrist: template.wrist,
                  path: template.path,
                  blockedAt: trialBlockedAt,
                  openingAtSnapshot: trialOpeningAtSnapshot,
                  geometryHits: template.geometryHits
                };
                bestProgress = progressIndex;
              }
              if (routeClear) break;
              if (station.vise)
                TendingElectricAccessSupport.progress('Vise route posture rejected at sample $progressIndex');
            }
          }
        } else {
          selected = {
            profile: selected.profile,
            station: selected.station,
            side: selected.side,
            yawDegrees: selected.yawDegrees,
            geometricClear: selected.geometricClear,
            ikStatus: "no endpoint IK found within bounded seeds",
            samples: selected.samples,
            hits: selected.hits,
            q: selected.q,
            routeQ: selected.routeQ,
            wrist: selected.wrist,
            path: selected.path,
            blockedAt: selected.blockedAt,
            openingAtSnapshot: selected.openingAtSnapshot,
            geometryHits: selected.geometryHits
          };
        }
        results[selectedIndex] = selected;
        if (station.vise || station.id == "infeedTray-0-0") {
          var wrist = selected.wrist;
          if (solved) {
            for (j in 0...6) armState.setJoint("j" + (j + 1), selected.q[j]);
            wrist = AssemblyFrames.compose(layout.armPlacement, armState.worldPose("toolFlange"));
          }
          toolPose(wrist, selected.openingAtSnapshot);
          TendingElectricAccessSupport.snapshot({
            path: directory + "/" + profile + "-" + station.id + "-" + side + ".mtrg",
            fixtures: fixtureScene,
            fs: fs,
            arm: armScene,
            armState: armState,
            placement: layout.armPlacement,
            tool: tool,
            ts: ts,
            wrist: wrist,
            hits: selected.hits,
            includeArm: solved,
            hidden: station.blank
          });
        }
        for (body in armBodies) {
          world.setBodyStatic(body.body, true);
          world.setBodyRule(toolBody, body.body, Allow, Allowed);
        }
        std.fs.Files.writeText(directory + "/progress.json",
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
            status: "partial sampled study; proposals only",
            traySetbackMm: setback,
            results: results
          }),
          "  ")).unwrap();
        TendingElectricAccessSupport.progress('$profile ${station.id}/$side: ${selected.geometricClear ? "geometry clear" : selected.hits.length+" conservative clearance flags"}; ${selected.ikStatus}');
      }
    }
    if (exact != null) {
      std.fs.Files.writeText(directory + "/exact-vise-checks.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          toolSha256: TendingElectricAccessSupport.digest(toolBytes),
          sources: exact.sources,
          checks: exact.checks
        }),
        "  ")).unwrap();
      exact.close();
    }
    world.dispose();
    return false;
  }
}
