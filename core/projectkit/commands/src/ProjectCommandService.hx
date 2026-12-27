package projectkit.commands;

import haxeon.mcp.CommandError;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PartSelector;
import materia.presentation.AssemblyPresentation.PresentationView;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch;

@:wire struct ListOccurrencesRequest {
  /** Only this occurrence and those nested in it, such as `cell/gripper`. */
  @:minLength(1) public final under:Null<String> = null;
  /** How many matches to skip. */
  @:min(0) public final offset:Int = 0;
  /** The most to return. */
  @:min(0) @:max(1000) public final limit:Int = 200;
}

@:wire struct OccurrenceSummary {
  public final id:String;
  /** The component it places. */
  public final component:String;
  public final visible:Bool;
  public final group:Null<String>;
}

@:wire struct OccurrenceList {
  /** How many match, returned or not. */
  public final total:Int;
  public final occurrences:Array<OccurrenceSummary>;
}

@:wire struct InspectOccurrenceRequest {
  /** The occurrence's ID, with the path of the assemblies it is nested in. */
  @:minLength(1) public final occurrence:String;
}

@:wire struct PartSummary {
  public final name:String;
  public final material:Null<String>;
  public final massKg:Null<Float>;
  public final triangles:Int;
}

@:wire struct OccurrenceDetails {
  public final occurrence:AssemblyComponentOccurrence;
  public final connectors:Array<AssemblyConnector>;
  /** The joints that move it or that it carries. */
  public final joints:Array<KinematicJoint>;
  public final mates:Array<AssemblyMate>;
  /** Its geometry, when the document has any. */
  public final part:Null<PartSummary>;
}

@:wire struct AssemblySourceRequest {
  /** Inline text of an `.assembly.hxon` file (provide either `source` or `path`). */
  public final source:Null<String> = null;
  /** Filesystem path to an `.assembly.hxon` file (resolves relative `import` directives). */
  public final path:Null<String> = null;
}

@:wire struct ProjectSummary {
  /** The assembly's ID. */
  public final assembly:String;
  public final lengthUnit:String;
  /** Occurrences, those of nested assemblies included. */
  public final occurrences:Int;
  public final hiddenOccurrences:Int;
  public final components:Int;
  public final joints:Int;
  public final mates:Int;
  /** Parts with geometry; an assembly opened from HXON has none. */
  public final parts:Int;
  public final views:Int;
  public final procedures:Int;
}

/** The parametric CAD document that is open, which the `cad` commands edit. */
@:wire struct OpenPartSummary {
  public final lengthUnit:String;
  /** The active features. */
  public final features:Int;
  /** The extent of the document's result along each axis; null while it has no shape. */
  public final size:Null<AssemblyVector>;
}

/** The building plan that is open, which the `arch` commands edit. */
@:wire struct OpenPlanSummary {
  public final id:String;
  public final label:String;
  public final levels:Int;
  public final rooms:Int;
}

/** The CNC program that is open, which the `cnc` commands read and the `stock` commands cut. */
@:wire struct OpenProgramSummary {
  /** Moves and everything else it does. */
  public final operations:Int;
  /** The tools it changes to, by number. */
  public final tools:ReadonlyArray<Int>;
}

/** Every document the session has open; null for what it has not. */
@:wire struct SessionSummary {
  /** The project, whose assembly the `project` and `assembly` commands share. */
  public final project:Null<ProjectSummary>;
  public final part:Null<OpenPartSummary>;
  public final plan:Null<OpenPlanSummary>;
  public final program:Null<OpenProgramSummary>;
}

@:wire struct SaveProjectRequest {
  /**
   * The file to write: `.mtrg` for a scene, else `.assembly.hxon`, or `.assembly.json` for the bare definition. An open
   * variant keeps any `.hxon` name.
   */
  @:pattern("\\.(mtrg|hxon|assembly\\.json)$") public final path:String;
  /** Replace a file that is already there. */
  public final overwrite:Bool = false;
}

@:wire struct SavedProject {
  public final path:String;
  /** What the document has that the file's format cannot hold, and so was not saved. */
  public final leftOut:Null<String>;
}

@:wire struct AssemblyCheck {
  public final valid:Bool;
  /** What is wrong with an invalid source. */
  public final problem:Null<String>;
  public final summary:Null<ProjectSummary>;
}

@:wire struct AssemblySource {
  public final source:String;
}

@:wire struct ViewSummary {
  public final id:String;
  public final label:String;
  /** Written by a person, not by the project's generator: only these can be replaced or removed. */
  public final authored:Bool;
  /** How far apart it shows the parts, from 0 to 1. */
  public final explode:Float;
}

@:wire struct ProcedureSummary {
  public final id:String;
  public final label:String;
  public final authored:Bool;
  /** The steps' titles, in order. */
  public final steps:Array<String>;
}

@:wire struct PresentationList {
  public final defaultView:String;
  public final views:Array<ViewSummary>;
  public final procedures:Array<ProcedureSummary>;
}

@:wire struct SetOccurrenceVisibilityRequest {
  /** An occurrence of the document's own assembly, not of one nested in it. */
  @:minLength(1) public final occurrence:String;
  public final visible:Bool;
}

/** A change to the authored views and display offsets. */
@:wire enum PresentationEdit {
  /** Adds a view, or replaces the authored one with its ID. */
  SaveView(view:PresentationView);
  RemoveView(view:String);
  /** Sets how the selected parts move apart in exploded views. */
  SetExplode(offset:ExplodeOffset);
  ClearExplode(select:PartSelector);
}

@:wire struct ApplyPresentationEditRequest {
  public final edit:PresentationEdit;
}

/**
 * What can be asked of an open project document and done to it, without a user interface. A change applies whole or not at all,
 * and `project.undo` takes it back.
 */
interface ProjectCommandService {
  /** Lists the occurrences of the open assembly, those of nested assemblies included. */
  @:readOnly @:name("project.list_occurrences")
  function listOccurrences(request:ListOccurrencesRequest):Result<OccurrenceList, CommandError>;

  /** Describes one occurrence: its placement, connectors, joints, mates and part. */
  @:readOnly @:name("project.inspect_occurrence")
  function inspectOccurrence(request:InspectOccurrenceRequest):Result<OccurrenceDetails, CommandError>;

  /** Counts what the open document holds. */
  @:readOnly @:name("project.summarize_scene")
  function summarizeScene():Result<ProjectSummary, CommandError>;

  /**
   * Reports every document the session has open, with the changes made to each: the project, the CAD part, the plan
   * and the CNC program.
   */
  @:readOnly @:name("project.inspect_session")
  function inspectSession():SessionSummary;

  /** Lists the open document's views and its assembly and service procedures. */
  @:readOnly @:name("project.list_presentations")
  function listPresentations():Result<PresentationList, CommandError>;

  /** Checks the source of an HXON assembly without opening it. */
  @:readOnly @:name("project.validate_assembly_hxon")
  function validateAssemblyHxon(request:AssemblySourceRequest):AssemblyCheck;

  /** Returns the HXON source of the open assembly, with the changes made to it. */
  @:readOnly @:name("project.read_assembly_hxon")
  function readAssemblyHxon():Result<AssemblySource, CommandError>;

  /** Compiles the source of an HXON assembly and opens it in place of the current document. */
  @:mutating @:name("project.compile_assembly_hxon")
  function compileAssemblyHxon(request:AssemblySourceRequest):Result<ProjectSummary, CommandError>;

  /** Shows or hides an occurrence by default. It stays in the assembly's physics and wiring. */
  @:mutating @:name("project.set_occurrence_visibility")
  function setOccurrenceVisibility(request:SetOccurrenceVisibilityRequest):Result<OccurrenceSummary, CommandError>;

  /** Adds, replaces or removes an authored view or exploded-view offset. */
  @:mutating @:name("project.apply_presentation_edit")
  function applyPresentationEdit(request:ApplyPresentationEditRequest):Result<PresentationList, CommandError>;

  /** Writes the open document to a file, with the changes made to it. */
  @:mutating @:name("project.save")
  function save(request:SaveProjectRequest):Result<SavedProject, CommandError>;

  /** Takes back the last change, or the opening of a document over another. */
  @:mutating @:name("project.undo")
  function undo():Result<ProjectSummary, CommandError>;

  /** Repeats the change last undone. */
  @:mutating @:name("project.redo")
  function redo():Result<ProjectSummary, CommandError>;
}

/** The project commands as a table for `CommandRegistry.register`. */
function projectCommands(service:ProjectCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<ProjectCommandService>(service);
