package materia.robot.inference;

import materia.robot.core.HexDigits;
import materia.robot.perception.PerceptionPipeline;
import materia.robot.perception.PerceptionPipelineRegistry;
import materia.robot.streams.ImageDetection;
import materia.robot.streams.ImageDetectionObservation;

import std.Int64;
import std.bytes.Bytes;
import materia.robot.inference.InferenceSession;
import materia.robot.inference.InferenceSession.InferenceResult;
import materia.robot.core.SensorFrame;
import materia.vision.CameraModel;
import materia.vision.ImageView;
import materia.vision.UndistortMap;

private class FrameMeta {
  public function new(public final frame:SensorFrame, public final nativeSequence:Int64) {}
}

/** Optional threshold, rate-limit, runtime sizing, and calibration settings for ObjectDetectorPipeline. */
typedef ObjectDetectorOptions = {
  ?scoreThreshold:Float,
  ?iouThreshold:Float,
  ?maxRateHz:Float,
  ?threads:Int,
  ?dynamicWidth:Int,
  ?dynamicHeight:Int,
  ?calibration:CameraModel,
  ?rectifyInput:Bool
}

/** YOLO-style [cx,cy,w,h,score,class] detector over one rgb8 camera.
 * With calibration, output boxes use ideal pinhole pixels. A rectified-input model
 * uses UndistortMap.rectified intrinsics; otherwise the original K is retained.
 */
class ObjectDetectorPipeline implements PerceptionPipeline implements std.Disposable {
  public static function install():Void {
    PerceptionPipelineRegistry.register("object_detector",
      (config, producerId) -> ObjectDetectorPipeline(producerId,
      config.id,
      config.input,
      config.id,
      config.modelPath,
      config.modelSha256,
      {
        scoreThreshold: config.scoreThreshold,
        iouThreshold: config.iouThreshold,
        maxRateHz: config.maxRateHz,
        threads: config.threads,
        dynamicWidth: config.dynamicWidth,
        dynamicHeight: config.dynamicHeight
      }));
  }

  final inputSensorId:String;
  final modelDigest:String;
  final session:InferenceSession;
  final calibration:Null<CameraModel>;
  final rectification:Null<UndistortMap>;
  final threshold:Float;
  final iouThreshold:Float;
  final maxRateHz:Float;
  final targetWidth:Int;
  final targetHeight:Int;
  final submitted:Array<FrameMeta> = [];
  var lastSubmittedTimeNs:Int64 = Int64.ofInt(0);
  var lastSubmittedClockId:String = "";
  var filtered:Int = 0;
  var carriedDrops:Int = 0;
  var nextNativeSequence:Int64 = Int64.ofInt(1);
  var closed:Bool = false;

  public function new(final producerId:String,
      final pipelineId:String,
      sensorId:String,
      final modelId:String,
      modelPath:String,
      expectedDigest:String,
      ?options:ObjectDetectorOptions) {
    final scoreThreshold = options?.scoreThreshold ?? 0.4;
    final iouThreshold = options?.iouThreshold ?? 0.5;
    final maxRateHz = options?.maxRateHz ?? 0.0;
    final threads = options?.threads ?? 1;
    final dynamicWidth = options?.dynamicWidth ?? 0;
    final dynamicHeight = options?.dynamicHeight ?? 0;
    final calibration = options?.calibration;
    final rectifyInput = options?.rectifyInput ?? false;
    this.iouThreshold = iouThreshold;
    this.maxRateHz = maxRateHz;
    if (producerId == null || producerId == "" || pipelineId == null
      || pipelineId == "" || sensorId == null || sensorId == "" || modelId == null || modelId == ""
      || modelPath == null || modelPath == "" || !Math.isFinite(scoreThreshold) || scoreThreshold < 0
      || scoreThreshold > 1 || !Math.isFinite(iouThreshold) || iouThreshold < 0 || iouThreshold > 1
      || !Math.isFinite(maxRateHz) || maxRateHz < 0) {
      throw "Object detector needs IDs, a model, and valid thresholds";
    }
    if (rectifyInput && calibration == null) throw "Rectified detector input requires calibration";
    this.calibration = calibration;
    this.rectification = rectifyInput && calibration != null ? UndistortMap(calibration) : null;
    this.inputSensorId = sensorId;
    if (expectedDigest == null
      || !HexDigits.matches(expectedDigest, 64)) {
      throw "Object detector needs a SHA-256 model digest";
    }
    modelDigest = expectedDigest.toLowerCase();
    session = InferenceSession(modelPath, threads, dynamicWidth, dynamicHeight, modelDigest);
    if (session.inputs.length != 1
      || session.outputs.length != 1 || session.inputs[0].elementType != 1 || session.inputs[0].shape.length != 4
      || Int64.toInt(session.inputs[0].shape[1]) != 3 || Int64.toInt(session.inputs[0].shape[0]) != 1
      || session.outputs[0].shape.length != 3 || Int64.toInt(session.outputs[0].shape[2]) != 6) {
      session.dispose();
      throw "Object detector needs one NCHW float32 input and [N,6] output";
    }
    targetHeight = Int64.toInt(session.inputs[0].shape[2]);
    targetWidth = Int64.toInt(session.inputs[0].shape[3]);
    threshold = scoreThreshold;
  }
  public function id():String return pipelineId;
  public function sensorId():String return inputSensorId;

  public function submit(frame:SensorFrame):Void {
    if (closed) throw "Object detector is closed";
    if (frame == null || frame.sensorId != inputSensorId) throw "Object detector received the wrong sensor";
    final image = frame.image;
    if (image == null || image.encoding != "rgb8") throw "Object detector accepts rgb8 camera frames only";
    if (maxRateHz > 0 && frame.receivedClockId == lastSubmittedClockId && Int64.compare(lastSubmittedTimeNs,
      Int64.ofInt(0)) > 0 && Int64.compare(frame.receivedTimestampNs,
      lastSubmittedTimeNs) >= 0) {
      final elapsed = Int64.toFloat(Int64.sub(frame.receivedTimestampNs, lastSubmittedTimeNs));
      if (elapsed < 1000000000.0 / maxRateHz) {
        filtered++;
        return;
      }
    }
    final nativeSequence = nextNativeSequence;
    nextNativeSequence = Int64.add(nextNativeSequence, Int64.ofInt(1));
    if (calibration != null && (image.width != calibration.width
      || image.height != calibration.height)) {
      throw "Detector image does not match calibration dimensions";
    }
    var pixels = image.bytes();
    if (rectification != null) {
      final rectified = Bytes.alloc(pixels.length);
      rectification.remap(ImageView(image.width, image.height, image.width * 3, 1, pixels),
        ImageView(image.width, image.height, image.width * 3, 1, rectified));
      pixels = rectified;
    }
    session.submitRgb8(nativeSequence, image.width, image.height, pixels, targetWidth, targetHeight);
    submitted.push(FrameMeta(frame, nativeSequence));
    if (submitted.length > 1024) submitted.shift();
    lastSubmittedTimeNs = frame.receivedTimestampNs;
    lastSubmittedClockId = frame.receivedClockId;
  }

  public function poll():Array<ImageDetectionObservation> {
    if (closed) throw "Object detector is closed";
    final ready = session.poll();
    if (ready == null) return [];
    var index = -1;
    for (i in 0...submitted.length) {
      if (Int64.compare(submitted[i].nativeSequence, ready.sequence) == 0) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      carriedDrops += Int64.toInt(ready.dropped);
      return [];
    }
    final frame = submitted[index].frame;
    submitted.splice(0, index + 1);
    if (ready.status != 0) {
      carriedDrops += Int64.toInt(ready.dropped) + 1;
      println('perception pipeline $pipelineId: inference worker status ${ready.status}');
      return [];
    }
    var detections = decode(ready.output, ready, threshold, iouThreshold);
    if (calibration != null && rectification == null) detections = undistortBoxes(calibration, detections);
    final dropped = Int64.toInt(ready.dropped) + filtered + carriedDrops;
    filtered = 0;
    carriedDrops = 0;
    return [ImageDetectionObservation({
      producerId: producerId,
      pipelineId: pipelineId,
      sensorId: inputSensorId,
      modelId: modelId,
      modelDigest: modelDigest,
      sourceFrameId: frame.frameId
    },
      {
        sequence: frame.sequence,
        sourceTimestampNs: frame.sourceTimestampNs,
        receivedTimestampNs: frame.receivedTimestampNs,
        sourceClockId: frame.sourceClockId,
        receivedClockId: frame.receivedClockId,
        completedTimestampNs: ready.completedTimestampNs,
        completedClockId: "robotkit.monotonic"
      },
      detections,
      dropped)];
  }

  public function dispose():Void {
    if (!closed) {
      closed = true;
      session.dispose();
      rectification?.dispose();
    }
  }

  /** Enclosing boxes in ideal pinhole pixels, using the four source corners. */
  public static function undistortBoxes(camera:CameraModel, boxes:Array<ImageDetection>):Array<ImageDetection> {
    if (camera == null || boxes == null) throw "Undistortion needs a camera and boxes";
    final result:Array<ImageDetection> = [];
    for (box in boxes) {
      final rays = camera.unproject([
        {x: box.x, y: box.y},
        {x: box.x + box.width, y: box.y},
        {x: box.x, y: box.y + box.height},
        {x: box.x + box.width, y: box.y + box.height}
      ]);
      var left = Math.POSITIVE_INFINITY;
      var top = Math.POSITIVE_INFINITY;
      var right = Math.NEGATIVE_INFINITY;
      var bottom = Math.NEGATIVE_INFINITY;
      for (ray in rays) {
        final x = camera.cx - camera.fx * ray.y / ray.x;
        final y = camera.cy - camera.fy * ray.z / ray.x;
        left = Math.min(left, x);
        top = Math.min(top, y);
        right = Math.max(right, x);
        bottom = Math.max(bottom, y);
      }
      left = Math.max(0, Math.min(camera.width, left));
      right = Math.max(0, Math.min(camera.width, right));
      top = Math.max(0, Math.min(camera.height, top));
      bottom = Math.max(0, Math.min(camera.height, bottom));
      if (right > left && bottom > top) {
        result.push(ImageDetection(box.label,
          box.score,
          left,
          top,
          right - left,
          bottom - top));
      }
    }
    return result;
  }

  /** Decode and map fixture-style boxes; suppression is per class label. */
  public static function decode(output:Bytes,
      transform:InferenceResult, scoreThreshold:Float, iouThreshold:Float):Array<ImageDetection> {
    if (output.length % 24 != 0 || transform.imageScale <= 0) throw "Detector output or letterbox transform is invalid";
    final candidates:Array<ImageDetection> = [];
    for (i in 0...(output.length / 24).toInt()) {
      final base = i * 24;
      final score = output.getFloat(base + 16);
      if (!Math.isFinite(score) || score < scoreThreshold || score > 1) continue;
      final cx = output.getFloat(base);
      final cy = output.getFloat(base + 4);
      final w = output.getFloat(base + 8);
      final h = output.getFloat(base + 12);
      final classValue = output.getFloat(base + 20);
      final classId = Math.round(classValue);
      if (!Math.isFinite(cx)
        || !Math.isFinite(cy) || !Math.isFinite(w) || !Math.isFinite(h) || !Math.isFinite(classValue)
        || Math.abs(classValue - classId) > 0.001 || w <= 0 || h <= 0 || classId < 0) {
        continue;
      }
      final left = Math.max(0, Math.min(transform.sourceWidth, (cx - w / 2 - transform.padX) / transform.imageScale));
      final top = Math.max(0, Math.min(transform.sourceHeight, (cy - h / 2 - transform.padY) / transform.imageScale));
      final right = Math.max(0, Math.min(transform.sourceWidth, (cx + w / 2 - transform.padX) / transform.imageScale));
      final bottom = Math.max(0,
        Math.min(transform.sourceHeight, (cy + h / 2 - transform.padY) / transform.imageScale));
      if (right > left && bottom > top) {
        candidates.push(ImageDetection('class-$classId',
          score,
          left,
          top,
          right - left,
          bottom - top));
      }
    }
    candidates.sort((a, b) -> std.Comparison.compare(b.score, a.score));
    final accepted:Array<ImageDetection> = [];
    for (candidate in candidates) {
      var suppressed = false;
      for (prior in accepted) {
        if (prior.label == candidate.label && overlap(prior, candidate) > iouThreshold) {
          suppressed = true;
          break;
        }
      }
      if (!suppressed) accepted.push(candidate);
    }
    return accepted;
  }

  static function overlap(a:ImageDetection, b:ImageDetection):Float {
    final width = Math.max(0, Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x));
    final height = Math.max(0, Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y));
    final intersection = width * height;
    return intersection / (a.width * a.height + b.width * b.height - intersection);
  }
}
