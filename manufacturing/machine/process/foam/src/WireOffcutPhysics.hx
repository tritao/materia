package materia.machine.process.foam;

import materia.machine.process.foam.WireCuttingStock.WireStock;
import materia.machine.process.foam.WireCuttingStock.WireStockPose;
import materia.machine.process.foam.WireCuttingStock.WireStockSplit;
import materia.process.session.SimulatedTools.GripObject;
import materia.project.scene.ProjectSceneId;
import materia.sim.BodyState;
import materia.sim.SimFrame;
import materia.sim.SimObject;
import materia.sim.SimObjectConfiguration;
import materia.sim.SimSession;
import std.collections.ReadonlyArray;

internal class WireMaterialBody {

  public function new(public final piece:WireStock, public final body:SimObject, public final owned:Bool,
      public var configuration:SimObjectConfiguration,
      public var hulls:Null<Array<Array<Float>>>, public var revision:Int) {}
}

private class WireOriginalBody {
  public var modified:Bool = false;

  public function new(public final occurrence:String, public final body:SimObject) {}
}

/**
 * Owner-side material/physics publication. Each published native cut batch
 * updates collision and mass; disconnected material gets independent bodies.
 * No tick runs between candidate creation, root replacement and material
 * commit. Failed preparation leaves current ownership and root identity intact.
 */
class WireOffcutPhysics {
  final roots:Array<WireOriginalBody> = [];
  var entries:Array<WireMaterialBody> = [];
  public private(set) var splitCount:Int = 0;
  public private(set) var reconfigurationCount:Int = 0;

  public function new(final cutting:WireCuttingStock, final session:SimSession, objects:Array<GripObject>) {
    for (piece in cutting.stocks) {
      final matches = [for (object in objects) if (object.id == ProjectSceneId.of(piece.occurrence)) object.object];
      if (matches.length != 1) throw 'Wire stock "${piece.occurrence}" needs one native source body';
      for (root in roots) {
        if (root.body == matches[0])
          throw "Wire material sources must have distinct native bodies";
      }
      roots.push(WireOriginalBody(piece.occurrence, matches[0]));
    }
    bindOriginals();
  }

  function bindOriginals():Void {
    entries = [];
    for (piece in cutting.stocks) {
      var found:Null<SimObject> = null;
      for (root in roots) {
        if (root.occurrence == piece.occurrence) found = root.body;
      }
      if (found == null) throw "Wire reset lost a native source body";
      entries.push(WireMaterialBody(piece, found, false, found.initialConfiguration, null, -1));
    }
  }

  /** Owner only, or inspect after its playback thread stops. */
  public function bodies():Array<{piece:WireStock, body:SimObject}>
    return [for (entry in entries) {piece: entry.piece, body: entry.body}];

  function record(piece:WireStock):WireMaterialBody {
    for (entry in entries) {
      if (entry.piece == piece) return entry;
    }
    throw "Wire material has no published native body";
  }

  /** Follow actual bodies before observing the next measured wire slab. */
  public function syncPoses():Void {
    // Between owner ticks no body can advance. Direct owner-side observation
    // avoids copying the whole machine frame for every wire observation.
    for (entry in entries) {
      final pose = session.objectPose(entry.body);
      entry.piece.setBodyPose([pose.x, pose.y, pose.z], [pose.qx, pose.qy, pose.qz, pose.qw]);
    }
  }

  public function presentationPoses(frame:SimFrame):Array<WireStockPose> {
    return [for (piece in cutting.stocks) {
      final pose = frame.objectPose(record(piece).body);
      {
        position: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      };
    }];
  }

  function markModified(body:SimObject):Void {
    for (root in roots) {
      if (root.body == body) root.modified = true;
    }
  }

  public function update():Void {
    for (source in cutting.stocks.copy()) {
      final entry = record(source);
      if (entry.revision == source.materialRevision) continue;
      // Stop releases native hosting but retains the clock and active servo
      // epochs. The application's next step reacquires the changed world.
      session.stop();
      var cachedDescriptions:Null<Array<SimObjectConfiguration>> = null;
      var cachedHulls:Null<Array<Array<Array<Float>>>> = null;
      final split = cutting.prepareSplit(source, parts -> {
        final simulated = WireOffcutSlicer.carryLight(parts);
        if (simulated.length == 1) return simulated;
        final resolved = WireOffcutSlicer.separatedHullsForSplit(parts);
        if (resolved.groups.length == parts.length) {
          if (simulated.length != parts.length) return simulated;
          final descriptions = [
            for (i in 0...parts.length)
              WireOffcutSlicer.configurationFromHulls(parts[i], entry.configuration, resolved.hulls[i])
          ];
          final groups = WireOffcutSlicer.separationGroups(descriptions);
          if (groups.length == parts.length) {
            cachedDescriptions = descriptions;
            cachedHulls = resolved.hulls;
          }
          return groups;
        }
        return resolved.groups;
      });
      if (split == null) {
        var next:SimObjectConfiguration;
        var nextHulls:Null<Array<Array<Float>>> = null;
        if (entries.length == 1) {
          next = WireOffcutSlicer.configuration(cutting, source, entry.configuration, null, true);
        } else {
          final others = [for (other in entries) if (other != entry) other];
          nextHulls = WireOffcutSlicer.compactAgainstOthers(WireOffcutSlicer.extractPrisms(source), others, source);
          next = WireOffcutSlicer.configurationFromHulls(source, entry.configuration, nextHulls);
        }
        next.restore(entry.body);
        entry.configuration = next;
        entry.hulls = nextHulls;
        entry.revision = source.materialRevision;
        markModified(entry.body);
        reconfigurationCount++;
      } else {
        publishSplit(entry, split, cachedDescriptions, cachedHulls);
      }
    }
  }

  function publishSplit(entry:WireMaterialBody, split:WireStockSplit,
      ?precomputed:Array<SimObjectConfiguration>,
      ?precomputedHulls:Array<Array<Array<Float>>>):Void {
    final parts = split.parts;
    final next:Array<WireMaterialBody> = [];
    final created:Array<SimObject> = [];
    var changed = false;
    final old = entry.configuration;
    var chosen = 0;
    try {
      chosen = WireOffcutSlicer.primary(parts);
      var partHulls = precomputedHulls != null && precomputedHulls.length == parts.length
        ? precomputedHulls : null;
      var descriptions = precomputed != null && precomputed.length == parts.length ? precomputed : null;
      if (descriptions == null) {
        final resolved = WireOffcutSlicer.separatedHullsForSplit(parts);
        if (resolved.groups.length != parts.length)
          throw "Wire component collision envelopes have no certified physical gap";
        partHulls = resolved.hulls;
        descriptions = [
          for (i in 0...parts.length) WireOffcutSlicer.configurationFromHulls(parts[i], old, partHulls[i])
        ];
        if (!WireOffcutSlicer.separated(descriptions))
          throw "Wire component collision envelopes have no certified physical gap";
      }
      final frame = session.capture();
      var state:BodyState;
      {
        defer frame.dispose();
        state = frame.bodyState(session.objectBody(entry.body));
      }
      // Replace the root body with its narrower retained component BEFORE
      // creating sibling offcut bodies, so no sibling is momentarily submerged
      // inside the unsplit parent hull during native model rebuild.
      descriptions[chosen].restore(entry.body);
      changed = true;
      for (i in 0...parts.length) {
        var body = entry.body;
        if (i != chosen) {
          body = descriptions[i].create(session, state.pose);
          created.push(body);
          session.setObjectVelocity(body,
            [state.linearVelocityX, state.linearVelocityY, state.linearVelocityZ],
            [state.angularVelocityX, state.angularVelocityY, state.angularVelocityZ]);
        }
        next.push(WireMaterialBody(parts[i], body, i == chosen ? entry.owned : true, descriptions[i],
          partHulls != null ? partHulls[i] : null, parts[i].materialRevision));
      }
      cutting.commitSplit(split);
    } catch (error:Exception) {
      if (!split.committed) {
        if (changed) old.restore(entry.body);
        for (body in created) body.dispose();
        split.dispose();
        throw error;
      }
      // Acceptance is the material commit point. If retirement fails after it,
      // preserve the already-published matching bodies instead of undoing them.
      install(entry, next);
      split.dispose();
      throw error;
    }
    install(entry, next);
    split.dispose();
  }

  function install(previous:WireMaterialBody, next:Array<WireMaterialBody>):Void {
    final index = entries.indexOf(previous);
    entries.splice(index, 1);
    for (i in 0...next.length) entries.insert(index + i, next[i]);
    markModified(previous.body);
    splitCount++;
    reconfigurationCount++;
  }

  /** Called while stopped, before native session reset or destruction. */
  public function restoreOriginals():Void {
    session.stop();
    for (entry in entries) {
      if (entry.owned) entry.body.dispose();
    }
    entries = [for (entry in entries) if (!entry.owned) entry];
    for (root in roots) {
      if (root.modified) {
        root.body.initialConfiguration.restore(root.body);
        root.modified = false;
      }
    }
  }

  /** Material reset has recreated the original source pieces. */
  public function reset():Void {
    bindOriginals();
    splitCount = 0;
    reconfigurationCount = 0;
  }
}
