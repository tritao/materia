package materia.commands;

import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PartSelector;
import materia.presentation.AssemblyPresentation.PresentationView;
import std.rpc.ServiceDispatch;

@:wire struct ListOccurrencesRequest {
  /** Only this occurrence and those nested in it, such as `cell/gripper`. */
  @:id(1) public final under:Null<String> = null;
  /** How many matches to skip. */
  @:id(2) public final offset:Int = 0;
  /** The most to return. */
  @:id(3) public final limit:Int = 200;
}

@:wire struct OccurrenceSummary {
  @:id(1) public final id:String;
  /** The component it places. */
  @:id(2) public final component:String;
  @:id(3) public final visible:Bool;
  @:id(4) public final group:Null<String>;
}

@:wire struct OccurrenceList {
  /** How many match, returned or not. */
  @:id(1) public final total:Int;
  @:id(2) public final occurrences:Array<OccurrenceSummary>;
}

@:wire struct InspectOccurrenceRequest {
  /** The occurrence's ID, with the path of the assemblies it is nested in. */
  @:id(1) public final occurrence:String;
}

@:wire struct PartSummary {
  @:id(1) public final name:String;
  @:id(2) public final material:Null<String>;
  @:id(3) public final massKg:Null<Float>;
  @:id(4) public final triangles:Int;
}

@:wire struct OccurrenceDetails {
  @:id(1) public final occurrence:AssemblyComponentOccurrence;
  @:id(2) public final connectors:Array<AssemblyConnector>;
  /** The joints that move it or that it carries. */
  @:id(3) public final joints:Array<KinematicJoint>;
  @:id(4) public final mates:Array<AssemblyMate>;
  /** Its geometry, when the document has any. */
  @:id(5) public final part:Null<PartSummary>;
}

@:wire struct AssemblySourceRequest {
  /** The text of an `.assembly.hxd` file. */
  @:id(1) public final source:String;
}

@:wire struct ProjectSummary {
  /** The assembly's ID. */
  @:id(1) public final assembly:String;
  @:id(2) public final lengthUnit:String;
  /** Occurrences, those of nested assemblies included. */
  @:id(3) public final occurrences:Int;
  @:id(4) public final hiddenOccurrences:Int;
  @:id(5) public final components:Int;
  @:id(6) public final joints:Int;
  @:id(7) public final mates:Int;
  /** Parts with geometry; an assembly opened from HXD has none. */
  @:id(8) public final parts:Int;
  @:id(9) public final views:Int;
  @:id(10) public final procedures:Int;
}

@:wire struct AssemblyCheck {
  @:id(1) public final valid:Bool;
  /** What is wrong with an invalid source. */
  @:id(2) public final problem:Null<String>;
  @:id(3) public final summary:Null<ProjectSummary>;
}

@:wire struct AssemblySource {
  @:id(1) public final source:String;
}

@:wire struct ViewSummary {
  @:id(1) public final id:String;
  @:id(2) public final label:String;
  /** Written by a person, not by the project's generator: only these can be replaced or removed. */
  @:id(3) public final authored:Bool;
  /** How far apart it shows the parts, from 0 to 1. */
  @:id(4) public final explode:Float;
}

@:wire struct ProcedureSummary {
  @:id(1) public final id:String;
  @:id(2) public final label:String;
  @:id(3) public final authored:Bool;
  /** The steps' titles, in order. */
  @:id(4) public final steps:Array<String>;
}

@:wire struct PresentationList {
  @:id(1) public final defaultView:String;
  @:id(2) public final views:Array<ViewSummary>;
  @:id(3) public final procedures:Array<ProcedureSummary>;
}

@:wire struct SetOccurrenceVisibilityRequest {
  /** An occurrence of the document's own assembly, not of one nested in it. */
  @:id(1) public final occurrence:String;
  @:id(2) public final visible:Bool;
}

/** A change to the authored views and display offsets. */
@:wire enum PresentationEdit {
  /** Adds a view, or replaces the authored one with its ID. */
  @:id(1) SaveView(view:PresentationView);
  @:id(2) RemoveView(view:String);
  /** Sets how the selected parts move apart in exploded views. */
  @:id(3) SetExplode(offset:ExplodeOffset);
  @:id(4) ClearExplode(select:PartSelector);
}

@:wire struct ApplyPresentationEditRequest {
  @:id(1) public final edit:PresentationEdit;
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

  /** Lists the open document's views and its assembly and service procedures. */
  @:readOnly @:name("project.list_presentations")
  function listPresentations():Result<PresentationList, CommandError>;

  /** Checks the source of an HXD assembly without opening it. */
  @:readOnly @:name("project.validate_assembly_hxd")
  function validateAssemblyHxd(request:AssemblySourceRequest):AssemblyCheck;

  /** Returns the source of the open HXD assembly, with the changes made to it. */
  @:readOnly @:name("project.read_assembly_hxd")
  function readAssemblyHxd():Result<AssemblySource, CommandError>;

  /** Compiles the source of an HXD assembly and opens it in place of the current document. */
  @:mutating @:name("project.compile_assembly_hxd")
  function compileAssemblyHxd(request:AssemblySourceRequest):Result<ProjectSummary, CommandError>;

  /** Shows or hides an occurrence by default. It stays in the assembly's physics and wiring. */
  @:mutating @:name("project.set_occurrence_visibility")
  function setOccurrenceVisibility(request:SetOccurrenceVisibilityRequest):Result<OccurrenceSummary, CommandError>;

  /** Adds, replaces or removes an authored view or exploded-view offset. */
  @:mutating @:name("project.apply_presentation_edit")
  function applyPresentationEdit(request:ApplyPresentationEditRequest):Result<PresentationList, CommandError>;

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
