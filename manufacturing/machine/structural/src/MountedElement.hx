package materia.machine.structural;

import materia.cad.threads.ThreadSpec;
import materia.machine.component.Connector;
import materia.machine.component.MachineComponent;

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
  public final connectors:Array<Connector>;
  public final bore:ElementMountBore;

  public function new(public final component:MachineComponent,
      connectors:Array<Connector>, bore:ElementMountBore, public final thread:ThreadSpec) {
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
    final seen:Map<String, Bool> = [];
    for (c in connectors) {
      if (seen.exists(c.name)) throw "Duplicate element connector: " + c.name;
      seen.set(c.name, true);
      // Use the owning recipe's connector, not a caller's replacement frame.
      final actual = component.connector(c.name);
      if (materia.project.CanonicalJson.write(actual.frame)
        != materia.project.CanonicalJson.write(c.frame)) {
        throw "Element connector differs from its recipe";
      }
    }
    this.connectors = [for (c in connectors) component.connector(c.name)];
    this.bore = {
      diameter: bore.diameter,
      counterboreDiameter: bore.counterboreDiameter,
      counterboreDepth: bore.counterboreDepth,
      reference: bore.reference
    };
  }

  public static function of(component:MachineComponent):MountedElement {
    if (component is materia.machine.motion.LinearRail) {
      return MountedElement(component, component.mountingConnectors(), component.mountingHole(),
        component.mountingThread());
    }
    if (component is materia.machine.motion.transmission.GearRackRun) {
      return MountedElement(component,
        [for (i in 0...component.count) for (c in component.section.mountingConnectors())
        component.connector('section${i+1}-' + c.name)],
        component.section.mountingHole(),
        component.section.mountingThread());
    }
    if (component is materia.machine.motion.transmission.GearRack) {
      return MountedElement(component, component.mountingConnectors(), component.mountingHole(),
        component.mountingThread());
    }
    throw "Element recipe has no declared mounting drilling: " + component.designation;
  }

  public function fingerprint(memberId:String):String return std.crypto.Sha256
    .digest(std.bytes.Bytes.ofString(materia.tooling.ToolingCodec.canonical({
      definition: materia.machine.assembly.MachineAssembly.definitionKey(memberId, component),
      mountingHole: bore,
      thread: InsertHoles.threadRecord(thread),
      connectors: connectors
    }))).toHex();
}
