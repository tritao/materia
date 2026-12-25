package app;

import app.RecipeProject.RecipeProjection;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.LinkedAssemblyEdit.LinkedAssemblyProposal;
import projectkit.authoring.ProjectModel.ProjectLink;

/** Unpublished occurrence. Only detached bounds survive preview generation. */
class PartInsertion implements std.Observable {
  final view:RecipeProjection;
  final proposal:LinkedAssemblyProposal;
  final parts:Map<String, String>;
  final box:Array<Array<Float>>;
  public final label:String;
  public final id:String;
  public private(set) var pose:Array<Float> = [0.0, 0.0, 0.0, 0.0];

  function new(view:RecipeProjection, proposal:LinkedAssemblyProposal, label:String, parts:Map<String, String>,
      box:Array<Array<Float>>) {
    this.view = view;
    this.proposal = proposal;
    this.label = label;
    this.parts = parts;
    this.box = box;
    id = proposal.id;
  }

  public static function begin(session:ProjectDocumentSession, project:RecipeProject,
      link:ProjectLink):Result<PartInsertion, String> {
    final view = project.current;
    _ = try SubassemblyEdit.editable(session, project, view.source);
    final proposal = try LinkedAssemblyEdit.insertPart(view.source, link.label, link.id);
    final item = try SubassemblyEdit.read(session, proposal);
    final source = try LinkedAssemblyEdit.publish(view.source, proposal, item.parts);
    try {
      final preview = RecipeProjection.prepare(source, null);
      defer preview.dispose();
      final bounds = preview.occurrenceInstance(proposal.id).shape().bounds();
      final low = bounds.get_min(), high = bounds.get_max();
      final box = [for (i in 0...8)[
        (i & 1) == 0 ? low.get_x() : high.get_x(),
        (i & 2) == 0 ? low.get_y() : high.get_y(),
        (i & 4) == 0 ? low.get_z() : high.get_z()
      ]];
      return Ok(new PartInsertion(view, proposal, link.label, item.parts, box));
    } catch (error:Exception) return Err(error.message);
  }

  public function live(session:ProjectDocumentSession):Bool
    return session.insertion == this && session.mechanical?.current == view && !view.isClosed()
      && session.canSaveRecipeAssembly();

  public function key():String return label + ":" + pose.join(",");

  public function place(axis:Int, value:Float):Void {
    if (axis < 0 || axis >= pose.length || !Math.isFinite(value)) return;
    final next = pose.copy();
    next[axis] = value;
    pose = next;
  }

  public function corners():Array<Array<Float>> {
    final angle = pose[3] * Math.PI / 180;
    final c = Math.cos(angle), s = Math.sin(angle);
    return [for (p in box)[pose[0] + p[0] * c - p[1] * s, pose[1] + p[0] * s + p[1] * c, pose[2] + p[2]]];
  }

  internal function positioned(source:machinekit.authoring.RecipeDocument,
      current:Map<String, String>):Result<machinekit.authoring.RecipeDocument, String> {
    for (key => value in parts) if (current.get(key) != value)
      return Err("Linked geometry changed. Cancel and insert again.");
    var next = source;
    for (i in 0...pose.length) if (pose[i] != 0)
      next = try next.setPlacement(id, PlacementGizmo.axes[i], pose[i]);
    return Ok(next);
  }

  public function commit(session:ProjectDocumentSession):Result<String, String> {
    final project = session.mechanical;
    if (project == null || !live(session)) return Err("Stale part insertion");
    _ = try SubassemblyEdit.apply(session, project, view.source, proposal, this);
    return Ok(id);
  }
}
