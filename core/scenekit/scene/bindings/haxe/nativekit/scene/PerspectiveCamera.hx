package nativekit.scene;

/** Testable orbit camera state shared by perspective input and rendering. */
class PerspectiveCamera {
  public static inline final FOV_Y:Float = 50.0;
  /** How far the camera may tip towards straight up or down: a hair short of the pole, where the up vector (world Z) would vanish. */
  public static inline final MAX_PITCH:Float = 1.5699;
  public private(set) var targetX:Float = 0.0;
  public private(set) var targetY:Float = 0.0;
  public private(set) var targetZ:Float = 0.0;
  public private(set) var yaw:Float = 0.0;
  public private(set) var pitch:Float = 0.0;
  public private(set) var distance:Float = 1.0;
  public private(set) var clipNear:Float = 0.001;
  public private(set) var clipFar:Float = 100.0;
  public private(set) var revision:Int = 0;
  /** Parallel projection: the same framing (`distance` still sets the visible height), but no foreshortening. */
  public private(set) var orthographic:Bool = false;
  var fromState:Array<Float> = [];
  var toState:Array<Float> = [];
  var startTime:Float = 0.0;
  var duration:Float = 0.0;

  public function new() reset();

  public function reset():Void {
    targetX = 0.0;
    targetY = 0.0;
    targetZ = 0.0;
    distance = 9.354143466934854;
    yaw = -0.9652516631899266;
    pitch = 0.5639426413606289;
    resetClipRange();
    revision++;
  }

  function resetClipRange():Void {
    clipNear = Math.max(0.001, distance / 100.0);
    clipFar = Math.max(100.0, distance * 100.0);
  }

  /**
   * Fits depth to world bounds; a positive aspect excludes boxes outside the view.
   * `precision` floors the near plane so the focus keeps sub-pixel depth steps.
   */
  public function fitClipRange(bounds:Array<Array<Float>>,
      precision:DepthPrecision,
      aspect:Float = 0.0,
      fovYOverride:Float = 0.0):Void {
    var eye = eyePosition(), backward = viewDirection();
    var forward = [-backward[0], -backward[1], -backward[2]];
    var sidePlanes:Array<Array<Float>> = [];
    if (aspect > 0.0) {
      var right = [-Math.sin(yaw), Math.cos(yaw), 0.0];
      var up = cross(backward, right);
      var fov = fovYOverride > 0.0 ? clamp(fovYOverride, 1.0, 170.0) : FOV_Y;
      var tanY = Math.tan(fov * Math.PI / 360.0), tanX = tanY * Math.max(0.01, aspect);
      for (sign in [-1.0, 1.0]) {
        sidePlanes.push([forward[0] * tanX + sign * right[0], forward[1] * tanX + sign * right[1], forward[2] * tanX]);
        sidePlanes.push([
          forward[0] * tanY + sign * up[0],
          forward[1] * tanY + sign * up[1],
          forward[2] * tanY + sign * up[2]
        ]);
      }
    }
    var nearest = Math.POSITIVE_INFINITY, farthest = 0.0, crossesEye = false;
    for (box in bounds) {
      if (box == null || box.length != 6) continue;
      var cx = (box[0] + box[3]) * 0.5 - eye[0];
      var cy = (box[1] + box[4]) * 0.5 - eye[1];
      var cz = (box[2] + box[5]) * 0.5 - eye[2];
      var hx = (box[3] - box[0]) * 0.5, hy = (box[4] - box[1]) * 0.5, hz = (box[5] - box[2]) * 0.5;
      // Off-screen parts can straddle the eye's depth even when they cannot
      // contribute a pixel. Letting them force the tiny inside-box near plane
      // makes close-up CAD edges fight their own faces. Reject only boxes
      // wholly outside a side plane, retaining conservative silhouette bounds.
      var outside = false;
      for (plane in sidePlanes) {
        if (cx * plane[0] + cy * plane[1]
          + cz * plane[2] + hx * Math.abs(plane[0]) + hy * Math.abs(plane[1]) + hz * Math.abs(plane[2]) < 0.0) {
          outside = true;
          break;
        }
      }
      if (outside) continue;
      var radius = Math.abs(forward[0]) * (box[3] - box[0])
        * 0.5 + Math.abs(forward[1]) * (box[4] - box[1]) * 0.5 + Math.abs(forward[2]) * (box[5] - box[2]) * 0.5;
      var depth = cx * forward[0] + cy * forward[1] + cz * forward[2];
      if (depth + radius <= 0.0) continue;
      farthest = Math.max(farthest, depth + radius);
      if (depth - radius <= 0.0) crossesEye = true;
      else nearest = Math.min(nearest, depth - radius);
    }
    if (farthest <= 0.0) {
      resetClipRange();
      return;
    }
    // A bounding box is conservative; the margin also prevents clipping while orbiting.
    // Boxes reach much closer than their geometry (exploded parts, long frames
    // enclosing the eye), so they never pull near below the plane that keeps
    // the focus's depth steps sub-pixel. Geometry closer than that floor is clipped.
    var boxNear = crossesEye ? 0.0 : nearest * 0.8;
    // The focus is in one of the boxes or at the orbit distance, and a nearer one needs a nearer plane: boxes that
    // already start beyond the farthest one's plane settle the range without looking for it.
    clipNear = boxNear >= precisionNear(Math.max(farthest, distance), precision, fovYOverride)
      ? boxNear
      : Math.max(boxNear, precisionNear(focusDepth(precision), precision, fovYOverride));
    clipFar = Math.max(clipNear * 2.0, farthest * 1.2);
  }

  /**
   * The nearest plane at which a depth step at view depth `focus` is FOCUS_STEP_PIXELS of
   * its pixel footprint. A step at depth d is d^2 (f - n) / (f n 2^bits) <= d^2 / (n 2^bits);
   * a pixel there spans 2 d tan(fov / 2) / height. Never past half the focus depth.
   */
  function precisionNear(focus:Float, precision:DepthPrecision, fovYOverride:Float):Float {
    var pixel = pixelSizeAt(focus, precision.viewportHeight, fovYOverride);
    var near = focus * focus * precision.depthStep() / (DepthPrecision.FOCUS_STEP_PIXELS * pixel);
    return Math.max(0.000001, Math.min(near, focus * 0.5));
  }

  function focusDepth(precision:DepthPrecision):Float {
    var find = precision.focusDepth, depth = find == null ? 0.0 : find();
    return depth > 0.0 ? depth : distance;
  }

  /** World size of one pixel at view depth `depth`. */
  public function pixelSizeAt(depth:Float, viewportHeight:Float, fovYOverride:Float = 0.0):Float {
    var fov = fovYOverride > 0.0 ? clamp(fovYOverride, 1.0, 170.0) : FOV_Y;
    return 2.0 * depth * Math.tan(fov * Math.PI / 360.0) / Math.max(1.0, viewportHeight);
  }

  /** World-space depth step at view depth `depth` for the current clip range. */
  public function depthStepAt(depth:Float, depthBits:Int):Float {
    return depth * depth * (clipFar - clipNear) / (clipFar * clipNear) / Math.pow(2.0, depthBits);
  }

  public function orbit(deltaX:Float, deltaY:Float):Void {
    yaw -= deltaX * 0.008;
    pitch = clamp(pitch + deltaY * 0.008, -MAX_PITCH, MAX_PITCH);
    revision++;
  }

  /** Rotate around a world point without recentering it or changing the zoom.
   * Rotating both the eye and view target preserves the pivot's screen position.
   */
  public function orbitAround(deltaX:Float, deltaY:Float, x:Float, y:Float, z:Float):Void {
    var backward = viewDirection(), right = [-Math.sin(yaw), Math.cos(yaw), 0.0];
    var up = cross(backward, right);
    var offset = [targetX - x, targetY - y, targetZ - z];
    var horizontal = dot(offset, right), vertical = dot(offset, up), depth = dot(offset, backward);
    orbit(deltaX, deltaY);
    backward = viewDirection();
    right = [-Math.sin(yaw), Math.cos(yaw), 0.0];
    up = cross(backward, right);
    targetX = x + right[0] * horizontal + up[0] * vertical + backward[0] * depth;
    targetY = y + right[1] * horizontal + up[1] * vertical + backward[1] * depth;
    targetZ = z + right[2] * horizontal + up[2] * vertical + backward[2] * depth;
  }

  /** Mouse-look turns around the eye rather than orbiting the target. */
  public function look(deltaX:Float, deltaY:Float):Void {
    var eye = eyePosition();
    orbit(deltaX, deltaY);
    var backward = viewDirection();
    targetX = eye[0] - backward[0] * distance;
    targetY = eye[1] - backward[1] * distance;
    targetZ = eye[2] - backward[2] * distance;
  }

  /** Translate in view-forward/right and world-up directions, with normalized diagonal speed. */
  public function fly(forward:Float, right:Float, up:Float, amount:Float):Void {
    var backward = viewDirection();
    var x = -backward[0] * forward - Math.sin(yaw) * right;
    var y = -backward[1] * forward + Math.cos(yaw) * right;
    var z = -backward[2] * forward + up;
    var length = Math.sqrt(x * x + y * y + z * z);
    if (length < 0.000001 || amount <= 0.0) return;
    targetX += x / length * amount;
    targetY += y / length * amount;
    targetZ += z / length * amount;
    revision++;
  }

  /** Explicit metric focus, including small-part inspection below the navigation zoom floor. */
  public function setTarget(x:Float, y:Float, z:Float, nextDistance:Float):Void {
    if (!Math.isFinite(x + y + z + nextDistance)
      || nextDistance < 0.0001) {
      throw "Camera focus needs finite coordinates and positive distance";
    }
    if (targetX == x && targetY == y && targetZ == z && distance == nextDistance) return;
    targetX = x;
    targetY = y;
    targetZ = z;
    distance = nextDistance;
    revision++;
  }

  /** Set a standard camera angle without changing the current focus or zoom. */
  public function setAngle(nextYaw:Float, nextPitch:Float):Void {
    yaw = nextYaw;
    pitch = clamp(nextPitch, -MAX_PITCH, MAX_PITCH);
    revision++;
  }

  /**
   * Looks along a direction (the way the camera faces) without changing the focus or the zoom: the view of a workplane is a look along
   * its negative normal. The camera keeps world Z up, so a direction straight along Z is looked at from a hair off it.
   */
  public function lookAlong(forwardX:Float, forwardY:Float, forwardZ:Float):Void {
    var length = Math.sqrt(forwardX * forwardX + forwardY * forwardY + forwardZ * forwardZ);
    if (length < 1e-12) return;
    var fx = forwardX / length, fy = forwardY / length, fz = forwardZ / length;
    // The eye is the target plus the distance along (cos p cos y, cos p sin y, sin p): the opposite of forward.
    var horizontal = Math.sqrt(fx * fx + fy * fy);
    if (horizontal > 1e-9) yaw = Math.atan2(-fy, -fx);
    pitch = clamp(Math.asin(Math.max(-1.0, Math.min(1.0, -fz))), -MAX_PITCH, MAX_PITCH);
    revision++;
  }

  /** The focus, angles and distance as [targetX, targetY, targetZ, yaw, pitch, distance]. */
  public function state():Array<Float> return [targetX, targetY, targetZ, yaw, pitch, distance];

  /** Sets the focus, angles and distance from a `state()` list. */
  public function restore(value:Array<Float>):Void {
    targetX = value[0];
    targetY = value[1];
    targetZ = value[2];
    yaw = value[3];
    pitch = clamp(value[4], -MAX_PITCH, MAX_PITCH);
    distance = value[5];
    resetClipRange();
    revision++;
  }

  /** Moves to `goal` (a `state()` list) over `seconds`, starting at `now`; `advance` does the moving. The yaw takes the short way round. */
  public function transitionTo(goal:Array<Float>, seconds:Float, now:Float):Void {
    if (seconds <= 0.0) {
      restore(goal);
      duration = 0.0;
      return;
    }
    fromState = state();
    toState = goal.copy();
    var turn = toState[3] - fromState[3];
    while (turn > Math.PI) turn -= 2.0 * Math.PI;
    while (turn < -Math.PI) turn += 2.0 * Math.PI;
    toState[3] = fromState[3] + turn;
    startTime = now;
    duration = seconds;
  }

  /** Whether a transition is under way. */
  public function animating():Bool return duration > 0.0;

  /** Steps the transition to time `now` (ease in and out); true while it still has further to go. */
  public function advance(now:Float):Bool {
    if (duration <= 0.0) return false;
    var t = Math.max(0.0, Math.min(1.0, (now - startTime) / duration));
    var eased = t * t * (3.0 - 2.0 * t);
    var mixed = [for (index in 0...6) fromState[index] + (toState[index] - fromState[index]) * eased];
    restore(mixed);
    if (t >= 1.0) {
      duration = 0.0;
      return false;
    }
    return true;
  }

  public function setOrthographic(value:Bool):Void {
    if (orthographic == value) return;
    orthographic = value;
    revision++;
  }

  public function angleLabel():String {
    if (Math.abs(pitch - 1.48) < 0.02 || pitch > 1.56) return "Top";
    if (Math.abs(pitch) < 0.02 && Math.abs(yaw + Math.PI / 2) < 0.02) return "Front";
    if (Math.abs(pitch) < 0.02 && Math.abs(yaw) < 0.02) return "Right";
    return "Perspective";
  }

  public function pan(deltaX:Float, deltaY:Float, viewportHeight:Float):Void {
    var scale = 2.0 * distance * Math.tan(FOV_Y * Math.PI / 360.0) / Math.max(1.0, viewportHeight);
    var rightX = -Math.sin(yaw), rightY = Math.cos(yaw);
    var forwardX = -Math.cos(pitch) * Math.cos(yaw);
    var forwardY = -Math.cos(pitch) * Math.sin(yaw);
    var forwardZ = -Math.sin(pitch);
    var upX = rightY * forwardZ;
    var upY = -rightX * forwardZ;
    var upZ = rightX * forwardY - rightY * forwardX;
    // Screen Y grows downward: dragging down moves the camera target toward world up.
    targetX -= (rightX * deltaX - upX * deltaY) * scale;
    targetY -= (rightY * deltaX - upY * deltaY) * scale;
    targetZ += upZ * deltaY * scale;
    revision++;
  }

  public function zoom(deltaY:Float):Void {
    distance = clamp(distance * Math.pow(2.0, deltaY * 0.002), 0.05, 1000000.0);
    resetClipRange();
    revision++;
  }

  /** Zoom around a world anchor, keeping its projected position fixed. */
  public function zoomAt(deltaY:Float, x:Float, y:Float, z:Float):Void {
    var previous = distance;
    zoom(deltaY);
    var shift = 1.0 - distance / previous;
    targetX += (x - targetX) * shift;
    targetY += (y - targetY) * shift;
    targetZ += (z - targetZ) * shift;
  }

  /** Cursor anchor on the plane through the orbit target, parallel to the screen. */
  public function cursorAnchor(x:Float, y:Float, width:Float, height:Float):Array<Float> {
    var ray = screenRay(x, y, width, height), normal = viewDirection();
    var t = ((targetX - ray.originX) * normal[0] + (targetY - ray.originY) * normal[1] + (targetZ - ray.originZ)
      * normal[2]) / (ray.directionX * normal[0] + ray.directionY * normal[1] + ray.directionZ * normal[2]);
    return [ray.originX + ray.directionX * t, ray.originY + ray.directionY * t, ray.originZ + ray.directionZ * t];
  }

  public function frame(centerX:Float,
      centerY:Float,
      centerZ:Float,
      width:Float,
      height:Float,
      depth:Float,
      aspect:Float):Void {
    targetX = centerX;
    targetY = centerY;
    targetZ = centerZ;
    // Fit every corner against both side planes, including its depth from the target.
    var backward = viewDirection();
    var right = [-Math.sin(yaw), Math.cos(yaw), 0.0];
    var up = cross(backward, right);
    var tanY = Math.tan(FOV_Y * Math.PI / 360.0);
    var tanX = tanY * Math.max(0.01, aspect);
    var required = 0.05;
    for (ix in 0...2) {
      for (iy in 0...2) {
        for (iz in 0...2) {
          var corner = [(ix - 0.5) * width, (iy - 0.5) * height, (iz - 0.5) * depth];
          required = Math.max(required,
            dot(corner, backward) + Math.max(Math.abs(dot(corner, right)) / tanX, Math.abs(dot(corner, up)) / tanY));
        }
      }
    }
    distance = clamp(required * 1.15, 0.05, 1000000.0);
    resetClipRange();
    revision++;
  }

  public function viewProjection(aspect:Float,
      nearOverride:Float = -1.0,
      farOverride:Float = -1.0,
      fovYOverride:Float = 0.0):Transform {
    var eye = eyePosition();
    var forward = normalize([targetX - eye[0], targetY - eye[1], targetZ - eye[2]]);
    var side = normalize(cross(forward, [0.0, 0.0, 1.0]));
    var up = cross(side, forward);
    var view = [
      side[0],
      up[0],
      -forward[0],
      0.0,
      side[1],
      up[1],
      -forward[1],
      0.0,
      side[2],
      up[2],
      -forward[2],
      0.0,
      -dot(side, eye),
      -dot(up, eye),
      dot(forward, eye),
      1.0
    ];
    var near = nearOverride > 0.0 ? nearOverride : clipNear;
    var far = farOverride > near ? farOverride : clipFar;
    var fov = fovYOverride > 0.0 ? clamp(fovYOverride, 1.0, 170.0) : FOV_Y;
    var scale = 1.0 / Math.tan(fov * Math.PI / 360.0);
    // The orthographic view shows the height the perspective one shows at the focus, so switching keeps the framing.
    var half = distance * Math.tan(fov * Math.PI / 360.0);
    var projection = orthographic ? [
      1.0 / (half * Math.max(0.01, aspect)),
      0.0,
      0.0,
      0.0,
      0.0,
      1.0 / half,
      0.0,
      0.0,
      0.0,
      0.0,
      2.0 / (near - far),
      0.0,
      0.0,
      0.0,
      (far + near) / (near - far),
      1.0
    ] : [
      scale / Math.max(0.01, aspect),
      0.0,
      0.0,
      0.0,
      0.0,
      scale,
      0.0,
      0.0,
      0.0,
      0.0,
      (far + near) / (near - far),
      -1.0,
      0.0,
      0.0,
      2.0 * far * near / (near - far),
      0.0
    ];
    var combined:Array<Float> = [];
    for (column in 0...4) {
      for (row in 0...4) {
        var value = 0.0;
        for (index in 0...4) value += projection[index * 4 + row] * view[column * 4 + index];
        combined.push(value);
      }
    }
    var result = Transform.identity();
    for (index in 0...16) result.set(index, combined[index]);
    return result;
  }

  /** Rotate a camera-space direction toward a light into world coordinates. */
  public function studioDirection(x:Float, y:Float, z:Float):Array<Float> {
    var eye = eyePosition();
    var forward = normalize([targetX - eye[0], targetY - eye[1], targetZ - eye[2]]);
    var right = normalize(cross(forward, [0.0, 0.0, 1.0]));
    var up = cross(right, forward);
    return [
      right[0] * x + up[0] * y - forward[0] * z,
      right[1] * x + up[1] * y - forward[1] * z,
      right[2] * x + up[2] * y - forward[2] * z
    ];
  }

  /** Builds a world-space camera ray through a viewport pixel. */
  public function screenRay(x:Float, y:Float, width:Float, height:Float):PerspectiveRay {
    width = Math.max(1.0, width);
    height = Math.max(1.0, height);
    var eye = eyePosition();
    var forward = normalize([targetX - eye[0], targetY - eye[1], targetZ - eye[2]]);
    var right = normalize(cross(forward, [0.0, 0.0, 1.0]));
    var up = cross(right, forward);
    var scale = Math.tan(FOV_Y * Math.PI / 360.0);
    var screenX = (2.0 * x / width - 1.0) * scale * width / height;
    var screenY = (1.0 - 2.0 * y / height) * scale;
    if (orthographic) {
      // Parallel rays: the pixel moves the origin across the view plane instead of tilting the direction.
      var half = distance * scale;
      var offsetX = (2.0 * x / width - 1.0) * half * width / height, offsetY = (1.0 - 2.0 * y / height) * half;
      return new PerspectiveRay(eye[0] + right[0] * offsetX + up[0] * offsetY,
        eye[1] + right[1] * offsetX + up[1] * offsetY,
        eye[2] + right[2] * offsetX + up[2] * offsetY,
        forward[0],
        forward[1],
        forward[2]);
    }
    var direction = normalize([
      forward[0] + right[0] * screenX + up[0] * screenY,
      forward[1] + right[1] * screenX + up[1] * screenY,
      forward[2] + right[2] * screenX + up[2] * screenY
    ]);
    return new PerspectiveRay(eye[0], eye[1], eye[2], direction[0], direction[1], direction[2]);
  }

  public function project(x:Float,
      y:Float, z:Float, width:Float,
      height:Float):Null<PerspectiveScreenPoint> return projectWithMatrix(viewProjection(width / Math.max(1.0, height)),
    x,
    y,
    z,
    width,
    height);

  /** Projects a point using the same immutable matrix as the other points in this paint. */
  public function projectWithMatrix(matrix:Transform,
      x:Float, y:Float, z:Float, width:Float, height:Float):Null<PerspectiveScreenPoint> {
    var w = matrix.element(3) * x + matrix.element(7) * y + matrix.element(11) * z + matrix.element(15);
    if (w <= 0.000001) return null;
    var cx = matrix.element(0) * x + matrix.element(4) * y + matrix.element(8) * z + matrix.element(12);
    var cy = matrix.element(1) * x + matrix.element(5) * y + matrix.element(9) * z + matrix.element(13);
    var cz = matrix.element(2) * x + matrix.element(6) * y + matrix.element(10) * z + matrix.element(14);
    return new PerspectiveScreenPoint((cx / w * 0.5 + 0.5) * width, (0.5 - cy / w * 0.5) * height, cz / w);
  }

  /** Projects the visible part of a world-space line after clipping it to the camera frustum. */
  public function projectSegment(x0:Float,
      y0:Float, z0:Float, x1:Float, y1:Float, z1:Float, width:Float, height:Float):Null<Array<PerspectiveScreenPoint>> {
    width = Math.max(1.0, width);
    height = Math.max(1.0, height);
    return projectSegmentWithMatrix(viewProjection(width / height), x0, y0, z0, x1, y1, z1, width, height);
  }

  /** Uses one frame's projection for multiple lines in the same viewport. */
  public function projectSegmentWithMatrix(matrix:Transform,
      x0:Float,
      y0:Float,
      z0:Float,
      x1:Float,
      y1:Float,
      z1:Float,
      width:Float,
      height:Float):Null<Array<PerspectiveScreenPoint>> {
    width = Math.max(1.0, width);
    height = Math.max(1.0, height);
    var start = clipPoint(matrix, x0, y0, z0);
    var end = clipPoint(matrix, x1, y1, z1);
    var first = 0.0, last = 1.0;
    for (plane in 0...6) {
      var startDistance = clipPlaneDistance(start, plane);
      var endDistance = clipPlaneDistance(end, plane);
      if (startDistance < 0.0 && endDistance < 0.0) return null;
      if (startDistance < 0.0 || endDistance < 0.0) {
        var crossing = startDistance / (startDistance - endDistance);
        if (startDistance < 0.0) first = Math.max(first, crossing);
        else last = Math.min(last, crossing);
      }
    }
    if (first > last) return null;
    var clippedStart = interpolateClip(start, end, first);
    var clippedEnd = interpolateClip(start, end, last);
    return [screenPoint(clippedStart, width, height), screenPoint(clippedEnd, width, height)];
  }

  public function intersectPlaneZ(x:Float,
      y:Float, width:Float, height:Float, planeZ:Float):Null<PerspectivePlanePoint> {
    var ray = screenRay(x, y, width, height);
    if (Math.abs(ray.directionZ) < 0.000001) return null;
    var distance = (planeZ - ray.originZ) / ray.directionZ;
    if (distance < 0.0) return null;
    return new PerspectivePlanePoint(ray.originX + ray.directionX * distance,
      ray.originY + ray.directionY * distance,
      planeZ);
  }

  public function eyePosition():Array<Float> {
    var cosPitch = Math.cos(pitch);
    return [
      targetX + distance * cosPitch * Math.cos(yaw),
      targetY + distance * cosPitch * Math.sin(yaw),
      targetZ + distance * Math.sin(pitch)
    ];
  }

  public function viewDirection():Array<Float> {
    var eye = eyePosition();
    return normalize([eye[0] - targetX, eye[1] - targetY, eye[2] - targetZ]);
  }

  static function clipPoint(matrix:Transform, x:Float, y:Float, z:Float):Array<Float> {
    var source = [x, y, z, 1.0], clip:Array<Float> = [];
    for (row in 0...4) {
      var value = 0.0;
      for (column in 0...4) value += matrix.element(column * 4 + row) * source[column];
      clip.push(value);
    }
    return clip;
  }

  static inline function clipPlaneDistance(point:Array<Float>, plane:Int):Float return switch plane {
    case 0:
      point[3] + point[0];
    case 1:
      point[3] - point[0];
    case 2:
      point[3] + point[1];
    case 3:
      point[3] - point[1];
    case 4:
      point[3] + point[2];
    default:
      point[3] - point[2];
  }

  static function interpolateClip(start:Array<Float>, end:Array<Float>, amount:Float):Array<Float> {
    return [for (index in 0...4) start[index] + (end[index] - start[index]) * amount];
  }

  static function screenPoint(clip:Array<Float>, width:Float, height:Float):PerspectiveScreenPoint {
    return new PerspectiveScreenPoint((clip[0] / clip[3] * 0.5 + 0.5) * width,
      (0.5 - clip[1] / clip[3] * 0.5) * height,
      clip[2] / clip[3]);
  }

  static inline function clamp(value:Float, low:Float, high:Float):Float return Math.max(low, Math.min(high, value));
  static function normalize(value:Array<Float>):Array<Float> {
    var length = Math.sqrt(dot(value, value));
    return [value[0] / length, value[1] / length, value[2] / length];
  }
  static function dot(left:Array<Float>,
      right:Array<Float>):Float return left[0] * right[0] + left[1] * right[1] + left[2] * right[2];
  static function cross(left:Array<Float>, right:Array<Float>):Array<Float> return [
    left[1] * right[2] - left[2] * right[1],
    left[2] * right[0] - left[0] * right[2],
    left[0] * right[1] - left[1] * right[0]
  ];
}

class PerspectiveRay {
  public final originX:Float;
  public final originY:Float;
  public final originZ:Float;
  public final directionX:Float;
  public final directionY:Float;
  public final directionZ:Float;
  public function new(originX:Float,
      originY:Float, originZ:Float, directionX:Float, directionY:Float, directionZ:Float) {
    this.originX = originX;
    this.originY = originY;
    this.originZ = originZ;
    this.directionX = directionX;
    this.directionY = directionY;
    this.directionZ = directionZ;
  }
}

class PerspectivePlanePoint {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public function new(x:Float, y:Float, z:Float) {
    this.x = x;
    this.y = y;
    this.z = z;
  }
}
class PerspectiveScreenPoint {
  public final x:Float;
  public final y:Float;
  public final depth:Float;
  public function new(x:Float, y:Float, depth:Float) {
    this.x = x;
    this.y = y;
    this.depth = depth;
  }
}
