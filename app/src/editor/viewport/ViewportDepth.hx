package app.editor.viewport;

import std.bytes.Bytes;
/** Projection parameters for a captured `ViewportDepth` image. */
typedef ViewportDepthProjection = {
  final near:Float;
  final far:Float;
  final fovY:Float;
  final focusDepth:Float;
  final depthBits:Int;
}

/**
 * One captured depth image of a perspective viewport and the projection that
 * produced it. Window depth is the depth-tested pick pass's value per pixel
 * (0 near .. 1 far; 1 is background), rows from the top down.
 */
class ViewportDepth {
  public final near:Float;
  public final far:Float;
  public final fovY:Float;
  /** View depth the near plane was sized for (surface under the view centre, else the orbit distance). */
  public final focusDepth:Float;
  public final depthBits:Int;
  /** Winning object and face per pixel of the same pass (uint32 each), when captured. */
  final objects:Null<Bytes>;
  final faces:Null<Bytes>;

  public function new(public final width:Int, public final height:Int, final window:Bytes,
      projection:ViewportDepthProjection, ?objects:Bytes, ?faces:Bytes) {
    if (window.length != width * height * 4) throw "Depth capture size does not match its image";
    if ((objects != null && objects.length != window.length) || (faces != null && faces.length != window.length))
      throw "Surface ids do not match the depth image";
    this.near = projection.near;
    this.far = projection.far;
    this.fovY = projection.fovY;
    this.focusDepth = projection.focusDepth;
    this.depthBits = projection.depthBits;
    this.objects = objects;
    this.faces = faces;
  }

  /** The raw window depths, float32 per pixel, rows from the top down. */
  public function windowBytes():Bytes return window;

  public function hasSurfaceIds():Bool return objects != null && faces != null;

  /** The drawn object that won this pixel; 0 is background. */
  public function objectAt(x:Int, y:Int):Int {
    final ids = objects;
    if (ids == null) throw "This capture has no surface ids";
    return ids.getInt32((y * width + x) * 4);
  }

  /** The face of that object that won this pixel. */
  public function faceAt(x:Int, y:Int):Int {
    final ids = faces;
    if (ids == null) throw "This capture has no surface ids";
    return ids.getInt32((y * width + x) * 4);
  }

  public function windowDepth(x:Int, y:Int):Float return window.getFloat((y * width + x) * 4);

  public function covered(x:Int, y:Int):Bool return windowDepth(x, y) < 1.0;

  /** Distance along the view axis; inverts the GL projection (NDC z = 2 * window - 1). */
  public function viewDepth(x:Int, y:Int):Float {
    final ndc = windowDepth(x, y) * 2.0 - 1.0;
    return 2.0 * far * near / ((far + near) - ndc * (far - near));
  }

  /** World size of one depth-buffer step at view depth `depth`. */
  public function depthStepAt(depth:Float):Float
    return depth * depth * (far - near) / (far * near) / Math.pow(2.0, depthBits);

  /** World size of one pixel at view depth `depth`. */
  public function pixelSizeAt(depth:Float):Float
    return 2.0 * depth * Math.tan(fovY * Math.PI / 360.0) / height;

  /** Depth-buffer step at this pixel's surface, in that pixel's own footprints. */
  public function stepPixels(x:Int, y:Int):Float {
    final depth = viewDepth(x, y);
    return depthStepAt(depth) / pixelSizeAt(depth);
  }

  /** Coverage and step-size statistics over pixels showing geometry. */
  public function summary(limitPixels:Float):ViewportDepthSummary {
    final steps:Array<Float> = [];
    var nearest = Math.POSITIVE_INFINITY;
    var farthest = 0.0;
    var over = 0;
    for (y in 0...height) {
      for (x in 0...width) {
        if (covered(x, y)) {
          final depth = viewDepth(x, y);
          final step = stepPixels(x, y);
          nearest = Math.min(nearest, depth);
          farthest = Math.max(farthest, depth);
          steps.push(step);
          if (step > limitPixels) over++;
        }
      }
    }
    steps.sort((a, b) -> std.Comparison.compare(a, b));
    function percentile(p:Float):Float return steps.length == 0
      ? 0.0 : steps[Math.min(steps.length - 1, p * steps.length).toInt()];
    final focus = focusDepth > 0.0 ? depthStepAt(focusDepth) / pixelSizeAt(focusDepth) : 0.0;
    final cx = (width / 2).toInt();
    final cy = (height / 2).toInt();
    return {
      width: width,
      height: height,
      depthBits: depthBits,
      near: near,
      far: far,
      fovY: fovY,
      focusDepth: focusDepth,
      focusStepPixels: focus,
      centreDepth: covered(cx, cy) ? viewDepth(cx, cy) : 0.0,
      coveredPixels: steps.length,
      nearestSurface: steps.length == 0 ? 0.0 : nearest,
      farthestSurface: farthest,
      medianStepPixels: percentile(0.5),
      p95StepPixels: percentile(0.95),
      maxStepPixels: steps.length == 0 ? 0.0 : steps[steps.length - 1],
      limitStepPixels: limitPixels,
      pixelsOverLimit: over
    };
  }
}

typedef ViewportDepthSummary = {
  var width:Int;
  var height:Int;
  var depthBits:Int;
  var near:Float;
  var far:Float;
  var fovY:Float;
  var focusDepth:Float;
  /** Depth step at the focus, in pixel footprints there. */
  var focusStepPixels:Float;
  /** View depth captured at the centre pixel; zero when it shows background. Compare with focusDepth. */
  var centreDepth:Float;
  var coveredPixels:Int;
  var nearestSurface:Float;
  var farthestSurface:Float;
  var medianStepPixels:Float;
  var p95StepPixels:Float;
  var maxStepPixels:Float;
  var limitStepPixels:Float;
  var pixelsOverLimit:Int;
}
