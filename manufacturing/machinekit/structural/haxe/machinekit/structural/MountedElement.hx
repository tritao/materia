package machinekit.structural;

import cadkit.threads.ThreadSpec;
import machinekit.component.Connector;
import machinekit.component.MachineComponent;

typedef ElementMountBore = {
  var diameter:Float;
  var counterboreDiameter:Float;
  var counterboreDepth:Float;
  var reference:String;
}

/** An adapter to the element's own published drilling, not a new hole pattern.
 * New scale recipes can implement the same contract when they have sourced
 * mount connectors. Today's generic tape scale deliberately cannot supply it.
 */
class MountedElement {
  public final component:MachineComponent;
  public final connectors:Array<Connector>;
  public final bore:ElementMountBore;
  public final thread:ThreadSpec;

  public function new(component:MachineComponent,
      connectors:Array<Connector>, bore:ElementMountBore, thread:ThreadSpec) {
    if (connectors.length == 0
      || !thread.internal) {
      throw "Mounted element requires connectors and an internal receiving thread";
    }
    if (!Math.isFinite(bore.diameter + bore.counterboreDiameter + bore.counterboreDepth)
      || bore.diameter <= thread.majorDiameter
      || bore.counterboreDiameter <= bore.diameter || bore.counterboreDepth <= 0 || bore.reference.trim()
      == "") {
      throw "Mounted element requires identified, finite counterbored drilling";
    }
    var seen:Map<String, Bool> = [];
    for (c in connectors) {
      if (seen.exists(c.name)) throw "Duplicate element connector: " + c.name;
      seen.set(c.name, true);
      // Use the owning recipe's connector, not a caller's replacement frame.
      var actual = component.connector(c.name);
      if (materia.project.CanonicalJson.write(actual.frame)
        != materia.project.CanonicalJson.write(c.frame)) {
        throw "Element connector differs from its recipe";
      }
    }
    this.component = component;
    this.connectors = [for (c in connectors) component.connector(c.name)];
    this.bore = {
      diameter: bore.diameter,
      counterboreDiameter: bore.counterboreDiameter,
      counterboreDepth: bore.counterboreDepth,
      reference: bore.reference
    };
    this.thread = thread;
  }

  public static function of(component:MachineComponent):MountedElement {
    if (component is machinekit.motion.LinearRail) {
      return new MountedElement(component, component.mountingConnectors(), component.mountingHole(),
        component.mountingThread());
    }
    if (component is machinekit.transmission.GearRackRun) {
      return new MountedElement(component,
        [for (i in 0...component.count) for (c in component.section.mountingConnectors())
        component.connector('section${i+1}-' + c.name)],
        component.section.mountingHole(),
        component.section.mountingThread());
    }
    if (component is machinekit.transmission.GearRack) {
      return new MountedElement(component, component.mountingConnectors(), component.mountingHole(),
        component.mountingThread());
    }
    throw "Element recipe has no declared mounting drilling: " + component.designation;
  }

  public function fingerprint(memberId:String):String return std.crypto.Sha256
    .digest(std.bytes.Bytes.ofString(materia.tooling.ToolingCodec.canonical({
      definition: machinekit.assembly.MachineAssembly.definitionKey(memberId, component),
      mountingHole: bore,
      thread: InsertHoles.threadRecord(thread),
      connectors: connectors
    }))).toHex();
}
