package cadkit.commands;

import cadkit.commands.CadCommandService.CadCommandError;
import std.rpc.ServiceDispatch;

/** A position in the assembly's length unit and a rotation as a unit quaternion. */
@:wire struct AssemblyPose {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final qx:Float = 0;
  public final qy:Float = 0;
  public final qz:Float = 0;
  public final qw:Float = 1;
}

@:wire struct AssemblyAxis {
  public final x:Float;
  public final y:Float;
  public final z:Float;
}

/** How a mate places its second connector against its first. */
@:wire(string) enum MateKind {
  /** Origins together. */
  Coincident;
  /** The second origin on the first axis, axes parallel. */
  Coaxial;
  /** The second origin on the plane normal to the first axis, `value` along it; axes parallel. */
  Planar;
  /** Axes parallel, either way round. */
  Parallel;
  /** Axes perpendicular. */
  Perpendicular;
  /** Origins `value` apart, which is more than zero. */
  Distance;
  /** `value` radians between the axes, from 0 to π. */
  Angle;
  /** The second frame on the first. */
  Lock;
}

@:wire struct AssemblyMateRecord {
  public final id:String;
  public final kind:MateKind;
  public final first:String;
  public final firstConnector:String;
  public final second:String;
  public final secondConnector:String;
  /** In each connector's frame. */
  public final axis:AssemblyAxis;
  public final value:Null<Float>;
}

@:wire struct AssemblyOccurrenceSummary {
  public final id:String;
  /** The component it places, or the nested assembly. */
  public final component:String;
  /** Its pose before joints and mates place it. */
  public final initialPose:AssemblyPose;
  /** Whether mates must leave it where it is. */
  public final grounded:Bool;
}

@:wire struct AssemblySummary {
  public final id:String;
  /** The unit of every position and distance. */
  public final lengthUnit:String;
  /** The occurrences the assembly itself has, not those inside nested assemblies. */
  public final occurrences:Array<AssemblyOccurrenceSummary>;
  public final mates:Array<AssemblyMateRecord>;
  public final joints:Int;
}

@:wire struct AssemblyDefinitionSource {
  /** The JSON text of an assembly definition. */
  @:minLength(1) public final source:String;
}

@:wire struct NewAssemblyRequest {
  @:minLength(1) @:maxLength(200) public final id:String;
}

@:wire struct AssemblyOccurrenceRequest {
  /** The occurrence's ID; one inside a nested assembly has the path to it, such as `gripper/finger`. */
  @:minLength(1) public final occurrence:String;
}

@:wire struct AssemblyConnectorPose {
  public final name:String;
  /** In the world. */
  public final pose:AssemblyPose;
}

@:wire struct AssemblyOccurrenceDetails {
  public final id:String;
  public final component:String;
  /** Where the joints' default values put it in the world. */
  public final worldPose:AssemblyPose;
  public final connectors:Array<AssemblyConnectorPose>;
  /** The mates that hold it. */
  public final mates:Array<AssemblyMateRecord>;
  /** The IDs of the joints it is part of. */
  public final joints:Array<String>;
}

@:wire struct SetAssemblyOccurrenceRequest {
  /** The ID of a new occurrence, or of the one to change. */
  @:minLength(1) @:maxLength(200) public final occurrence:String;
  /** The component to place, which is added without connectors when new; left out, an occurrence keeps its own. */
  @:minLength(1) @:maxLength(200) public final component:Null<String> = null;
  /** Left out, an occurrence keeps its pose and a new one starts at the origin. */
  public final pose:Null<AssemblyPose> = null;
  /** Left out, an occurrence stays as it was and a new one is free. */
  public final grounded:Null<Bool> = null;
}

/** A named frame of a component, which every occurrence of it has. */
@:wire struct SetAssemblyConnectorRequest {
  @:minLength(1) public final component:String;
  @:minLength(1) @:maxLength(200) public final connector:String;
  /** In the component's frame. */
  public final pose:AssemblyPose;
}

@:wire struct SetAssemblyMateRequest {
  /** The ID of a new mate, or of the one to replace. */
  @:minLength(1) @:maxLength(200) public final mate:String;
  public final kind:MateKind;
  /** The occurrence placed against. */
  @:minLength(1) public final first:String;
  @:minLength(1) public final firstConnector:String;
  @:minLength(1) public final second:String;
  @:minLength(1) public final secondConnector:String;
  /** A unit vector in each connector's frame; z when left out. */
  public final axis:Null<AssemblyAxis> = null;
  /** The offset, distance or angle, for the kinds that take one. */
  @:min(-1000000000) @:max(1000000000) public final value:Null<Float> = null;
}

@:wire struct RemoveAssemblyMateRequest {
  @:minLength(1) public final mate:String;
}

/** What solving the mates found. */
@:wire struct AssemblyMateReport {
  /** `converged`, `conflicting`, `limit-blocked` or `nonconvergent`. */
  public final status:String;
  public final converged:Bool;
  public final message:String;
  /** The motions the mates leave free. */
  public final degreesOfFreedom:Int;
  /** The occurrences that can still move. */
  public final movable:Array<String>;
  /** The mates and loops that do not hold. */
  public final unsatisfied:Array<String>;
  /** The mates that add nothing to the others. */
  public final redundant:Array<String>;
  /** The mates that contradict each other. */
  public final conflicting:Array<String>;
}

/**
 * What can be asked of an open assembly definition and done to it, without a user interface. Each change leaves a valid
 * definition or is refused; `assembly.undo` takes it back. In a program with a project open, the assembly is the project's.
 */
interface AssemblyCommandService {
  /** Opens an empty assembly in millimetres in place of the current one. */
  @:mutating @:name("assembly.new_assembly")
  function newAssembly(request:NewAssemblyRequest):Result<AssemblySummary, CadCommandError>;

  /** Opens the JSON of an assembly definition in place of the current one. */
  @:mutating @:name("assembly.open_definition")
  function openDefinition(request:AssemblyDefinitionSource):Result<AssemblySummary, CadCommandError>;

  /** Returns the open assembly as JSON, which `assembly.open_definition` takes. */
  @:readOnly @:name("assembly.read_definition")
  function readDefinition():Result<AssemblyDefinitionSource, CadCommandError>;

  /** Lists the occurrences and mates of the open assembly. */
  @:readOnly @:name("assembly.list_occurrences")
  function listOccurrences():Result<AssemblySummary, CadCommandError>;

  /** Reports where an occurrence and its connectors are in the world, and what holds it. */
  @:readOnly @:name("assembly.inspect_occurrence")
  function inspectOccurrence(request:AssemblyOccurrenceRequest):Result<AssemblyOccurrenceDetails, CadCommandError>;

  /** Adds an occurrence, or changes what is given of one the assembly has. */
  @:mutating @:name("assembly.set_occurrence")
  function setOccurrence(request:SetAssemblyOccurrenceRequest):Result<AssemblyOccurrenceSummary, CadCommandError>;

  /** Adds a connector to a component, or moves one it has. */
  @:mutating @:name("assembly.set_connector")
  function setConnector(request:SetAssemblyConnectorRequest):Result<AssemblySummary, CadCommandError>;

  /** Adds a mate or replaces one. It places nothing until `assembly.solve`. */
  @:mutating @:name("assembly.set_mate")
  function setMate(request:SetAssemblyMateRequest):Result<AssemblyMateRecord, CadCommandError>;

  /** Removes a mate. */
  @:mutating @:name("assembly.remove_mate")
  function removeMate(request:RemoveAssemblyMateRequest):Result<AssemblySummary, CadCommandError>;

  /** Solves the mates without moving anything, and reports what they leave free and which conflict. */
  @:readOnly @:name("assembly.check_mates")
  function checkMates():Result<AssemblyMateReport, CadCommandError>;

  /** Solves the mates and moves the occurrences to where they put them; moves nothing when the mates do not hold. */
  @:mutating @:name("assembly.solve")
  function solve():Result<AssemblyMateReport, CadCommandError>;

  /** Takes back the last change to the open assembly. */
  @:mutating @:name("assembly.undo")
  function undo():Result<AssemblySummary, CadCommandError>;

  /** Repeats the change last undone. */
  @:mutating @:name("assembly.redo")
  function redo():Result<AssemblySummary, CadCommandError>;
}

/** The assembly commands as a table for a registry of commands called by name. */
function assemblyCommands(service:AssemblyCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<AssemblyCommandService>(service);
