package robotkit.model;

import materia.hardware.ElasticSpecs.ElasticClearanceSpec;
import materia.hardware.ElasticSpecs.ElasticNetworkSpec;
import materia.hardware.ElasticSpecs.ElasticSpanSpec;
import materia.hardware.ElasticSpecs.ElasticTermSpec;
import robotkit.model.EngineeringAssumptions.QuantityAssumption;

/** One free span's axial spring and displacement coordinates, entirely in SI units. */
typedef ElasticSpan = ElasticSpanSpec;
typedef ElasticTerm = ElasticTermSpec;
typedef ElasticClearance = ElasticClearanceSpec;

/** Derived span energies; listed motion couplings supply no additional elastic spring. */
class ElasticNetwork {
  public final id:String;
  public final couplings:Array<String>;
  public final spans:Array<ElasticSpan>;
  public var assumptions:Array<QuantityAssumption> = [];
  public var clearances:Array<ElasticClearance> = [];

  public function new(id:String, couplings:Array<String>, spans:Array<ElasticSpan>) {
    this.id = id;
    this.couplings = couplings;
    this.spans = spans;
  }

  public static function fromSpec(spec:ElasticNetworkSpec):ElasticNetwork {
    var network = new ElasticNetwork(spec.id, spec.couplings.copy(), spec.spans);
    if (spec.assumptions != null) {
      for (item in spec.assumptions) {
        if (item.quantity == null || item.quantity.trim() == "" || item.label == null
          || item.label.trim() == "") {
          throw "Engineering assumptions need a quantity and a label";
        }
        EngineeringAssumptions.add(network.assumptions, item.quantity, item.label);
      }
    }
    if (spec.clearances != null) network.clearances = spec.clearances.copy();
    return network;
  }

  public function toSpec():ElasticNetworkSpec return {
    id: id,
    couplings: couplings.copy(),
    spans: spans,
    assumptions: assumptions.length > 0 ? assumptions.copy() : null,
    clearances: clearances.length > 0 ? clearances.copy() : null
  };

  public function validate(joints:Array<Joint>, motion:Array<JointCoupling>):Void {
    if (id == null
      || id.trim() == "" || spans.length == 0) {
      throw "Elastic network needs an identity and spans";
    }
    var owners:Array<String> = [];
    for (owner in couplings) {
      var found = false;
      for (coupling in motion) {
        if (coupling.id == owner) found = true;
      }
      if (!found
        || owners.contains(owner)) {
        throw 'Elastic network "$id" has an unknown or duplicate motion coupling';
      }
      owners.push(owner);
    }
    var clearanceJoints:Array<String> = [];
    for (clearance in clearances) {
      var found = false;
      for (span in spans) {
        for (term in span.terms) {
          if (term.joint == clearance.joint) found = true;
        }
      }
      if (!found || clearanceJoints.contains(clearance.joint) || !Math.isFinite(clearance.allowance)
        || clearance.allowance < 0) {
        throw 'Elastic network "$id" has an invalid tooth clearance';
      }
      clearanceJoints.push(clearance.joint);
    }
    for (span in spans) {
      if (!(span.stiffness > 0) || !Math.isFinite(span.stiffness)
        || span.terms.length == 0) {
        throw 'Elastic network "$id" needs positive finite span stiffness';
      }
      var terms:Array<String> = [];
      for (term in span.terms) {
        var found = false;
        for (joint in joints) {
          if (joint.id == term.joint && joint.type != JointType.Fixed) found = true;
        }
        if (!found || terms.contains(term.joint) || !Math.isFinite(term.coefficient)
          || term.coefficient == 0) {
          throw 'Elastic network "$id" has an invalid span coordinate';
        }
        terms.push(term.joint);
      }
    }
  }
}
