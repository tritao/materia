package app;

import cadkit.parametric.DocumentHxd;

interface PartFeatureInput {
  public final id:String;
  public final kind:String;
  public function candidate(doc:DocumentHxd):Result<String, String>;
}

/** One unpublished operation. Only a successfully regenerated snapshot can be committed. */
class PartFeatureDraft implements std.Observable {
  public final input:PartFeatureInput;
  public var solid:Null<PartSolidDraft> {
    get return input is PartSolidDraft ? cast(input, PartSolidDraft) : null;
  }
  public var length:Null<PartLengthDraft> {
    get return input is PartLengthDraft ? cast(input, PartLengthDraft) : null;
  }
  public var hole:Null<PartHoleDraft> {
    get return input is PartHoleDraft ? cast(input, PartHoleDraft) : null;
  }
  public var replacement:Null<PartReferenceDraft> {
    get return input is PartReferenceDraft ? cast(input,
      PartReferenceDraft) : null;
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

  public function candidate(doc:DocumentHxd):Result<String, String> {
    pending = false;
    validSource = null;
    return input.candidate(doc);
  }
}
