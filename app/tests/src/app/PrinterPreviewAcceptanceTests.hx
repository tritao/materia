package app;

import app.Main.ReferenceEditorApp;
import app.project.MateriaProjectRunner;
import app.simulation.ApplicationPresentationSnapshot;
import app.simulation.ApplicationSimulation;
import app.simulation.ProjectKinematicPreview;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.project.CanonicalJson;
import nativekit.sim.SimulationFidelity;

/** Real generated CAD/model adapter, viewport presentation and Play admission. */
@:access(app.Main.ReferenceEditorApp)
class PrinterPreviewAcceptanceTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function scrub(preview:ProjectKinematicPreview, seconds:Float):Void {
    preview.cursor.seek(seconds);
    var deadline = std.time.Clock.unixTime() + 30.0;
    while (preview.cursor.playing && std.time.Clock.unixTime() < deadline) {
      preview.cursor.pump();
      std.time.Clock.sleep(0.001);
    }
    check(preview.cursor.failure == null, 'geometry preview failed: ${preview.cursor.failure}');
    check(!preview.cursor.playing && Math.abs(preview.cursor.time - seconds) < 1e-9,
      "geometry seek reaches its exact plan time");
  }

  public static function run(root:String):Void {
    var manifest =
      std.fs.Files.canonical(root + "/manufacturing/machinekit/examples/printer/materia.project.hxon").unwrap()
      .toString();
    var generated = MateriaProjectRunner.loadProject(manifest);
    var job = generated.printJob;
    if (job == null) throw "Printer fixture has no print job";
    // A short test program, preserving the generated machine/drive data.
    job.source =
      "G21\nG90\nM82\nG92 E0\nG1 X115 Y110 Z0.6 F3000\n;LAYER_CHANGE\n;Z:0.6\n;HEIGHT:0.2\n;TYPE:External perimeter\nG1 X120 Y110 E0.2 F1200\n";
    var buildDir = root + "/app/tests/project-source/build";
    if (!std.fs.Files.metadata(buildDir).isOk()) std.fs.Files.createDirectory(buildDir).unwrap();
    var tempDir = buildDir + "/sf5";
    if (!std.fs.Files.metadata(tempDir).isOk()) std.fs.Files.createDirectory(tempDir).unwrap();
    var editor = new ReferenceEditorApp(null, tempDir + "/preview-workspace.json");
    defer editor.dispose();
    editor.session.openGeneratedProject(generated, manifest);
    editor.documentChanged();
    editor.previewFidelity = SimulationFidelity.Kinematic;
    check(editor.commands.execute("sim.preview"), "the editor exposes the preview command");
    var preview = editor.kinematicPreview;
    if (preview == null) throw 'Preview did not open: ${editor.logLines.join(" | ")}';
    check(!editor.simulation.isActive() && editor.simulation.activeSession() == null,
      "geometry preview creates no application physics/device session");
    var initial = CanonicalJson.write(preview.poses());
    scrub(preview, 0.05);
    var posed = CanonicalJson.write(preview.poses());
    check(posed != initial, "CAD poses follow the certified motion");
    scrub(preview, 0);
    check(CanonicalJson.write(preview.poses()) == initial, "backward scrub restores all CAD part poses");
    scrub(preview, 0.05);
    check(CanonicalJson.write(preview.poses()) == posed, "CAD replay is bit-identical after a backward seek");
    preview.cursor.resume();
    var materialDeadline = std.time.Clock.unixTime() + 30.0;
    while (!preview.cursor.completed && std.time.Clock.unixTime() < materialDeadline) {
      preview.cursor.pump();
      preview.present();
      std.time.Clock.sleep(0.001);
    }
    check(preview.cursor.completed && preview.cursor.failure == null, "the deposition fixture completes");
    var material = preview.stock;
    if (material == null) throw "Preview did not create material stock";
    var volume = material.stock.volume(), endTime = preview.cursor.time, beads = material.beads;
    check(material.beads > 0 && volume > 0, "planned filament creates deposited material");
    var mesh = material.geometry();
    check(mesh.vertexCount() > 0, "preview material has a visible contour mesh");
    scrub(preview, 0);
    var empty = preview.stock;
    if (empty == null) throw "Rewind did not reset material stock";
    check(empty.stock.volume() == 0 && empty.beads == 0, "rewind removes material from the future");
    // Non-grid forward stops must not change the stock at the same final clock.
    scrub(preview, 0.011);
    scrub(preview, 0.037);
    scrub(preview, endTime);
    var rebuilt = preview.stock;
    if (rebuilt == null) throw "Replay lost its material stock";
    check(rebuilt.stock.volume() == volume && rebuilt.beads == beads,
      "material volume and bead count are identical after rewind and irregular forward scrubs");
    materialDeadline = std.time.Clock.unixTime() + 30.0;
    while (preview.needsFrame() && std.time.Clock.unixTime() < materialDeadline) {
      preview.present();
      std.time.Clock.sleep(0.001);
    }
    check(!preview.needsFrame(), "current material meshes finish publishing after a scrub");
    var snapshot = new ApplicationPresentationSnapshot(null,
      [],
      preview.poses(),
      SimulationFidelity.Kinematic,
      0,
      null,
      preview.cursor.time,
      preview.cursor.revision);
    check(snapshot.fidelity == SimulationFidelity.Kinematic && snapshot.simulationTime == preview.cursor.time,
      "the viewport snapshot carries geometry fidelity and its plan clock");
    editor.simulation.setBackend(ApplicationSimulation.MUJOCO);
    editor.simulation.setFidelity(SimulationFidelity.Ideal);
    check(editor.commands.execute("sim.play"), "Play remains a distinct command");
    check(editor.kinematicPreview == null && editor.simulation.fidelity == SimulationFidelity.Physical,
      "Play closes geometry preview and requests Physical regardless of preview selection");
    var deadline = std.time.Clock.unixTime() + 90.0;
    while (editor.simulationBuild != null && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.001);
    }
    check(editor.simulation.isActive(), 'physical preparation succeeds: ${editor.logLines.join(" | ")}');
    var active = editor.simulation.activeSession();
    if (active == null) throw "Play installed no simulation session";
    active.acceptance("editor Physical Play", SimulationFidelity.Physical)
      .check(active.fidelity == SimulationFidelity.Physical, "Play installs an actual Physical session");
    editor.stopSimulation();
    deadline = std.time.Clock.unixTime() + 60.0;
    while (editor.simulationStop != null && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.001);
    }
    check(!editor.simulation.isActive() && editor.simulationStop == null, "Stop retires the physical session");
    println("Printer editor fidelity acceptance passed");
  }

  /**
   * The CNC panel of a project with a print job, before any printer is connected: the simulated print and the real printer
   * are told apart, orders that make no sense yet are disabled, and a missing address is told in the status bar.
   */
  public static function checkPrinterPanel(root:String):Void {
    var manifest =
      std.fs.Files.canonical(root
      + "/manufacturing/machinekit/examples/printer/materia.project.hxon").unwrap().toString();
    var runtime = Runtime.start();
    var fonts = FontCollection.create();
    fonts.addDefaultFonts();
    var editor = new ReferenceEditorApp(fonts,
      "/tmp/materia-printer-panel-" + std.process.Environment.id() + "/workspace.json");
    editor.session.openGeneratedProject(MateriaProjectRunner.loadProject(manifest), manifest);
    editor.documentChanged();
    editor.workspace.setRoot(haxeon.ui.docking.DockNode.Panel("perspective"));
    check(editor.commands.execute("workspace.show.cnc") && editor.workspace.isOpen("cnc"),
      "a command brings the CNC panel back");
    var frame = new LayoutFrame(1600, 1000);
    editor.submit(frame);
    var shown = editor.submit(frame);
    function shows(text:String):Bool return tests.UiQuery.first(shown, node -> node.text == text) != null;
    function enabled(label:String):Bool {
      var states = tests.UiQuery.require(shown, label, AccessibilityRole.Button).semantics?.states;
      return states != null && !states.contains(haxeon.ui.semantics.Semantics.AccessibilityState.Disabled);
    }
    check(shows("REAL PRINTER") && shows("Printer: Not connected") && shows("SIMULATED PRINT"),
      "the real printer and the simulated print have sections of their own");
    check(enabled("Connect") && enabled("Upload & print…"), "a project with a print can connect and send it");
    check(!enabled("Pause print") && !enabled("Resume print") && !enabled("Cancel print…"),
      "nothing prints, so there is nothing to pause, resume or cancel");
    check(!editor.commands.execute("printer.mirror") && !editor.mirrorPrinter, "there is no printer to mirror yet");
    editor.commands.execute("printer.connect");
    shown = editor.submit(frame);
    check(tests.UiQuery.first(shown, node -> node.text != null && node.text.contains("Set the printer's address"))
      != null, "connecting without an address says so in the status bar");
    check(enabled("Open printer settings") && editor.commands.execute("printer.settings"),
      "the settings are one click from Connect");
    check(editor.settingsPanel?.selectedCategory == "machine/printer", "they open at the printer's own");
    editor.closeSettings();
    checkMirrorOutlivesCommands(editor);
    editor.dispose();
    fonts.dispose();
    runtime.dispose();
    println("printer panel: sections, orders, a missing address and the mirror checked");
  }

  /** The editor registers the printer's commands again for other documents: the new ones end a mirror the old ones began. */
  static function checkMirrorOutlivesCommands(editor:ReferenceEditorApp):Void {
    var job = editor.session.printJob;
    if (job == null) throw "the printer project has no print to mirror";
    var axis = job.axes[0];
    function at():Null<Float> {
      var state = editor.session.projectAssemblyState;
      if (state != null) {
        for (joint in state.jointCoordinates) {
          if (joint.joint == axis) return joint.value;
        }
      }
      return null;
    }
    var design = at(),
      cold = new processkit.moonraker.MoonrakerStatus.MoonrakerHeater(temperature: 20.0, target: 0.0),
      position = [
        30.0,
        20.0,
        5.0,
        3.0
      ];
    check(design != null, "the printer's X axis has a pose");
    editor.startPrinterMirror();
    var follow = editor.printerLink.onStatus;
    if (follow != null) {
      follow(new processkit.moonraker.MoonrakerStatus("printing", "part.gcode", 0.5, position, 0.0,
        0.0,
        position, cold, cold, ""));
    }
    check(editor.mirrorPrinter && at() != design, "the model follows the machine");
    var again = new haxeon.ui.core.CommandRegistry();
    app.editor.MachiningCommands.register(again, editor);
    check(again.execute("printer.mirror") && !editor.mirrorPrinter && at() == design,
      "ending the mirror puts the design pose back");
  }
}
