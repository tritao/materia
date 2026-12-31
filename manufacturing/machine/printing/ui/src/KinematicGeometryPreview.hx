package materia.machine.printing.ui;

import materia.machine.process.preview.KinematicPreview;
import materia.machine.process.printing.ProjectKinematicPreview;
import materia.machine.sim.ui.ApplicationPresentationSnapshot;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewCursor;
import materia.sim.ui.PlaybackRuntime.GeometryPreview;
import materia.sim.ui.PlaybackRuntime.PlaybackFrame;

/** A `KinematicPreview` as the transport scrubs it. */
private class KinematicPreviewCursor implements GeometryPreviewCursor {
  public var time:Float {
    get return preview.time;
  }
  public var playing:Bool {
    get return preview.playing;
  }
  public var completed:Bool {
    get return preview.completed;
  }
  public var failure:Null<String> {
    get return preview.failure;
  }

  public function new(final preview:KinematicPreview) {}

  public function waitingForInput():Bool return switch preview.barrier {
    case WaitInput(_, _, _):
      true;
    case _:
      false;
  };

  public function seek(seconds:Float):Void preview.seek(seconds);
  public function resume():Void preview.resume();
  public function pause():Void preview.pause();
  public function pump():Void preview.pump();
  public function assumeInput():Void preview.assumeInput();
}

/** The geometry preview of a generated print job. */
class KinematicGeometryPreview implements GeometryPreview implements std.Disposable {
  final scrubbing:GeometryPreviewCursor;

  public function new(public final project:ProjectKinematicPreview) {
    scrubbing = KinematicPreviewCursor(project.cursor);
  }

  public static function open(project:SimulationProjectHost, scene:SimulationSceneHost,
      timestep:Float):KinematicGeometryPreview
    return KinematicGeometryPreview(ProjectKinematicPreview(project, scene, timestep));

  public function cursor():GeometryPreviewCursor return scrubbing;
  public function cursorSummary():FidelityPreviewCursorState return project.cursorSummary();
  public function isPlaying():Bool return project.isPlaying();
  public function needsFrame():Bool return project.needsFrame();
  public function statusText():String return project.statusText();
  public function stockTime():Float return project.stockTime;
  public function present():Void project.present();

  public function capture():PlaybackFrame
    return ApplicationPresentationSnapshot(null, [], project.poses(), SimulationFidelity.Kinematic, {
      geometryTime: project.geometryTime(),
      geometryRevision: project.geometryRevision()
    });

  public function dispose():Void project.dispose();
}
