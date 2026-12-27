package cadkit.ui;

import cadkit.parametric.DocumentHxon;
import cadkit.parametric.HxonReferenceRepair;
import cadkit.parametric.HxonReferenceRepair.HxonPickTarget;

/** The producer mesh is the only shape on which a replacement index is meaningful. */
class PartReferenceDraft implements std.Observable implements cadkit.ui.PartFeatureDraft.PartFeatureInput {
  public final id:String;
  public final kind:String = "reference";
  public var picking:Bool = true;
  public var index:Int = -1;

  public function new(public final repair:HxonReferenceRepair, public final before:Array<HxonPickTarget>) {
    id = repair.target.owner;
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    if (!picking) return Err("Choose a replacement first");
    try return repair.replace(index) catch (problem:Exception) return Err(problem.message);
  }
}
