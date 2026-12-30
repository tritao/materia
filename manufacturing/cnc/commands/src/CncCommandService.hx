package materia.cnc.commands;

import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;

/** Why a CNC command refused: a stable `code` for programs, and a `message` for people. */
@:wire struct CncCommandError {
  public final code:String;
  public final message:String;

  /** What a caller over JSON reads, such as `no_program: Open a program first`. */
  public function toString():String return '$code: $message';
}

/** A point in millimetres. */
@:wire struct CncPoint {
  @:min(-1000000) @:max(1000000) public final x:Float;
  @:min(-1000000) @:max(1000000) public final y:Float;
  @:min(-1000000) @:max(1000000) public final z:Float;
}

/** Two opposite corners in millimetres. */
@:wire struct CncBounds {
  public final minimum:CncPoint;
  public final maximum:CncPoint;
}

/** A cutter by its diameter alone, in millimetres. */
@:wire struct PlainCutter {
  @:min(0.001) @:max(1000) public final diameter:Float;
  /** How far the cutting edges reach up from the tip. */
  @:min(0.001) @:max(1000) public final fluteLength:Float;
}

@:wire struct BullNoseCutter {
  @:min(0.001) @:max(1000) public final diameter:Float;
  @:min(0.001) @:max(1000) public final fluteLength:Float;
  /** Less than half the diameter. */
  @:min(0.001) @:max(500) public final cornerRadius:Float;
}

@:wire struct VeeCutter {
  @:min(0.001) @:max(1000) public final diameter:Float;
  @:min(0.001) @:max(1000) public final fluteLength:Float;
  /** The full angle of the cone in degrees. */
  @:min(1) @:max(179) public final angle:Float;
}

@:wire enum CutterShape {
  Flat(size:PlainCutter);
  /** A hemispherical tip of the cutter's radius. */
  Ball(size:PlainCutter);
  BullNose(size:BullNoseCutter);
  /** A cone with a sharp tip. */
  Vee(size:VeeCutter);
}

/** A cylinder of a tool that does not cut, in millimetres. */
@:wire struct ToolSection {
  @:min(0.001) @:max(1000) public final diameter:Float;
  @:min(0.001) @:max(1000) public final length:Float;
}

@:wire struct CncTool {
  /** What the program calls it: `T`, and `H` and `D` too. */
  @:min(1) @:max(99999) public final number:Int;
  public final shape:CutterShape;
  /** Its length in the controller's tool table, which `G43` applies, in millimetres. Zero for a tool touched off on the work. */
  @:min(0) @:max(2000) public final length:Float = 0;
  /** Above the flutes. Without it, contact with the shank goes unseen. */
  public final shank:Null<ToolSection> = null;
  /** Above the shank. */
  public final holder:Null<ToolSection> = null;
}

@:wire(string) enum WorkOffset {
  G54;
  G55;
  G56;
  G57;
  G58;
  G59;
}

/** Where the zero of a work offset is in the machine. */
@:wire struct WorkOrigin {
  public final offset:WorkOffset;
  public final origin:CncPoint;
}

/** What to change of the machine; what is left out stays as it is. */
@:wire struct ConfigureMachineRequest {
  /** Each is added, or replaces the one with its number. */
  public final tools:Null<Array<CncTool>> = null;
  /** Where the zero of each listed work offset is. */
  public final workOffsets:Null<Array<WorkOrigin>> = null;
  /** The new home, which is 500 above the machine's zero to begin with. The first move of a program comes from there. */
  public final home:Null<CncPoint> = null;
  /** How far the machine's controlled point can go, in machine coordinates. */
  public final travel:Null<CncBounds> = null;
  /** Lifts the travel limit. Not together with `travel`. */
  public final clearTravel:Bool = false;
}

/** What programs are read with: the tools, the work offsets, the home and the limits of a LinuxCNC machine. */
@:wire struct CncMachine {
  /** By number. */
  public final tools:ReadonlyArray<CncTool>;
  public final workOffsets:ReadonlyArray<WorkOrigin>;
  /** Where the controlled point is when a program starts, and where `G28` and `G30` send it, in machine coordinates. */
  public final home:CncPoint;
  public final travel:Null<CncBounds>;
}

/** A program to read: a file or its text, one of the two. */
@:wire struct GcodeInput {
  /** A LinuxCNC program file to read. */
  public final path:Null<String> = null;
  /** The text of a LinuxCNC program. */
  public final source:Null<String> = null;
}

@:wire struct GcodeSource {
  /** The text of a LinuxCNC program. */
  @:minLength(1) public final source:String;
}

@:wire(string) enum ProblemSeverity {
  Error;
  Warning;
}

@:wire struct GcodeProblem {
  public final severity:ProblemSeverity;
  /** What kind it is, such as `CNC_TRAVEL`. */
  public final code:String;
  /** From 1. */
  public final line:Int;
  public final column:Int;
  public final message:String;
}

@:wire struct CncProgramSummary {
  /** Moves and everything else the program does, canned cycles and cutter compensation worked out. */
  public final operations:Int;
  public final moves:Int;
  /** The tools it changes to, by number. */
  public final tools:ReadonlyArray<Int>;
  /** Those of them the machine does not have: `cnc.configure_machine` gives it one. */
  public final undefinedTools:ReadonlyArray<Int>;
  /** The work offsets its moves are in. */
  public final workOffsets:ReadonlyArray<WorkOffset>;
  /** Millimetres moved at a feed rate. */
  public final feedLength:Float;
  /** Millimetres moved at the machine's rapid rate. */
  public final rapidLength:Float;
  /** Seconds the feed moves and dwells take at the programmed rates; acceleration and rapid moves come on top. */
  public final feedSeconds:Float;
  /** Where its moves go in machine coordinates, `G53` moves aside and as programmed; null when there are none. */
  public final bounds:Null<CncBounds>;
}

@:wire struct GcodeCheck {
  /** Whether `cnc.open_gcode` takes it: it has no problem that is an error. */
  public final valid:Bool;
  /** In the order of the source. */
  public final problems:ReadonlyArray<GcodeProblem>;
  /** What a valid program does. */
  public final summary:Null<CncProgramSummary>;
}

@:wire struct ListOperationsRequest {
  /** How many operations to skip. */
  @:min(0) public final offset:Int = 0;
  /** The most to return. */
  @:min(0) @:max(1000) public final limit:Int = 200;
}

@:wire(string) enum CncMoveKind {
  Rapid;
  Feed;
}

@:wire(string) enum CncPath {
  Line;
  /** A circle in one plane, or a helix out of it. */
  Arc;
}

/** A move between programmed points, in the coordinates of the work offset in effect, or the machine's for `G53`. */
@:wire struct CncMove {
  public final kind:CncMoveKind;
  public final path:CncPath;
  public final start:CncPoint;
  public final end:CncPoint;
  /** Millimetres along the path. */
  public final length:Float;
  /** Millimetres per minute; null for a rapid move. */
  public final feed:Null<Float>;
  public final machineCoordinates:Bool;
}

@:wire enum CncAction {
  Move(move:CncMove);
  ToolChange(tool:Int);
  /** The length `G43` applies in millimetres; zero for `G49`. */
  ToolLength(length:Float);
  SelectWorkOffset(offset:WorkOffset);
  /** Revolutions per minute: positive clockwise (`M3`), negative counterclockwise (`M4`), zero stopped. */
  Spindle(rpm:Float);
  Coolant(mist:Bool, flood:Bool);
  Dwell(seconds:Float);
  /** Waits for the operator, at an optional stop only when the machine is set to. */
  Stop(optional:Bool);
  End;
}

@:wire struct CncOperation {
  /** Its place in the program, from 0. */
  public final index:Int;
  /** The line of the source it comes from. */
  public final line:Int;
  public final action:CncAction;
}

@:wire struct CncOperations {
  /** How many the program has, returned or not. */
  public final total:Int;
  public final operations:ReadonlyArray<CncOperation>;
}

@:wire struct SaveGcodeRequest {
  /** The file to write. */
  @:pattern("\\.(ngc|nc|cnc|tap|gcode)$") public final path:String;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct SavedGcode {
  public final path:String;
}

/**
 * What can be asked of a milling program and of the machine it is read with, without a machine. Every length is in
 * millimetres. The machine's tools and work offsets apply to the open program at once: a change it could not run with is
 * refused.
 */
interface CncCommandService {
  /** Lists the tools, the work offsets, the home and the travel programs are read with. */
  @:readOnly @:name("cnc.inspect_machine")
  function inspectMachine():CncMachine;

  /**
   * Sets tools, work offsets, home and travel, all of them or, when the request or the open program cannot take one,
   * none. A request that changes nothing answers with the machine as it is.
   */
  @:mutating @:name("cnc.configure_machine")
  function configureMachine(request:ConfigureMachineRequest):Result<CncMachine, CncCommandError>;

  /** Checks a program, from `path` or `source`, on the machine without opening it. */
  @:readOnly @:name("cnc.check_gcode")
  function checkGcode(request:GcodeInput):Result<GcodeCheck, CncCommandError>;

  /** Opens a program, from `path` or `source`, in place of the current one. One with errors is refused. */
  @:mutating @:name("cnc.open_gcode")
  function openGcode(request:GcodeInput):Result<CncProgramSummary, CncCommandError>;

  /** Measures the open program and names the tools and work offsets it uses. */
  @:readOnly @:name("cnc.inspect_program")
  function inspectProgram():Result<CncProgramSummary, CncCommandError>;

  /** Lists what the open program does, one operation after another. */
  @:readOnly @:name("cnc.list_operations")
  function listOperations(request:ListOperationsRequest):Result<CncOperations, CncCommandError>;

  /**
   * Writes the open program out as LinuxCNC G-code in absolute millimetres, with its canned cycles and cutter compensation
   * worked out.
   */
  @:readOnly @:name("cnc.read_gcode")
  function readGcode():Result<GcodeSource, CncCommandError>;

  /** Writes what `cnc.read_gcode` returns to a file. */
  @:mutating @:name("cnc.save_gcode")
  function saveGcode(request:SaveGcodeRequest):Result<SavedGcode, CncCommandError>;
}

/** The CNC commands as a table for a registry of commands called by name. */
function cncCommands(service:CncCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<CncCommandService>(service);
