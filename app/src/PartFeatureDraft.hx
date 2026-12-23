package app;

import cadkit.parametric.DocumentHxd;

interface PartFeatureInput {
  public var id(default, never):String;
  public var kind(default, never):String;
  public function candidate(doc:DocumentHxd):Result<String, String>;
}

/** One unpublished operation. Only a successfully regenerated snapshot can be committed. */
class PartFeatureDraft implements std.Observable {
  public final input:PartFeatureInput;
  public var solid(get, never):Null<PartSolidDraft>;
  function get_solid():Null<PartSolidDraft> return input is PartSolidDraft ? cast(input, PartSolidDraft) : null;
  public var length(get, never):Null<PartLengthDraft>;
  function get_length():Null<PartLengthDraft> return input is PartLengthDraft ? cast(input, PartLengthDraft) : null;
  public var hole(get, never):Null<PartHoleDraft>;
  function get_hole():Null<PartHoleDraft> return input is PartHoleDraft ? cast(input, PartHoleDraft) : null;
  public var replacement(get, never):Null<PartReferenceDraft>;
  function get_replacement():Null<PartReferenceDraft> return input is PartReferenceDraft ? cast(input,
    PartReferenceDraft) : null;
  public var validSource:Null<String>;
  public var pending(default, null):Bool = false;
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
