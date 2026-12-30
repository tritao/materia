package materia.jobs;

/** Rapid-traverse rate assumed for non-cutting moves by the cycle-time estimates. */
final RAPID_MM_PER_MIN = 3000.0;

function dist2(x0:Float, y0:Float, x1:Float, y1:Float):Float {
  final dx = x1 - x0;
  final dy = y1 - y0;
  return Math.sqrt(dx * dx + dy * dy);
}

function dist3(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float):Float {
  final dx = x1 - x0;
  final dy = y1 - y0;
  final dz = z1 - z0;
  return Math.sqrt(dx * dx + dy * dy + dz * dz);
}

function f0(v:Float):String return '${Math.floor(v + 0.5)}';

function f1(v:Float):String return fixed(v, 1);

function f2(v:Float):String return fixed(v, 2);

function f3(v:Float):String return fixed(v, 3);

function f4(v:Float):String return fixed(v, 4);

function fixed(v:Float, decimals:Int):String {
  final neg = v < -1e-12;
  final absVal = Math.abs(v);
  var scale = 1.0;
  for (_ in 0...decimals) scale *= 10.0;
  final scaled = Math.floor(absVal * scale + 0.5);
  final intScale = Math.floor(scale + 0.5);
  final whole = Math.floor(scaled / intScale);
  final frac = Math.floor(scaled - whole * intScale);
  var fracStr = '$frac';
  while (fracStr.byteLength() < decimals) fracStr = "0" + fracStr;
  return (neg ? "-" : "") + '$whole.$fracStr';
}
