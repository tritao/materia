package materia.machine.structural;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;

/** Host process, independent of the part's mounting-hole coordinates.
 * A welded pad is never disguised as a cast insert. References name the actual
 * anchorage/relief operation, not an assertion of measured acceptance.
 */
enum LinearMountHost {
  RetainedInsert(member:String, retentionReference:String);
  RelievedWeldedPad(member:String, reliefReference:String);
}

typedef ReplicationLayerInputs = {
  var compoundReference:String;
  var minimumMm:Null<Float>;
  var maximumMm:Null<Float>;
  /** Bounds on deviation from the nominated thickness, not peak-to-peak. */
  var fixtureErrorMm:Null<Float>;
  var cureDistortionMm:Null<Float>;
}

enum ReplicationAllowance {
  AwaitLayerInputs(missing:Array<String>);
  LayerInterval(minimumNominalMm:Float, maximumNominalMm:Float);
}

typedef LinearMountMembers = {
  sideBar:String,
  receiver:String,
  layer:String,
  pushes:Array<String>,
  locks:Array<String>,
  ?otherMembers:Array<String>
}

/** Shared mounted-element contract. It declares actual steel, compound and
 * adjustment members supplied by RM2 geometry. No dimensions or hole patterns
 * are inferred from a rack/rail bounding box, and no part is created here.
 */
class LinearMountDatum {
  public final plane:AssemblyFrame;
  public final sideBar:String;
  public final receiver:String;
  public final layer:String;
  public final pushes:Array<String>;
  public final locks:Array<String>;
  public final layerInputs:ReplicationLayerInputs;
  /** Cleats, carrier, washers and nuts owned by this mount, excluding the host. */
  public final otherMembers:Array<String>;

  public function new(public final host:LinearMountHost,
      plane:AssemblyFrame,
      members:LinearMountMembers,
      inputs:ReplicationLayerInputs) {
    materia.machine.design.DesignGeometry.validateFrame(plane);
    this.plane = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.identity(), plane);
    this.sideBar = members.sideBar;
    this.receiver = members.receiver;
    this.layer = members.layer;
    this.pushes = members.pushes.copy();
    this.locks = members.locks.copy();
    this.otherMembers = members.otherMembers == null ? [] : members.otherMembers.copy();
    this.layerInputs = {
      compoundReference: inputs.compoundReference,
      minimumMm: inputs.minimumMm,
      maximumMm: inputs.maximumMm,
      fixtureErrorMm: inputs.fixtureErrorMm,
      cureDistortionMm: inputs.cureDistortionMm
    };
    if (sideBar.trim() == ""
      || receiver.trim() == "" || layer.trim() == "" || pushes.length == 0
      || locks.length == 0) {
      throw "Linear mount needs receiver steel, layer, side bar, push screws and locks";
    }
    // Validate known inputs now; unknowns stay explicit.
    allowance(inputs);
  }

  public static function allowance(inputs:ReplicationLayerInputs):ReplicationAllowance {
    final missing:Array<String> = [];
    if (inputs.compoundReference.trim() == "") missing.push("compoundReference");
    for (pair in [
      {name: "minimumMm", value: inputs.minimumMm},
      {name: "maximumMm", value: inputs.maximumMm},
      {name: "fixtureErrorMm", value: inputs.fixtureErrorMm},
      {name: "cureDistortionMm", value: inputs.cureDistortionMm}
    ]) {
      if (pair.value == null) missing.push(pair.name);
      else if (!Math.isFinite(pair.value) || pair.value < 0) throw "Invalid replication input: " + pair.name;
    }
    if (inputs.minimumMm != null && inputs.minimumMm <= 0) throw "Replication must have a positive minimum thickness";
    if (inputs.minimumMm != null && inputs.maximumMm != null
      && inputs.maximumMm < inputs.minimumMm) {
      throw "Replication maximum is below its minimum";
    }
    if (missing.length > 0) return AwaitLayerInputs(missing);
    final fixture = inputs.fixtureErrorMm;
    final cure = inputs.cureDistortionMm;
    final minimum = inputs.minimumMm;
    final maximum = inputs.maximumMm;
    if (fixture == null || cure == null || minimum == null || maximum == null) throw "Incomplete mount datum inputs";
    final error = fixture + cure;
    final low = minimum + error;
    final high = maximum - error;
    if (high < low) throw "Replication error envelope cannot fit the compound thickness range";
    return LayerInterval(low, high);
  }

  public function hostMember():String return switch host {
    case RetainedInsert(member, _), RelievedWeldedPad(member, _):
      member;
  };

  /** Validate identities/material roles before physical contact/fastener checks.
   * Does not claim relief, cure, alignment or load-bearing evidence exists.
   */
  public function validateMembers(assembly:MachineAssembly):Void {
    final members:Map<String, MachineComponent> = [];
    for (m in assembly.components()) members.set(m.id, m.component);
    function require(id:String):MachineComponent {
      final c = members.get(id);
      if (c == null) throw "Missing linear-mount member: " + id;
      return c;
    }
    final hostPart = require(hostMember());
    switch host {
      case RetainedInsert(_, reference):
        if (!(hostPart is CastInsert) || reference.trim()
          == "") {
          throw "Cast mount requires its retained source insert and anchorage reference";
        }
      case RelievedWeldedPad(_, reference):
        if ((hostPart is CastInsert)
          || reference.trim() == "") {
          throw "Welded mount requires a real pad and relief operation reference";
        }
    }
    for (id in [hostMember(), sideBar, receiver]) {
      final c = require(id);
      final material = materia.material.MaterialLibrary.require(c.materialId);
      if (material.physical.density < 7000 || !c.materialSpec().toLowerCase().contains("steel"))
        throw "Linear-mount clamp/load path must engage steel: " + id;
    }
    for (id in otherMembers) {
      if (id == null || id.trim() == "" || id == hostMember()) throw "Invalid mount-owned member: " + id;
      require(id);
    }
    require(layer);
    if (layer == hostMember()
      || layer == receiver || layer == sideBar) {
      throw "Replication compound cannot stand in for clamp steel";
    }
    final seen:Map<String, Bool> = [];
    for (id in pushes.concat(locks)) {
      if (seen.exists(id)) throw "A linear-mount fastener is listed twice: " + id;
      seen.set(id, true);
      require(id);
    }
    for (id in pushes) {
      if (!(require(id) is materia.machine.standard.SocketSetScrew))
        throw "Linear-mount adjuster must be a real push screw: " + id;
    }
    for (id in locks) {
      if (!(require(id) is materia.machine.standard.ScrewFastener))
        throw "Linear-mount lock must be a real service fastener: " + id;
    }
  }

  /** Each actual member contributes mass once, even when the side bar also
   * receives the element's bolts. The element and common host are excluded.
   */
  public function addedMassKg(assembly:MachineAssembly):Float {
    validateMembers(assembly);
    final owned = [sideBar,
      receiver, layer].concat(pushes).concat(locks).concat(otherMembers);
    final seen:Map<String, Bool> = [];
    var mass = 0.0;
    for (id in owned) {
      if (id != hostMember() && !seen.exists(id)) {
        seen.set(id, true);
        for (m in assembly.components()) {
          if (m.id == id) {
            final value = m.component.massProperties().mass;
            if (!Math.isFinite(value) || value <= 0) throw "Invalid linear-mount mass: " + id;
            mass += value;
          }
        }
      }
    }
    return mass;
  }
}
