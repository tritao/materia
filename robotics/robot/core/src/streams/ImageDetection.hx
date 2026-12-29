package materia.robot.streams;

/** One immutable axis-aligned pixel box. Detector calibration yields ideal pinhole pixels. */
class ImageDetection {

  public function new(public final label:String, public final score:Float, public final x:Float, public final y:Float,
      public final width:Float, public final height:Float) {
    if (label == null || label == "" || !Math.isFinite(score) || score < 0 || score > 1
      || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(width) || !Math.isFinite(height) || x < 0 || y < 0
      || width <= 0 || height <= 0) {
      throw "ImageDetection needs a label, score in [0,1], and a positive pixel box";
    }
  }
}
