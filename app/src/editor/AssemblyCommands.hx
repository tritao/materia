package app.editor;

import app.Main.ReferenceEditorApp;
import app.MatePickTool;
import haxeon.ui.core.Command;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;

/** Assembly mate commands: each starts picking two faces for a mate of its kind in the perspective viewport. */
@:access(app.Main.ReferenceEditorApp) class AssemblyCommands {
  public static function install(app:ReferenceEditorApp):Void {
    registerMate(app, "assembly.mate-planar", "Mate faces: Planar", AssemblyMateKind.Planar);
    registerMate(app, "assembly.mate-coaxial", "Mate faces: Coaxial", AssemblyMateKind.Coaxial);
    registerMate(app, "assembly.mate-parallel", "Mate faces: Parallel", AssemblyMateKind.Parallel);
    registerMate(app, "assembly.mate-perpendicular", "Mate faces: Perpendicular", AssemblyMateKind.Perpendicular);
    app.commands.register(new Command("assembly.check-interference", "Check interference", () -> {
      try app.log(InterferenceResults.summary(app.session.checkInterference()))
      catch (error:Exception) app.log("Could not check interference: " + error.message);
      app.invalidateView();
    }, null, () -> app.session.canCheckInterference() && !app.documents.blocked()));
    app.commands.register(new Command("assembly.convert-to-joint", "Make the mates a joint", () -> {
      var id = app.scene.selectedId;
      if (id == null) return;
      final project = app.session.mechanical;
      if (project != null) {
        final mate = app.session.prismaticCandidate(id);
        if (mate == null) return;
        switch app.session.makePrismatic(project.current.source, mate) {
          case Ok(_):
            app.session.placementError = null;
            app.log("Made a prismatic joint from mate " + mate.id);
          case Err(reason):
            app.session.rejectMateEdit(mate.id, reason);
            app.log("Could not make a joint: " + reason);
        }
        app.invalidateView();
        return;
      }
      try {
        var joint = app.session.convertMatesToJoint(id);
        app.log("Mates replaced by joint " + joint);
      } catch (error:Exception) {
        app.log("Could not make a joint: " + '$error');
      }
      app.documentChanged();
    }, null, () -> {
      var id = app.scene.selectedId;
      if (id == null) return false;
      if (app.session.mechanical != null) return !app.documents.blocked()
        && app.session.prismaticCandidate(id) != null;
      if (!app.canEditObjects()) return false;
      var joint = app.session.assemblyMateJoint(id);
      return joint != null && joint.type != null;
    }));
  }

  static function registerMate(app:ReferenceEditorApp, id:String, label:String, kind:AssemblyMateKind):Void {
    app.commands.register(new Command(id, label, () -> {
      var viewport = app.perspectiveViewport;
      if (viewport == null) return;
      viewport.beginMatePick(new MatePickTool(app.session, kind));

    }, null, () -> app.perspectiveViewport != null && !app.documents.blocked()
      && ((app.canEditObjects() && app.session.canMateFaces())
      || (kind == AssemblyMateKind.Coaxial && app.session.canSaveAssembly()))));
  }
}
