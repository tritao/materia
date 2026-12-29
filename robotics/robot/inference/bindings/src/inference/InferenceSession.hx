package materia.robot.inference;

import RobotKitInference;
import RobotKitRuntime;
import std.Int64;
import std.bytes.Bytes;
import std.text.StringBuilder;
typedef InferenceTensor = {name:String, elementType:Int, shape:Array<Int64>, byteOffset:Int64, byteCount:Int64};

/** Letterbox source dimensions, scale, and padding metadata returned with an inference result. */
typedef InferenceImageGeometry = {
  sourceWidth:Int,
  sourceHeight:Int,
  imageScale:Float,
  padX:Float,
  padY:Float
}

/** Optional tensor layout, normalization, and row stride settings for RGB8 submission. */
typedef Rgb8PreprocessOptions = {
  ?layout:Int,
  ?padding:Float,
  ?scale:Float,
  ?mean:Array<Float>,
  ?std:Array<Float>,
  ?stride:Int
}

class InferenceResult {
  public final sourceWidth:Int;
  public final sourceHeight:Int;
  public final imageScale:Float;
  public final padX:Float;
  public final padY:Float;

  public function new(public final status:Int,
      public final sequence:Int64,
      public final dropped:Int64,
      public final completedTimestampNs:Int64,
      public final output:Bytes,
      geometry:InferenceImageGeometry) {
    sourceWidth = geometry.sourceWidth;
    sourceHeight = geometry.sourceHeight;
    imageScale = geometry.imageScale;
    padX = geometry.padX;
    padY = geometry.padY;
  }
}

/** Caller-owned model session; its worker performs image conversion and inference. */
class InferenceSession implements std.Disposable {
  final owner:Ownedrk_inference_session;
  public final inputBytes:Int;
  public final outputBytes:Int;
  public final inputs:Array<InferenceTensor> = [];
  public final outputs:Array<InferenceTensor> = [];
  var closed = false;

  public function new(path:String,
      threads:Int = 1,
      dynamicWidth:Int = 0,
      dynamicHeight:Int = 0,
      ?expectedDigest:String) {
    final options = new rk_inference_options();
    options.set_struct_size(rk_inference_options.byteSize());
    options.set_intra_op_threads(threads);
    options.set_dynamic_width(dynamicWidth);
    options.set_dynamic_height(dynamicHeight);
    if (expectedDigest == null) {
      final opened = RobotKitInference.rk_inference_create(path, options);
      check(opened.status, 'inference.open($path)');
      owner = opened.out_session;
    } else {
      final opened = RobotKitInference.rk_inference_create_checked(path, expectedDigest.toLowerCase(), options);
      if (opened.status
        == RobotKitRuntimeConstants.RK_ERROR_MODEL_MISMATCH) {
        throw 'Inference model SHA-256 mismatch for $path';
      }
      check(opened.status, 'inference.open($path)');
      owner = opened.out_session;
    }
    final info = new rk_inference_info();
    info.set_struct_size(rk_inference_info.byteSize());
    check(RobotKitInference.rk_inference_get_info(owner.borrow(), info).status, "inference.info");
    inputBytes = Int64.toInt(info.get_input_bytes());
    outputBytes = Int64.toInt(info.get_output_bytes());
    for (index in 0...info.get_input_count()) inputs.push(tensor(RobotKitInferenceConstants.RK_INFERENCE_INPUT, index));
    for (index in 0...info.get_output_count()) {
      outputs.push(tensor(RobotKitInferenceConstants.RK_INFERENCE_OUTPUT,
        index));
    }
  }

  function tensor(direction:Int, index:Int):InferenceTensor {
    final value = new rk_inference_tensor();
    value.set_struct_size(rk_inference_tensor.byteSize());
    check(RobotKitInference.rk_inference_get_tensor(owner.borrow(),
      direction, index, value).status, "inference.tensor");
    final name = StringBuilder();
    for (i in 0...128) {
      final code = value.get_name(i);
      if (code == 0) break;
      name.appendChar(code);
    }
    return {
      name: name.toString(),
      elementType: value.get_element_type(),
      shape: [for (i in 0...value.get_rank()) value.get_shape(i)],
      byteOffset: value.get_byte_offset(),
      byteCount: value.get_byte_count()
    };
  }

  public static function modelDigest(path:String):String {
    final result = RobotKitInference.rk_inference_model_sha256(path);
    check(result.status, 'inference.digest($path)');
    return result.digest.getString(0, 64);
  }

  public function run(input:Bytes):Bytes {
    ensureOpen();
    final result = RobotKitInference.rk_inference_run(owner.borrow(), input);
    check(result.status, "inference.run");
    return result.output;
  }

  public function submit(sequence:Int64, input:Bytes):Void {
    ensureOpen();
    check(RobotKitInference.rk_inference_submit(owner.borrow(), sequence, input), "inference.submit");
  }

  public function submitRgb8(sequence:Int64,
      width:Int,
      height:Int,
      pixels:Bytes,
      targetWidth:Int,
      targetHeight:Int,
      ?preprocess:Rgb8PreprocessOptions):Void {
    ensureOpen();
    final layout = preprocess?.layout ?? 1;
    final padding = preprocess?.padding ?? 0.0;
    final scale = preprocess?.scale ?? (1.0 / 255.0);
    final stride = preprocess?.stride ?? 0;
    final options = new rk_inference_image_options();
    options.set_struct_size(rk_inference_image_options.byteSize());
    options.set_target_width(targetWidth);
    options.set_target_height(targetHeight);
    options.set_layout(layout);
    options.set_padding_value(padding);
    options.set_scale(scale);
    final m = preprocess?.mean ?? [0.0, 0.0, 0.0];
    final s = preprocess?.std ?? [1.0, 1.0, 1.0];
    if (m.length != 3 || s.length != 3) throw "Inference mean/std need three channels";
    for (i in 0...3) {
      options.set_mean(i, m[i]);
      options.set_std(i, s[i]);
    }
    check(RobotKitInference.rk_inference_submit_rgb8(owner.borrow(),
      sequence,
      width,
      height,
      stride == 0 ? width * 3 : stride,
      pixels,
      options),
      "inference.submitRgb8");
  }

  public function poll():Null<InferenceResult> {
    ensureOpen();
    final meta = new rk_inference_result();
    meta.set_struct_size(rk_inference_result.byteSize());
    final found = RobotKitInference.rk_inference_poll_result(owner.borrow(), meta);
    if (found.status == RobotKitRuntimeConstants.RK_ERROR_STALE_STATE) return null;
    check(found.status, "inference.poll");
    return InferenceResult(meta.get_status(),
      meta.get_sequence(),
      meta.get_dropped(),
      meta.get_completed_timestamp_ns(),
      found.output,
      {
        sourceWidth: meta.get_source_width(),
        sourceHeight: meta.get_source_height(),
        imageScale: meta.get_image_scale(),
        padX: meta.get_pad_x(),
        padY: meta.get_pad_y()
      });
  }

  public function dispose():Void {
    if (!closed) {
      closed = true;
      owner.close();
    }
  }
  function ensureOpen():Void if (closed) throw "Inference session is closed";
  static function check(status:Int, operation:String):Void if (status
    != RobotKitRuntimeConstants.RK_OK) throw '$operation failed with RobotKit status $status';
}
