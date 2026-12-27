package projectkit.presentation;

import materia.presentation.PresentationCodec;
import materia.presentation.StepMotions;

import std.Equatable;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.MotionEvidence;
import materia.presentation.AssemblyPresentation.PartSelector;
import materia.presentation.AssemblyPresentation.PresentationMotion;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.presentation.AssemblyPresentation.ProcedureStep;
import materia.presentation.AssemblyPresentation.SectionPlane;
import materia.presentation.AssemblyPresentation.ViewCamera;
import materia.presentation.AssemblyPresentation.VisibilityMode;

struct PresentationCursor implements Equatable {
  public final view:String;
  public final explode:Float;
  public final procedure:Null<String>;
  /** Completed step count; the following step is active. */
  public final step:Int;
  public final progress:Float;

  public function new(view:String, explode:Float, procedure:Null<String>, step:Int, progress:Float) {
    this.view = view;
    this.explode = explode;
    this.procedure = procedure;
    this.step = step;
    this.progress = progress;
  }

  /** The same view and procedure position with another explode amount. */
  public function withExplode(amount:Float):PresentationCursor
    return new PresentationCursor(view, amount, procedure, step, progress);
}
typedef PresentationFrame = {
  var view:String;
  var poses:Map<String, AssemblyFrame>;
  var visibility:Map<String, VisibilityMode>;
  var highlight:Array<String>;
  var jointOverrides:Map<String, Float>;
  var sections:Array<SectionPlane>;
  var camera:ViewCamera;
  var activeStep:Null<ProcedureStep>;
  var evidence:Null<String>;
}

/** Stateless evaluation. Input poses and engineering records are never modified. */
class PresentationEvaluator {
  public static function reset(value:AssemblyPresentation):PresentationCursor {
    for (view in value.views) {
      if (view.id == value.defaultView)
        return new PresentationCursor(view.id, view.explode, null, 0, 0);
    }
    throw "Missing default presentation view";
  }
  public static function badge(evidence:MotionEvidence, fingerprint:String):String return switch evidence {
    case Illustrative:
      "Illustrative";
    case Checked(_, status, saved, _):
      saved != fingerprint ? "Stale" : status == Failed ? "Failed" : "Checked";
  }
  public static function evaluate(definition:AssemblyDefinition,
      solved:Map<String, AssemblyFrame>,
      value:AssemblyPresentation,
      cursor:PresentationCursor,
      fingerprint:String,
      playing:Bool = false):PresentationFrame {
    PresentationCodec.validate(definition, value);
    return evaluateValidated(definition, solved, value, cursor, fingerprint, playing);
  }

  @:allow(projectkit.presentation.CompiledPresentation)
  static function evaluateValidated(definition:AssemblyDefinition, solved:Map<String, AssemblyFrame>,
      value:AssemblyPresentation, cursor:PresentationCursor, fingerprint:String, playing:Bool):PresentationFrame {
    var flat = AssemblyDefinitionFlattener.flattenView(definition);
    if (cursor == null
      || !Math.isFinite(cursor.explode) || cursor.explode < 0 || cursor.explode > 1 || !Math.isFinite(cursor.progress)
      || cursor.progress < 0 || cursor.progress > 1) {
      throw "Invalid presentation cursor";
    }
    function findView(id:String):PresentationView {
      for (candidate in value.views) {
        if (candidate.id == id) return candidate;
      }
      throw "Unknown cursor view";
    }
    var view = findView(cursor.view);
    var procedure:Null<Procedure> = null;
    if (cursor.procedure != null) {
      for (candidate in value.procedures) {
        if (candidate.id == cursor.procedure) procedure = candidate;
      }
      if (procedure == null) throw "Unknown cursor procedure";
      if (cursor.step < 0 || cursor.step > procedure.steps.length) throw "Invalid procedure step";
      // The most recently referenced view remains active until the next view reference.
      for (index in 0...Math.min(cursor.step + 1, procedure.steps.length).toInt()) {
        var name = procedure.steps[index].view;
        if (name != null) view = findView(name);
      }
    }
    var activeStep:Null<ProcedureStep> = null;
    var activeEvidence:Null<String> = null;
    var highlight:Array<String> = [];
    var jointOverrides = new Map<String, Float>();
    var sections:Array<SectionPlane> = [];
    var poses = new Map<String, AssemblyFrame>();
    var visibility = new Map<String, VisibilityMode>();
    for (part in flat.occurrences) {
      var pose = solved.get(part.id);
      if (pose == null) throw 'Missing solved presentation pose "${part.id}"';
      poses.set(part.id, AssemblyFrames.compose(AssemblyFrames.identity(), pose));
      visibility.set(part.id, Shown);
    }
    for (rule in view.visibility) {
      for (id in PresentationCodec.resolve(flat, rule.select)) {
        visibility.set(id,
          rule.mode);
      }
    }
    // Flattened solves omit subassembly nodes. Recover each scope from an internal root's
    // solved pose and its authored placement within that scope. Supplied scope poses take precedence.
    var scopePoses = new Map<String, AssemblyFrame>();
    for (id => value in solved) {
      var pose = value;
      if (pose != null) scopePoses.set(id, pose);
    }
    var library = new Map<String, materia.assembly.AssemblyDefinition.AssemblySubdefinition>();
    if (definition.assemblies != null) {
      for (entry in definition.assemblies) library.set(entry.id, entry);
    }
    function scopes(members:Array<materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence>,
        prefix:String,
        authored:AssemblyFrame):Void {
      for (member in members) {
        if (member.assembly != null) {
          var id = prefix + member.id;
          var initial = AssemblyFrames.compose(authored, member.initialPose);
          if (!scopePoses.exists(id)) {
            for (leaf in flat.occurrences) {
              if (leaf.id.startsWith(id + "/")) {
                var internalChild = false;
                for (joint in flat.joints) {
                  if (joint.role == "tree" && joint.child == leaf.id
                    && joint.parent.startsWith(id + "/")) {
                    internalChild = true;
                  }
                }
                if (internalChild) continue;
                var pose = solved.get(leaf.id);
                if (pose != null) {
                  var local = AssemblyFrames.compose(AssemblyFrames.inverse(initial), leaf.initialPose);
                  scopePoses.set(id, AssemblyFrames.compose(pose, AssemblyFrames.inverse(local)));
                  break;
                }
              }
            }
          }
          var assemblyId = member.assembly;
          var nested = assemblyId == null ? null : library.get(assemblyId);
          if (nested == null) throw "Missing presentation assembly scope";
          scopes(nested.occurrences, id + "/", initial);
        }
      }
    }
    scopes(definition.occurrences, "", AssemblyFrames.identity());
    // All offsets are translations. Rotate them by the solved parent frame, never the child's rotation.
    function move(select:PartSelector, direction:AssemblyVector, scale:Float):Void {
      var parent:Null<String> = null;
      for (joint in flat.joints) {
        if (joint.child == select.occurrence && joint.role == "tree") parent = joint.parent;
      }
      if (parent == null) parent = select.occurrence.splitOnceLast("/")?.before;
      var rotation = parent == null ? null : scopePoses.get(parent);
      var delta = rotation == null ? direction : AssemblyVector.of(AssemblyFrames.transformVector(rotation,
        direction.x,
        direction.y,
        direction.z));
      for (id in PresentationCodec.resolve(flat, select)) {
        var pose = poses.get(id);
        if (pose == null) throw "Missing display pose";
        poses.set(id, AssemblyFrames.translated(pose, delta.x * scale, delta.y * scale, delta.z * scale));
      }
    }
    if (!playing) {
      var stages = 1;
      for (offset in value.explode) stages = Math.max(stages, offset.stage).toInt();
      for (offset in value.explode) {
        move(offset.select,
          offset.direction,
          offset.distance * Math.max(0, Math.min(1, cursor.explode * stages - offset.stage + 1)));
      }
      if (procedure != null) {
        var removed = new Map<String, PresentationMotion>();
        if (procedure.start == Disassembled) {
          for (step in procedure.steps) {
            for (member in StepMotions.members(step.action)) {
              for (id in PresentationCodec.resolve(flat,
                member.select)) {
                removed.set(id,
                  member.motion);
              }
            }
          }
        }
        for (index in 0...cursor.step) {
          var action = procedure.steps[index].action;
          if (!StepMotions.failed(action)) {
            for (member in StepMotions.members(action)) {
              for (id in PresentationCodec.resolve(flat,
                member.select)) {
                if (StepMotions.installing(action)) removed.remove(id);
                else removed.set(id, member.motion);
              }
            }
          }
          if (action is SetJoints(coordinates)) {
            for (coordinate in coordinates) jointOverrides.set(coordinate.joint, coordinate.value);
          }
        }
        for (id in removed.keys()) visibility.set(id, Hidden);
        if (cursor.step < procedure.steps.length) {
          var step = procedure.steps[cursor.step];
          activeStep = step;
          for (select in step.highlight) {
            for (id in PresentationCodec.resolve(flat,
              select)) {
              if (!highlight.contains(id)) highlight.push(id);
            }
          }
          for (member in StepMotions.members(step.action)) {
            var select = member.select, motion = member.motion;
            var evidence = badge(motion.evidence, fingerprint);
            // A group's badge reflects its weakest evidence.
            if (activeEvidence == null || evidence == "Failed" || (evidence == "Stale" && activeEvidence != "Failed")
              || (evidence == "Illustrative" && activeEvidence == "Checked")) {
              activeEvidence = evidence;
            }
            var t = StepMotions.installing(step.action) ? 1 - cursor.progress : cursor.progress;
            if (StepMotions.failed(step.action)) t = StepMotions.installing(step.action) ? 1 : 0;
            var segment = t * (motion.path.length - 1);
            var index = Math.min(motion.path.length - 2, Math.floor(segment)).toInt();
            var a = motion.path[index], b = motion.path[index + 1], blend = segment - index;
            move(select,
              new AssemblyVector(a.x + (b.x - a.x) * blend, a.y + (b.y - a.y) * blend, a.z + (b.z - a.z) * blend), 1);
            for (id in PresentationCodec.resolve(flat, select)) visibility.set(id, Shown);
          }
        }
      }
    }
    for (plane in view.sections) {
      var pose = plane.occurrence == null ? AssemblyFrames.identity() : poses.get(plane.occurrence);
      if (pose == null) throw "Missing section frame";
      var point = AssemblyFrames.transformPoint(pose, plane.point.x, plane.point.y, plane.point.z);
      var normal = AssemblyFrames.transformPoint(new AssemblyFrame(0, 0, 0, pose.qx, pose.qy, pose.qz, pose.qw),
        plane.normal.x,
        plane.normal.y,
        plane.normal.z);
      sections.push({occurrence: null, point: AssemblyVector.of(point), normal: AssemblyVector.of(normal)});
    }
    var display = view.displayTransform;
    if (display != null) {
      for (id in poses.keys()) {
        var pose = poses.get(id);
        if (pose != null) poses.set(id, AssemblyFrames.compose(display, pose));
      }
      sections = [for (plane in sections) {
        occurrence: plane.occurrence,
        point: AssemblyVector.of(AssemblyFrames.transformPoint(display, plane.point.x, plane.point.y, plane.point.z)),
        normal: AssemblyVector.of(AssemblyFrames.transformVector(display, plane.normal.x, plane.normal.y,
          plane.normal.z))
      }];
    }
    return {
      view: view.id,
      poses: poses,
      visibility: visibility,
      highlight: highlight,
      jointOverrides: jointOverrides,
      sections: sections,
      camera: view.camera,
      activeStep: activeStep,
      evidence: activeEvidence
    };
  }
}
