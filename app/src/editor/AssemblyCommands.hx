package app.editor;

import app.MatePickTool;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;

/**
 * The assembly workbench's commands: mates, each of which starts picking two faces in the perspective viewport, and the
 * extrusion library.
 */
class AssemblyCommands {
  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    commands.register(new Command("extrusion.mount-selected", "Mount selected extrusion accessory…", () -> {
      try {
        host.extrusionBrowser.useExisting(host.scene, host.scene.selectedId);
        host.extrusionBrowser.motedisEnabled = false;
        host.extrusionBrowser.scheduleEnabled = false;
        host.extrusionBrowser.frameEnabled = false;
        host.workspace.open("extrusions", "hierarchy");
        host.workspace.activate("extrusions");
        host.invalidateView();
      } catch (failure:Exception) host.reportFailure("Could not mount accessory: " + '$failure');
    }, null, () -> {
      if (!host.canEditObjects()) return false;
      var model = host.scene.extrusionPlacement.model(host.scene.selectedId);
      return model != null && (model.component() is machinekit.extrusion.ExtrusionAccessory);
    }));
    commands.register(new Command("extrusion.frame-edit", "Edit current extrusion frame…", () -> {
      var frame = host.session.extrusionFrameSettings();
      if (frame == null) return;
      host.extrusionBrowser.loadFrame(frame);
      host.extrusionBrowser.frameEnabled = true;
      host.extrusionBrowser.motedisEnabled = false;
      host.extrusionBrowser.scheduleEnabled = false;
      host.extrusionBrowser.mountEnabled = false;
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }, null, () -> host.canEditObjects() && host.session.extrusionFrameSettings() != null));
    commands.register(new Command("motedis.browse", "Motedis product catalog…", () -> {
      host.extrusionBrowser.motedisEnabled = true;
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
    commands.register(new Command("extrusion.detach", "Detach from slot", () -> {
      host.runSceneEdit("Could not detach accessory", () -> host.scene.detachExtrusion(host.scene.selectedId));
    }, null, () -> host.canEditObjects() && host.scene.extrusionPlacement.isMounted(host.scene.selectedId)));
    commands.register(new Command("extrusion.browse", "Extrusion library…", () -> {
      host.workspace.open("extrusions", "hierarchy");
      host.workspace.activate("extrusions");
      host.invalidateView();
    }));
    registerMate(commands, host, "assembly.mate-planar", "Mate faces: Planar", AssemblyMateKind.Planar);
    registerMate(commands, host, "assembly.mate-coaxial", "Mate faces: Coaxial", AssemblyMateKind.Coaxial);
    registerMate(commands, host, "assembly.mate-parallel", "Mate faces: Parallel", AssemblyMateKind.Parallel);
    registerMate(commands, host, "assembly.mate-perpendicular", "Mate faces: Perpendicular",
      AssemblyMateKind.Perpendicular);
    commands.register(new Command("assembly.check-interference", "Check interference", () -> {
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
          if (!host.canEditObjects()) false;
          else {
            final joint = host.session.assemblyMateJoint(id);
            joint != null && joint.type != null;
          }
        case NoAssembly: false;
      }
    }
    commands.register(new Command("assembly.convert-to-joint", "Make the mates a joint", () -> {
      var id = host.scene.selectedId;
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
            var joint = host.session.convertMatesToJoint(id);
            host.log("Mates replaced by joint " + joint);
          } catch (error:Exception) {
            host.log("Could not make a joint: " + '$error');
          }
          host.documentChanged();
        case NoAssembly:
      }
    }, null, canConvert));
  }

  static function registerMate(commands:CommandRegistry, host:WorkbenchHost, id:String, label:String,
      kind:AssemblyMateKind):Void {
    function available():Bool {
      if (host.perspectiveViewport == null || host.documents.blocked() || host.session.activeInsertion() != null)
        return false;
      return switch host.session.assemblyAuthority() {
        case LinkedAssembly(_): kind == AssemblyMateKind.Coaxial && host.session.canSaveAssembly();
        case GeneratedAssembly: host.canEditObjects() && host.session.canMateFaces();
        case NoAssembly: false;
      }
    }
    commands.register(new Command(id, label, () -> {
      var viewport = host.perspectiveViewport;
      if (viewport == null || !available()) return;
      viewport.beginMatePick(new MatePickTool(host.session, kind));
    }, null, available));
  }
}
