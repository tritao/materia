package cadkit.commands;

import cadkit.commands.AssemblyCommandService;
import cadkit.commands.CadCommandService.CadCommandError;
import cadkit.modeling.AssemblyMateSolver;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.CompiledAssembly;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionError.AssemblyDefinitionErrors;
import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Holds the open assembly definition and carries out the assembly commands on it. */
class AssemblyCommandHandler implements AssemblyCommandService {
  static inline final MAX_UNDO = 100;

  /** The open assembly, for a caller to show or save. A change replaces it and never edits it in place. */
  public private(set) var definition:Null<AssemblyDefinition>;

  var past:Array<AssemblyDefinition> = [];
  var future:Array<AssemblyDefinition> = [];

  /** Opens `definition`, which is valid and which the caller no longer edits. */
  public function new(?definition:AssemblyDefinition) this.definition = definition;

  /** Opens `next` in place of the current assembly, as the constructor does. */
  public function open(next:AssemblyDefinition):Void {
    definition = next;
    past = [];
    future = [];
  }

  function current():Result<AssemblyDefinition, CadCommandError> {
    final open = definition;
    return open == null ? Err(CadCommandError("no_assembly", "No assembly is open")) : Ok(open);
  }

  public function newAssembly(request:NewAssemblyRequest):Result<AssemblySummary, CadCommandError> {
    final made:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION, id: request.id, lengthUnit: "mm", definitions: [],
      occurrences: [],
      joints: []
    };
    open(made);
    return Ok(summarize(made));
  }

  public function openDefinition(request:AssemblyDefinitionSource):Result<AssemblySummary, CadCommandError> {
    final loaded = try AssemblyDefinitionCodec.tryDecode(request.source)
      .mapErr(error -> CadCommandError("invalid_assembly", AssemblyDefinitionErrors.format(error)));
    open(loaded);
    return Ok(summarize(loaded));
  }

  public function readDefinition():Result<AssemblyDefinitionSource, CadCommandError> {
    final open = try placed();
    return Ok(AssemblyDefinitionSource(AssemblyDefinitionCodec.encode(open)));
  }

  public function listOccurrences():Result<AssemblySummary, CadCommandError> return Ok(summarize(try current()));

  public function inspectOccurrence(request:AssemblyOccurrenceRequest):Result<AssemblyOccurrenceDetails, CadCommandError> {
    final open = try placed(), id = request.occurrence;
    return try attempt("invalid_assembly", () -> {
      final state = AssemblyState.fromModel(CompiledAssembly.snapshot(open)), flat = state.definition;
      final occurrence = flat.occurrences.find(item -> item.id == id);
      if (occurrence == null) return Err(CadCommandError("unknown_occurrence", 'No occurrence "$id"'));
      final component = flat.definitions.find(item -> item.id == occurrence.definition);
      return Ok(AssemblyOccurrenceDetails(id, occurrence.definition, poseOf(state.worldPose(id)),
        connectors: [for (connector in component?.connectors ?? []) AssemblyConnectorPose(connector.name,
        poseOf(state.worldConnector(id, connector.name)))],
        mates: [for (mate in flat.mates ?? []) if (mate.first == id || mate.second == id) describeMate(mate)],
        joints: [for (joint in flat.joints) if (joint.parent == id || joint.child == id) joint.id]));
    });
  }

  public function setOccurrence(request:SetAssemblyOccurrenceRequest):Result<AssemblyOccurrenceSummary, CadCommandError> {
    final open = try current(), id = request.occurrence, given = request.component;
    final old = open.occurrences.find(item -> item.id == id);
    if (old == null && given == null)
      return Err(CadCommandError("missing_component", 'New occurrence "$id" needs a component'));
    if (old?.assembly != null && given != null)
      return Err(CadCommandError("nested_assembly", 'Occurrence "$id" places a nested assembly, not a component'));
    final pose = request.pose;
    final before:AssemblyComponentOccurrence = old ?? {
      id: id,
      definition: given ?? "",
      initialPose: frameOf(AssemblyPose(0, 0, 0))
    };
    final next = before with {
      definition: given ?? before.definition,
      initialPose: pose == null ? before.initialPose : frameOf(pose),
      grounded: request.grounded ?? before.grounded
    };
    final known = given == null || open.definitions.exists(item -> item.id == given);
    final added:Array<AssemblyComponentDefinition> = known || given == null ? [] : [{id: given, connectors: []}];
    try change(open with {
      definitions: open.definitions.concat(added), occurrences: placeById(open.occurrences, next, item -> item.id)
    });
    return Ok(describeOccurrence(next));
  }

  public function setConnector(request:SetAssemblyConnectorRequest):Result<AssemblySummary, CadCommandError> {
    final open = try current(), id = request.component;
    final component = open.definitions.find(item -> item.id == id);
    if (component == null) return Err(CadCommandError("unknown_component", 'No component "$id"'));
    // A frame given here is no longer the one its geometry reference resolved to.
    final connector:AssemblyConnector = {name: request.connector, frame: frameOf(request.pose)};
    final next = component with {connectors: placeById(component.connectors, connector, item -> item.name)};
    return change(open with {definitions: placeById(open.definitions, next, item -> item.id)}).map(summarize);
  }

  public function setMate(request:SetAssemblyMateRequest):Result<AssemblyMateRecord, CadCommandError> {
    final open = try current(), axis = request.axis ?? AssemblyAxis(0, 0, 1);
    for (id in [request.first, request.second]) if (!open.occurrences.exists(item -> item.id == id))
      return Err(CadCommandError("unknown_occurrence", 'No occurrence "$id"'));
    final mate:AssemblyMate = {
      id: request.mate, kind: kindOf(request.kind), first: request.first, firstConnector: request.firstConnector,
      second: request.second, secondConnector: request.secondConnector,
      axis: new AssemblyVector(axis.x, axis.y, axis.z),
      value: request.value
    };
    try change(open with {mates: placeById(open.mates ?? [], mate, item -> item.id)});
    return Ok(describeMate(mate));
  }

  public function removeMate(request:RemoveAssemblyMateRequest):Result<AssemblySummary, CadCommandError> {
    final open = try current(), mates = open.mates ?? [];
    final kept = mates.filter(item -> item.id != request.mate);
    if (kept.length == mates.length) return Err(CadCommandError("unknown_mate", 'No mate "${request.mate}"'));
    return change(open with {mates: kept}).map(summarize);
  }

  public function checkMates():Result<AssemblyMateReport, CadCommandError> {
    final open = try placed();
    return attempt("solve_failed", () -> report(AssemblyMateSolver.solve(open)));
  }

  public function solve():Result<AssemblyMateReport, CadCommandError> {
    final open = try placed();
    if ((open.assemblies?.length ?? 0) > 0) return Err(CadCommandError("nested_assembly",
      "The solution of an assembly with nested assemblies cannot be written to its definition",
      "assembly.check_mates reports on it"));
    final result = try attempt("solve_failed", () -> AssemblyMateSolver.solve(open));
    if (!result.converged) return Err(CadCommandError("mates_" + result.status, result.message,
      'Not holding: ${result.unsatisfied.join(", ")}'));
    try change(try attempt("solve_failed", () -> AssemblyMateSolver.place(open, result)));
    return Ok(report(result));
  }

  public function undo():Result<AssemblySummary, CadCommandError> return step("undo", past, future);

  public function redo():Result<AssemblySummary, CadCommandError> return step("redo", future, past);

  function step(verb:String, from:Array<AssemblyDefinition>,
      to:Array<AssemblyDefinition>):Result<AssemblySummary, CadCommandError> {
    final open = try current(), next = from.pop();
    if (next == null) return Err(CadCommandError("nothing_to_" + verb, 'There is nothing to $verb'));
    to.push(open);
    definition = next;
    return Ok(summarize(next));
  }

  /** The open assembly, once it has something in it: an empty one is not a definition others can read. */
  function placed():Result<AssemblyDefinition, CadCommandError> {
    final open = try current();
    return open.occurrences.length == 0
      ? Err(CadCommandError("empty_assembly", "The assembly has no occurrences")) : Ok(open);
  }

  /** Makes `next` the open assembly as one step of the undo history, if it is valid. */
  function change(next:AssemblyDefinition):Result<AssemblyDefinition, CadCommandError> {
    final open = try current();
    try AssemblyDefinitionCodec.tryValidate(next)
      .mapErr(error -> CadCommandError("invalid_edit", AssemblyDefinitionErrors.format(error)));
    past.push(open);
    if (past.length > MAX_UNDO) past.shift();
    future = [];
    definition = next;
    return Ok(next);
  }

  /** The assembly model throws what it finds wrong. */
  static function attempt<T>(code:String, call:Void->T):Result<T, CadCommandError> {
    try return Ok(call()) catch (error:Exception) return Err(CadCommandError(code, error.message));
  }

  /** `items` with `next` in place of the one with its ID, or at the end. */
  static function placeById<T>(items:Array<T>, next:T, idOf:T->String):Array<T> {
    final id = idOf(next);
    final kept = [for (item in items) idOf(item) == id ? next : item];
    return items.exists(item -> idOf(item) == id) ? kept : kept.concat([next]);
  }

  static function summarize(open:AssemblyDefinition):AssemblySummary return AssemblySummary(open.id,
    open.lengthUnit ?? "mm",
    open.occurrences.map(describeOccurrence), (open.mates ?? []).map(describeMate), open.joints.length);

  static function describeOccurrence(occurrence:AssemblyComponentOccurrence):AssemblyOccurrenceSummary
    return AssemblyOccurrenceSummary(occurrence.id, occurrence.assembly ?? occurrence.definition,
      poseOf(occurrence.initialPose), occurrence.grounded == true);

  static function describeMate(mate:AssemblyMate):AssemblyMateRecord return AssemblyMateRecord(mate.id,
    switch mate.kind {
      case AssemblyMateKind.Coincident: MateKind.Coincident;
      case AssemblyMateKind.Coaxial: MateKind.Coaxial;
      case AssemblyMateKind.Planar: MateKind.Planar;
      case AssemblyMateKind.Parallel: MateKind.Parallel;
      case AssemblyMateKind.Perpendicular: MateKind.Perpendicular;
      case AssemblyMateKind.Distance: MateKind.Distance;
      case AssemblyMateKind.Angle: MateKind.Angle;
      case AssemblyMateKind.Lock: MateKind.Lock;
    }, mate.first, mate.firstConnector, mate.second, mate.secondConnector,
      AssemblyAxis(mate.axis.x, mate.axis.y, mate.axis.z), mate.value);

  static function kindOf(kind:MateKind):AssemblyMateKind return switch kind {
    case Coincident: AssemblyMateKind.Coincident;
    case Coaxial: AssemblyMateKind.Coaxial;
    case Planar: AssemblyMateKind.Planar;
    case Parallel: AssemblyMateKind.Parallel;
    case Perpendicular: AssemblyMateKind.Perpendicular;
    case Distance: AssemblyMateKind.Distance;
    case Angle: AssemblyMateKind.Angle;
    case Lock: AssemblyMateKind.Lock;
  }

  static function report(result:AssemblyMateSolveResult):AssemblyMateReport return AssemblyMateReport(result.status,
    result.converged, result.message, result.report.degreesOfFreedom, result.movable, result.unsatisfied,
    result.implied,
    result.report.conflictingOwners());

  static function poseOf(frame:AssemblyFrame):AssemblyPose
    return AssemblyPose(frame.x, frame.y, frame.z, frame.qx, frame.qy, frame.qz, frame.qw);

  static function frameOf(pose:AssemblyPose):AssemblyFrame
    return new AssemblyFrame(pose.x, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw);
}
