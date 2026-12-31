package app;

import app.core.testing.UiQuery;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineJobs;
import materia.machine.printing.ui.PrintJobCapability;
import materia.machine.process.printing.ProjectKinematicPreview;
import materia.machine.sim.ui.ApplicationPresentationSnapshot;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.testing.CoreXyPrinterPreviewFixture;
import materia.project.CanonicalJson;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.SimulationFidelity;

/** Real generated CAD/model adapter, viewport presentation and Play admission. */
@:access(app.EditorApp)
class PrinterPreviewAcceptanceTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function scrub(preview:ProjectKinematicPreview, seconds:Float):Void {
    preview.cursor.seek(seconds);
    final deadline = std.time.Clock.unixTime() + 30.0;
    while (preview.cursor.playing && std.time.Clock.unixTime() < deadline) {
      preview.cursor.pump();
      std.time.Clock.sleep(0.001);
    }
    check(preview.cursor.failure == null, 'geometry preview failed: ${preview.cursor.failure}');
    check(!preview.cursor.playing && Math.abs(preview.cursor.time - seconds) < 1e-9,
      "geometry seek reaches its exact plan time");
  }

  public static function run(root:String):Void {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer());
    final job = MachineJobs.printJob(generated);
    if (job == null) throw "Printer fixture has no print job";
    // A short test program, preserving the generated machine/drive data.
    job.source =
      "G21\nG90\nM82\nG92 E0\nG1 X115 Y110 Z0.6 F3000\n;LAYER_CHANGE\n;Z:0.6\n;HEIGHT:0.2\n;TYPE:External perimeter\nG1 X120 Y110 E0.2 F1200\n";
    final buildDir = root + "/app/tests/project-source/build";
    if (!std.fs.Files.metadata(buildDir).isOk()) std.fs.Files.createDirectory(buildDir).unwrap();
    final tempDir = buildDir + "/sf5";
    if (!std.fs.Files.metadata(tempDir).isOk()) std.fs.Files.createDirectory(tempDir).unwrap();
    final editor = EditorApp(null, tempDir + "/preview-workspace.json");
    defer editor.dispose();
    editor.session.openGeneratedProject(generated, null);
    editor.documentChanged();
    materia.sim.ui.SimulationHostState.of(editor).chosenPreviewFidelity = SimulationFidelity.Kinematic;
    check(editor.commands.execute("sim.preview"), "the editor exposes the preview command");
    final preview = (materia.sim.ui.SimulationHostState.of(editor).kinematicPreview as? materia.machine.printing
      .ui.KinematicGeometryPreview)?.project;
    if (preview == null) throw 'Preview did not open: ${editor.logLines.join(" | ")}';
    check(!ApplicationSimulation.of(editor).isActive()
      && ApplicationSimulation.of(editor).activeSession() == null,
      "geometry preview creates no application physics/device session");
    final initial = CanonicalJson.write(preview.poses());
    scrub(preview, 0.05);
    final posed = CanonicalJson.write(preview.poses());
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
    final material = preview.stock;
    if (material == null) throw "Preview did not create material stock";
    final volume = material.stock.volume();
    final endTime = preview.cursor.time;
    final beads = material.beads;
    check(material.beads > 0 && volume > 0, "planned filament creates deposited material");
    final mesh = material.geometry();
    check(mesh.vertexCount() > 0, "preview material has a visible contour mesh");
    scrub(preview, 0);
    final empty = preview.stock;
    if (empty == null) throw "Rewind did not reset material stock";
    check(empty.stock.volume() == 0 && empty.beads == 0, "rewind removes material from the future");
    // Non-grid forward stops must not change the stock at the same final clock.
    scrub(preview, 0.011);
    scrub(preview, 0.037);
    scrub(preview, endTime);
    final rebuilt = preview.stock;
    if (rebuilt == null) throw "Replay lost its material stock";
    check(rebuilt.stock.volume() == volume && rebuilt.beads == beads,
      "material volume and bead count are identical after rewind and irregular forward scrubs");
    materialDeadline = std.time.Clock.unixTime() + 30.0;
    while (preview.needsFrame() && std.time.Clock.unixTime() < materialDeadline) {
      preview.present();
      std.time.Clock.sleep(0.001);
    }
    check(!preview.needsFrame(), "current material meshes finish publishing after a scrub");
    final snapshot = ApplicationPresentationSnapshot(null,
      [],
      preview.poses(),
      SimulationFidelity.Kinematic, {
        geometryTime: preview.cursor.time,
        geometryRevision: preview.cursor.revision
      });
    check(snapshot.fidelity == SimulationFidelity.Kinematic && snapshot.simulationTime == preview.cursor.time,
      "the viewport snapshot carries geometry fidelity and its plan clock");
    ApplicationSimulation.of(editor).setBackend(ApplicationSimulation.MUJOCO);
    ApplicationSimulation.of(editor).setFidelity(SimulationFidelity.Ideal);
    check(editor.commands.execute("sim.play"), "Play remains a distinct command");
    check(materia.sim.ui.SimulationHostState.of(editor).kinematicPreview == null
      && ApplicationSimulation.of(editor).fidelity == SimulationFidelity.Physical,
      "Play closes geometry preview and requests Physical regardless of preview selection");
    var deadline = std.time.Clock.unixTime() + 90.0;
    while (materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null
      && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.001);
    }
    check(ApplicationSimulation.of(editor).isActive(),
      'physical preparation succeeds: ${editor.logLines.join(" | ")}');
    final active = ApplicationSimulation.of(editor).activeSession();
    if (active == null) throw "Play installed no simulation session";
    active.acceptance("editor Physical Play", SimulationFidelity.Physical)
      .check(active.fidelity == SimulationFidelity.Physical, "Play installs an actual Physical session");
    editor.stopSimulation();
    deadline = std.time.Clock.unixTime() + 60.0;
    while (materia.sim.ui.SimulationHostState.of(editor).simulationStop != null && std.time.Clock.unixTime() < deadline)
      {
      editor.tick();
      std.time.Clock.sleep(0.001);
    }
    check(!ApplicationSimulation.of(editor).isActive()
      && materia.sim.ui.SimulationHostState.of(editor).simulationStop == null, "Stop retires the physical session");
    println("Printer editor fidelity acceptance passed");
  }

  /**
   * The CNC panel of a project with a print job, before any printer is connected: the simulated print and the real printer
   * are told apart, orders that make no sense yet are disabled, and a missing address is told in the status bar.
   */
  public static function checkPrinterPanel(_root:String):Void {
    final runtime = Runtime.start();
    final fonts = FontCollection.create();
    fonts.addDefaultFonts();
    final editor = EditorApp(fonts,
      "/tmp/materia-printer-panel-" + std.process.Environment.id() + "/workspace.json");
    editor.session
      .openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions).load(CoreXyPrinterPreviewFixture.printer()),
      null);
    editor.documentChanged();
    editor.workspace.setRoot(haxeon.ui.docking.DockNode.Panel("perspective"));
    check(editor.commands.execute("workspace.show.cnc") && editor.workspace.isOpen("cnc"),
      "a command brings the CNC panel back");
    final frame = LayoutFrame(1600, 1000);
    editor.submit(frame);
    var shown = editor.submit(frame);
    function shows(text:String):Bool return UiQuery.first(shown, node -> node.text == text) != null;
    function enabled(label:String):Bool {
      final states = UiQuery.require(shown, label, AccessibilityRole.Button).semantics?.states;
      return states != null && !states.contains(haxeon.ui.semantics.Semantics.AccessibilityState.Disabled);
    }
    check(shows("REAL PRINTER") && shows("Printer: Not connected") && shows("SIMULATED PRINT"),
      "the real printer and the simulated print have sections of their own");
    check(enabled("Connect") && enabled("Upload & print…"), "a project with a print can connect and send it");
    check(!enabled("Pause print") && !enabled("Resume print") && !enabled("Cancel print…"),
      "nothing prints, so there is nothing to pause, resume or cancel");
    final printer = Present.of(materia.machine.printing.ui.PrinterHostState.of(editor));
    check(!editor.commands.execute("printer.mirror") && !printer.mirrorPrinter, "there is no printer to mirror yet");
    editor.commands.execute("printer.connect");
    shown = editor.submit(frame);
    check(UiQuery.first(shown, node -> node.text != null && node.text.contains("Set the printer's address"))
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
  static function checkMirrorOutlivesCommands(editor:EditorApp):Void {
    final job = PrintJobCapability.of(EditorMachineDocument.of(editor.session));
    if (job == null) throw "the printer project has no print to mirror";
    final axis = job.axes[0];
    function at():Null<Float> {
      final state = editor.session.projectAssemblyState;
      if (state != null) {
        for (joint in state.jointCoordinates) {
          if (joint.joint == axis) return joint.value;
        }
      }
      return null;
    }
    final design = at();
    final cold = materia.process.moonraker.MoonrakerStatus.MoonrakerHeater(temperature: 20.0, target: 0.0);
    final position = [
      30.0,
      20.0,
      5.0,
      3.0
    ];
    final printer = Present.of(materia.machine.printing.ui.PrinterHostState.of(editor));
    check(design != null, "the printer's X axis has a pose");
    printer.startMirror();
    final follow = printer.link.onStatus;
    if (follow != null) {
      follow(materia.process.moonraker.MoonrakerStatus({
        state: "printing",
        filename: "part.gcode",
        progress: 0.5,
        position: position,
        velocity: 0.0,
        extruderVelocity: 0.0,
        queuedPosition: position,
        extruder: cold,
        bed: cold,
        message: ""
      }));
    }
    check(printer.mirrorPrinter && at() != design, "the model follows the machine");
    final again = haxeon.ui.core.CommandRegistry();
    materia.machine.printing.ui.PrinterCommands.register(again, editor);
    check(again.execute("printer.mirror") && !printer.mirrorPrinter && at() == design,
      "ending the mirror puts the design pose back");
  }
}
