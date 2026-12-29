package materia.machine.assembly;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.MachineComponent;

typedef RackContactLink = {
  var first:String;
  var second:String;
}

/** Required physical support. The datum is in host coordinates: +Y from rack
 * back towards teeth, +Z along travel. Contact links name actual load-path
 * members; "$rack" denotes the element being placed. */
class RackMount {
  public var datum:AssemblyFrame {
    get return F.compose(F.identity(), datumSnapshot);
  }
  final datumSnapshot:AssemblyFrame;
  public var contacts:Array<RackContactLink> {
    get return [for (c in contactSnapshot) {
      first: c.first, second: c.second
    }];
  }
  final contactSnapshot:Array<RackContactLink>;
  public function new(public final host:String,
      datum:AssemblyFrame,
      public final attachment:String,
      contacts:Array<RackContactLink>,
      public final phaseOffsetMm:Float = 0) {
    if (host == null || host.trim() == ""
      || host == "$rack" || attachment == null || attachment.trim() == "" || attachment == "$rack"
      || contacts == null || contacts.length == 0) {
      throw "Rack mount requires a host and physical contact load path";
    }
    materia.machine.design.DesignGeometry.validateFrame(datum);
    if (!Math.isFinite(phaseOffsetMm)) throw "Rack phase offset must be finite";
    this.datumSnapshot = F.compose(F.identity(), datum);
    this.contactSnapshot = [for (c in contacts) {
      first: c.first, second: c.second
    }];
    final reached:Map<String, Bool> = ["$rack" => true];
    var changed = true;
    while (changed) {
      changed = false;
      for (c in contacts) {
        if (c.first == null || c.second == null || c.first == c.second) throw "Invalid rack support link";
        if (reached.exists(c.first) && !reached.exists(c.second)) {
          reached.set(c.second, true);
          changed = true;
        }
        if (reached.exists(c.second) && !reached.exists(c.first)) {
          reached.set(c.first, true);
          changed = true;
        }
      }
    }
    if (!contacts.any(c -> (c.first == "$rack" && c.second == attachment) || (c.second == "$rack"
      && c.first == attachment))) {
      throw "Rack attachment must touch the element directly";
    }
    if (!reached.exists(host)) throw "Rack contact graph does not reach its host";
    for (c in contacts) {
      if (!reached.exists(c.first)) throw "Disconnected rack support contact";
    }
  }
  public function validate(builder:AxisBuilder, rack:MachineComponent, pose:AssemblyFrame):Void {
    PosedParts.scope(cache -> {
      for (link in contactSnapshot) {
        final a = link.first == "$rack" ? rack : builder.component(link.first);
        final b = link.second == "$rack" ? rack : builder.component(link.second);
        final pa = link.first == "$rack" ? pose : builder.zeroPose(link.first);
        final pb = link.second == "$rack" ? pose : builder.zeroPose(link.second);
        final first = cache.posed(a, pa), second = cache.posed(b, pb);
        defer {
          first.close();
          second.close();
        }
        final gap = first.distance(second);
        if (!Math.isFinite(gap) || gap < 0 || gap > AssemblyIntegrity.CONTACT_TOLERANCE)
          throw 'Missing rack support contact ${link.first} -> ${link.second}: $gap mm';
      }
    });
  }
}
