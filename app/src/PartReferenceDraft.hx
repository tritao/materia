package app;

import cadkit.parametric.DocumentHxd;
import cadkit.parametric.HxdReferenceRepair.HxdPickTarget;
import cadkit.parametric.HxdReferenceRepair;

/** The producer mesh is the only shape on which a replacement index is meaningful. */
class PartReferenceDraft implements std.Observable implements app.PartFeatureDraft.PartFeatureInput {
  public final repair:HxdReferenceRepair;
  public final id:String;
  public final kind:String = "reference";
  public var picking:Bool = true;
  public var index:Int = -1;

  public final before:Array<HxdPickTarget>;

  public function new(repair:HxdReferenceRepair, before:Array<HxdPickTarget>) {
    this.before = before;
    this.repair = repair;
    id = repair.target.owner;
  }

  public function candidate(doc:DocumentHxd):Result<String, String> {
    if (!picking) return Err("Choose a replacement first");
    try return repair.replace(index) catch (problem:Exception) return Err(problem.message);
  }
}
