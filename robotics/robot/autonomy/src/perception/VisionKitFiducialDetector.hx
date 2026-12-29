package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.vision.CameraCalibration;
import materia.vision.ImageView;
import materia.vision.MarkerDetector;

/** Converts raw RGB camera frames into typed marker poses. */
class VisionKitFiducialDetector implements FiducialDetector implements std.Disposable {
  final detector:MarkerDetector;
  var disposed:Bool = false;

  public function new(public final calibration:CameraCalibration, dictionary:Int, public final markerSizeMetres:Float) {
    if (calibration == null || !Math.isFinite(markerSizeMetres)
      || markerSizeMetres <= 0) {
      throw "Fiducial detector requires a calibration and positive marker size";
    }
    detector = MarkerDetector(dictionary);
  }

  public function detect(frame:SensorFrame):Array<FiducialMarkerObservation> {
    if (disposed) throw "Fiducial detector has been disposed";
    if (frame == null
      || frame.kind != "camera" || frame.image == null) {
      throw "Fiducial detector requires a camera image frame";
    }
    final image = frame.image;
    if (image.encoding != "rgb8" || image.width != calibration.model.width
      || image.height != calibration.model.height) {
      throw "Camera image must be raw RGB8 and match its calibration size";
    }
    final view = ImageView(image.width, image.height, image.width * 3, 1, image.bytes());
    return [for (marker in detector.detect(view, calibration.model, markerSizeMetres))
      FiducialMarkerObservation.fromPose3(marker.id, marker.camera_T_marker, marker.confidence)];
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    detector.dispose();
  }
}
