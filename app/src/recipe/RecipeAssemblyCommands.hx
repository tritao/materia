package app.recipe;

import app.core.workbench.Workbench.WorkbenchHost;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;

/** Legacy recipe assembly commands: face mating, interference checks, and converting mates to joints. */
class RecipeAssemblyCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (!(host is EditorWorkbenchHost)) return;
    registerEditor(commands, host);
  }

  static function registerEditor(commands:CommandRegistry, host:EditorWorkbenchHost):Void {
    registerMate(commands, host, "assembly.mate-planar", "Mate faces: Planar", AssemblyMateKind.Planar);
    registerMate(commands, host, "assembly.mate-coaxial", "Mate faces: Coaxial", AssemblyMateKind.Coaxial);
    registerMate(commands, host, "assembly.mate-parallel", "Mate faces: Parallel", AssemblyMateKind.Parallel);
    registerMate(commands, host, "assembly.mate-perpendicular", "Mate faces: Perpendicular",
      AssemblyMateKind.Perpendicular);
    commands.register(Command("assembly.check-interference", "Check interference", () -> {
      try host.log(InterferenceResults.summary(host.session.checkInterference()))
      catch (error:Exception) host.log("Could not check interference: " + error.message);
      host.invalidateView();
    }, null, () -> host.session.canCheckInterference() && !host.documents.blocked()));
    function canConvert():Bool {
      final id = host.scene.selectedId;
      if (id == null) return false;
      return switch host.session.assemblyAuthority() {
        case LinkedAssembly(_):
          !host.documents.blocked()
            && (host.session.prismaticCandidate(id) != null || host.session.revoluteCandidate(id) != null);
        case GeneratedAssembly:
          if (!host.canEditObjects()) {
            false;
          } else {
            final joint = host.session.assemblyMateJoint(id);
            joint != null && joint.type != null;
          }
        case NoAssembly: false;
      };
    }
    commands.register(Command("assembly.convert-to-joint", "Make the mates a joint", () -> {
      final id = host.scene.selectedId;
      if (id == null || !canConvert()) return;
      switch host.session.assemblyAuthority() {
        case LinkedAssembly(project):
          // A mate leaves at most one of the two motions free.
          final slide = host.session.prismaticCandidate(id);
          final mate = slide ?? host.session.revoluteCandidate(id);
          if (mate == null) return;
          final base = project.current.source;
          switch slide != null ? host.session.makePrismatic(base, mate) : host.session.makeRevolute(base, mate) {
            case Ok(_):
              host.session.placementError = null;
              host.log('Made a ${slide != null ? "prismatic" : "revolute"} joint from mate ${mate.id}');
            case Err(reason):
              host.session.rejectMateEdit(mate.id, reason);
              host.log("Could not make a joint: " + reason);
          }
          host.invalidateView();
        case GeneratedAssembly:
          try {
            final joint = host.session.convertMatesToJoint(id);
            host.log("Mates replaced by joint " + joint);
          } catch (error:Exception) {
            host.log("Could not make a joint: " + '$error');
          }
          host.documentChanged();
        case NoAssembly:
      }
    }, null, canConvert));
  }

  static function registerMate(commands:CommandRegistry, host:EditorWorkbenchHost, id:String, label:String,
      kind:AssemblyMateKind):Void {
    function available():Bool {
      if (host.perspectiveViewport == null || host.documents.blocked() || host.session.activeInsertion() != null) {
        return false;
      }
      return switch host.session.assemblyAuthority() {
        case LinkedAssembly(_): kind == AssemblyMateKind.Coaxial && host.session.canSaveAssembly();
        case GeneratedAssembly: host.canEditObjects() && host.session.canMateFaces();
        case NoAssembly: false;
      };
    }
    commands.register(Command(id, label, () -> {
      final viewport = host.perspectiveViewport;
      if (viewport == null || !available()) return;
      viewport.beginMatePick(MatePickTool(host.session, kind));
    }, null, available));
  }
}
