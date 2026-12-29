package materia.machine.actuator;

typedef ReducerProposal = {
  var candidates:Array<ReducerCandidate>;
  var reasons:Array<String>;
}
interface ReducerGenerator {
  public function kind():String;
  public function propose(space:ReducerSpace, load:ReducerLoad, opts:Null<std.json.JsonValue>):ReducerProposal;
}
