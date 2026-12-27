package app.cad;

import cadkit.parametric.DocumentHxon;

interface PartFeatureInput {
  public final id:String;
  public final kind:String;
  public function candidate(doc:DocumentHxon):Result<String, String>;
}

/** One unpublished operation. Only a successfully regenerated snapshot can be committed. */
class PartFeatureDraft implements std.Observable {
  public final input:PartFeatureInput;
  public var solid:Null<PartSolidDraft> {
    get return input as? PartSolidDraft;
  }
  public var length:Null<PartLengthDraft> {
    get return input as? PartLengthDraft;
  }
  public var hole:Null<PartHoleDraft> {
    get return input as? PartHoleDraft;
  }
  public var replacement:Null<PartReferenceDraft> {
    get return input as? PartReferenceDraft;
  }
  public var validSource:Null<String>;
  public private(set) var pending:Bool = false;
  @:unobservable var deadline:Float = 0;

  public function new(input:PartFeatureInput, ?source:String) {
    this.input = input;
    validSource = source;
  }

  public function queue(now:Float):Void {
    validSource = null;
    deadline = now + 0.25;
    pending = true;
  }

  public function ready(now:Float):Bool return pending && now >= deadline;

  public function candidate(doc:DocumentHxon):Result<String, String> {
    pending = false;
    validSource = null;
    return input.candidate(doc);
  }
}
