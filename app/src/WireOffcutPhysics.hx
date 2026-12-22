package app;

import app.WireCuttingStock.WireStock;
import app.WireCuttingStock.WireStockPose;
import app.WireCuttingStock.WireStockSplit;
import nativekit.sim.BodyState;
import nativekit.sim.SimFrame;
import nativekit.sim.SimInertialProperties;
import nativekit.sim.SimObject;
import nativekit.sim.SimObjectConfiguration;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import processkit.session.SimulatedTools.GripObject;
import stockkit.StockAxis;

private typedef WireMaterialBody = {
  final piece:WireStock;
  final body:SimObject;
  final owned:Bool;
  var configuration:SimObjectConfiguration;
  var revision:Int;
}

private typedef WireOriginalBody = {
  final occurrence:String;
  final body:SimObject;
  var modified:Bool;
}

/**
 * Owner-side material/physics publication. Each published native cut batch
 * updates collision and mass; disconnected material gets independent bodies.
 * No tick runs between candidate creation, root replacement and material
 * commit. Failed preparation leaves current ownership and root identity intact.
 */
class WireOffcutPhysics {
  /**
   * Raw double-precision vertex payload for one authored collision shape.
   * This resource limit does not change the enclosure's geometric bound.
   */
  static inline final MAX_BODY_VERTEX_BYTES = 16 * 1024 * 1024;
  final cutting:WireCuttingStock;
  final session:SimSession;
  final roots:Array<WireOriginalBody> = [];
  var entries:Array<WireMaterialBody> = [];
  public var splitCount(default, null):Int = 0;
  public var reconfigurationCount(default, null):Int = 0;

  public function new(cutting:WireCuttingStock, session:SimSession, objects:Array<GripObject>) {
    this.cutting = cutting;
    this.session = session;
    for (piece in cutting.stocks) {
      var matches = [for (object in objects) if (object.id == "project:" + piece.occurrence) object.object];
      if (matches.length != 1) throw 'Wire stock "${piece.occurrence}" needs one native source body';
      for (root in roots) if (root.body == matches[0])
        throw "Wire material sources must have distinct native bodies";
      roots.push({occurrence: piece.occurrence, body: matches[0], modified: false});
    }
    bindOriginals();
  }

  function bindOriginals():Void {
    entries = [];
    for (piece in cutting.stocks) {
      var found:Null<SimObject> = null;
      for (root in roots) if (root.occurrence == piece.occurrence) found = root.body;
      if (found == null) throw "Wire reset lost a native source body";
      entries.push({piece: piece, body: found, owned: false, configuration: found.initialConfiguration, revision: -1});
    }
  }

  /** Owner only, or inspect after its playback thread stops. */
  public function bodies():Array<{piece:WireStock, body:SimObject}>
    return [for (entry in entries) {piece: entry.piece, body: entry.body}];

  function record(piece:WireStock):WireMaterialBody {
    for (entry in entries) if (entry.piece == piece) return entry;
    throw "Wire material has no published native body";
  }

  /** Follow actual bodies before observing the next measured wire slab. */
  public function syncPoses():Void {
    // Between owner ticks no body can advance. Direct owner-side observation
    // avoids copying the whole machine frame for every wire observation.
    for (entry in entries) {
      var pose = session.objectPose(entry.body);
      entry.piece.setBodyPose([pose.x, pose.y, pose.z], [pose.qx, pose.qy, pose.qz, pose.qw]);
    }
  }

  public function presentationPoses(frame:SimFrame):Array<WireStockPose> {
    return [for (piece in cutting.stocks) {
      var pose = frame.objectPose(record(piece).body);
      {
        position:[pose.x, pose.y, pose.z], rotation:[pose.qx, pose.qy, pose.qz, pose.qw]
      };
    }];
  }

  function configuration(piece:WireStock, previous:SimObjectConfiguration, ?expansion:Float):SimObjectConfiguration {
    var material = piece.stock, mass = material.massProperties(piece.density);
    if (!(mass.mass > 0)) throw "Wire material with no represented volume cannot become a physical body";
    var maxBoxes = (MAX_BODY_VERTEX_BYTES / (8 * 3 * 8)).toInt();
    var enclosure = material.materialBoxes(expansion == null ? material.lattice.spacing / 4 : expansion,
      maxBoxes, WireCuttingStock.materialWork(material));
    var hulls = [for (box in enclosure.boxes) {
      var vertices:Array<Float> = [];
      for (z in [box.min.z, box.max.z]) for (y in [box.min.y, box.max.y]) for (x in [box.min.x, box.max.x])
        vertices = vertices.concat([x, y, z]);
      vertices;
    }];
    return previous.freeBody(SimShape.compoundConvex(hulls), mass.mass,
      new SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
  }

  /**
   * Candidates still share a material frame. Certify their actual compound
   * boxes, rather than an enclosing hull that bridges the kerf.
   */
  static function separationGroups(descriptions:Array<SimObjectConfiguration>):Array<Array<Int>> {
    var boxes = [for (description in descriptions) {
      var vertices = description.shape.convexVertices(), offset = 0;
      [for (count in description.shape.convexPieceCounts()) {
        var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (i in 0...count) {
          var axis = i % 3, value = vertices[offset + i];
          low[axis] = Math.min(low[axis], value);
          high[axis] = Math.max(high[axis], value);
        }
        offset += count;
        {
          low:low, high:high
        };
      }];
    }];
    var parent = [for (i in 0...boxes.length) i];
    function root(id:Int):Int {
      while (parent[id] != id) {
        parent[id] = parent[parent[id]];
        id = parent[id];
      }
      return id;
    }
    for (a in 0...boxes.length) for (b in a + 1...boxes.length) {
      var firstRoot = root(a), secondRoot = root(b);
      if (firstRoot == secondRoot) continue;
      var contact = false;
      for (first in boxes[a]) for (second in boxes[b]) {
        var gap = false;
        for (axis in 0...3) if (first.high[axis] < second.low[axis] || second.high[axis] < first.low[axis]) gap = true;
        if (!gap) contact = true;
      }
      if (contact) parent[firstRoot > secondRoot ? firstRoot : secondRoot] = firstRoot < secondRoot
        ? firstRoot : secondRoot;
    }
    var groups:Array<Array<Int>> = [], byRoot:Map<Int, Array<Int>> = [];
    for (i in 0...boxes.length) {
      var id = root(i), group = byRoot.get(id);
      if (group == null) {
        group = [];
        byRoot.set(id, group);
        groups.push(group);
      }
      group.push(i);
    }
    return groups;
  }

  static function separated(descriptions:Array<SimObjectConfiguration>):Bool
    return separationGroups(descriptions).length == descriptions.length;

  function markModified(body:SimObject):Void {
    for (root in roots) if (root.body == body) root.modified = true;
  }

  /**
   * Root identity follows the component containing most target material.
   * Without a target, the largest component gives a deterministic identity.
   */
  function primary(parts:Array<WireStock>):Int {
    var best = 0, bestScore = Math.NEGATIVE_INFINITY;
    for (i in 0...parts.length) {
      var material = parts[i].stock, score = material.volume();
      var reference = parts[i].target;
      if (reference != null) score -= material.compare(reference, StockAxis.Z).leftoverVolume();
      if (score > bestScore) {
        best = i;
        bestScore = score;
      }
    }
    return best;
  }

  public function update():Void {
    for (source in cutting.stocks.copy()) {
      var entry = record(source);
      if (entry.revision == source.materialRevision) continue;
      // Stop releases native hosting but retains the clock and active servo
      // epochs. The application's next step reacquires the changed world.
      session.stop();
      var split = cutting.prepareSplit(source,
        parts -> separationGroups([for (part in parts) configuration(part, entry.configuration)]));
      if (split == null) {
        var next = configuration(source, entry.configuration);
        next.restore(entry.body);
        entry.configuration = next;
        entry.revision = source.materialRevision;
        markModified(entry.body);
        reconfigurationCount++;
      } else publishSplit(entry, split);
    }
  }

  function publishSplit(entry:WireMaterialBody, split:WireStockSplit):Void {
    var parts = split.parts, next:Array<WireMaterialBody> = [], created:Array<SimObject> = [];
    var changed = false, old = entry.configuration, chosen = 0;
    try {
      chosen = primary(parts);
      var descriptions = [for (part in parts) configuration(part, old)];
      if (!separated(descriptions)) {
        descriptions = [for (part in parts) configuration(part, old, 0)];
        if (!separated(descriptions))
          throw "Wire component collision envelopes have no certified physical gap";
      }
      var frame = session.capture();
      var state:BodyState;
      try {
        state = frame.bodyState(session.objectBody(entry.body));
        frame.dispose();
      } catch (error:Dynamic) {
        frame.dispose();
        throw error;
      }
      for (i in 0...parts.length) {
        var body = entry.body;
        if (i != chosen) {
          body = descriptions[i].create(session, state.pose);
          created.push(body);
          session.setObjectVelocity(body,
            [state.linearVelocityX, state.linearVelocityY, state.linearVelocityZ],
            [state.angularVelocityX, state.angularVelocityY, state.angularVelocityZ]);
        }
        next.push({
          piece: parts[i],
          body: body,
          owned: i == chosen ? entry.owned : true,
          configuration: descriptions[i],
          revision: parts[i].materialRevision
        });
      }
      descriptions[chosen].restore(entry.body);
      changed = true;
      cutting.commitSplit(split);
    } catch (error:Dynamic) {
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
    var index = entries.indexOf(previous);
    entries.splice(index, 1);
    for (i in 0...next.length) entries.insert(index + i, next[i]);
    markModified(previous.body);
    splitCount++;
    reconfigurationCount++;
  }

  /** Called while stopped, before native session reset or destruction. */
  public function restoreOriginals():Void {
    session.stop();
    for (entry in entries) if (entry.owned) entry.body.dispose();
    entries = [for (entry in entries) if (!entry.owned) entry];
    for (root in roots) if (root.modified) {
      root.body.initialConfiguration.restore(root.body);
      root.modified = false;
    }
  }

  /** Material reset has recreated the original source pieces. */
  public function reset():Void {
    bindOriginals();
    splitCount = 0;
    reconfigurationCount = 0;
  }
}
