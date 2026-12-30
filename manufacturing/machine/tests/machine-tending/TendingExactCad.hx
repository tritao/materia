import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import std.text.StringBuilder;

typedef TendingExactCadCheck = {
  var station:String;
  var side:String;
  var first:String;
  var second:String;
  var coarseDistanceMm:Float;
  var distanceMm:Float;
  var overlapMm3:Float;
  var wrist:TendingFrameRecord;
  var openingA:Float;
  var openingB:Float;
  var firstPose:TendingFrameRecord;
  var secondPose:TendingFrameRecord;
}

/** Live assembly states and CAD options for exact narrow-phase queries. */
typedef TendingExactCadConfig = {
  var fixtures:MachineAssembly;
  var fs:AssemblyState;
  var arm:MachineAssembly;
  var armState:AssemblyState;
  var ts:AssemblyState;
  var placement:AssemblyFrame;
  var offset:Array<Float>;
  var topEntry:Bool;
  var directory:String;
}

/** Narrow phase for coarse flags, using the same live states as the access study. */
class TendingExactCad {
  final local:Map<String, Shape> = [];
  final placed:Map<String, {key:String, shape:Shape}> = [];
  final factories:Map<String, Void -> Shape> = [];
  public final sources:Array<{id:String, sha256:String}> = [];
  var wrist:AssemblyFrame;
  final fs:AssemblyState;
  final armState:AssemblyState;
  final ts:AssemblyState;
  final placement:AssemblyFrame;
  final directory:String;
  public final checks:Array<TendingExactCadCheck> = [];
  public function new(config:TendingExactCadConfig) {
    fs = config.fs;
    armState = config.armState;
    ts = config.ts;
    placement = config.placement;
    directory = config.directory;
    final fixtures = config.fixtures;
    final arm = config.arm;
    final offset = config.offset;
    final topEntry = config.topEntry;
    wrist = AssemblyFrames.identity();
    for (e in fixtures.components()) {
      final component = e.component;
      factories.set('cell/' + e.id, () -> {
        final p = component.geometry();
        final shape = p.shape.cloneShape();
        p.close();
        return shape;
      });
    }
    for (e in arm.components()) {
      final component = e.component;
      factories.set('arm/' + e.id, () -> {
        final p = component.geometry();
        final shape = p.shape.cloneShape();
        p.close();
        return shape;
      });
    }
    for (o in ts.definition.occurrences) {
      final id = o.id;
      var file = '/build/expert/' + id + '.step';
      if (id == 'adapter') file = '/build/dual/adapter.step';
      if (id.startsWith('a-') || id.startsWith('b-')) {
        final member = id.startsWith('a-') ? id.removePrefix('a-') : id.removePrefix('b-');
        if (member == 'pgc-140-50') file = '/build/pgc-140-50-local.step';
        if (member == 'jaw-left' || member == 'jaw-right') file = '/build/' + member + '.step';
        if (member == 'finger-left' || member == 'finger-right') file = '/build/cnc-aluminium/' + member + '.step';
        if (member == 'blank-60') {
          if (topEntry) {
            factories.set('tool/' + id, () -> {
              final p = TendingElectricAccess.topBlank();
              final moved = p.translated(Vector(offset[0], offset[1], offset[2]));
              p.close();
              final shape = moved.shape.cloneShape();
              moved.close();
              return shape;
            });
            continue;
          }
          file = '/build/blank-60-local.step';
        }
      }
      final source = DhGripperPreview.directory() + file;
      factories.set('tool/' + id, () -> Shape.importStep(source));
    }
  }
  static function ensureDirectory(path:String):Void {
    if (std.fs.Files.metadata(path).isOk()) return;
    final parent = ({final _p = std.fs.Path.of(path).parent();
    _p?.toString() ?? "";
    });
    if (parent != path && parent != "") ensureDirectory(parent);
    std.fs.Files.createDirectory(path).unwrap();
  }
  static function digest(bytes:std.bytes.Bytes):String {
    final hash = std.crypto.Sha256.digest(bytes);
    final out = StringBuilder();
    for (i in 0...hash.length) out.append(std.text.Format.hex(hash.get(i), 2));
    return out.toString();
  }
  public function toolPose(value:AssemblyFrame):Void wrist = value;
  function pose(id:String):AssemblyFrame {
    return if (id.startsWith('cell/')) fs.worldPose(id.removePrefix('cell/')) else if (id.startsWith('arm/'))
      AssemblyFrames.compose(placement,
      armState.worldPose(id.removePrefix('arm/'))) else AssemblyFrames.compose(wrist,
      ts.worldPose(id.removePrefix('tool/')));
  }
  function world(id:String):Shape {
    var raw = local.get(id);
    if (raw == null) {
      final factory = factories.get(id);
      if (factory == null) throw 'No exact CAD source for $id';
      raw = factory();
      local.set(id, raw);
      final file = directory + '/exact-cad/' + id + '.step';
      ensureDirectory(({final _p = std.fs.Path.of(file).parent();
      _p?.toString() ?? "";
      }));
      raw.exportStep(file);
      sources.push({id: 'exact-cad/' + id + '.step', sha256: digest(std.fs.Files.read(file).unwrap())});
    }
    final pose = pose(id);
    final key = materia.project.CanonicalJson.write(pose);
    final prior = placed.get(id);
    if (prior != null && prior.key == key) return prior.shape;
    prior?.shape?.close();
    final m = AssemblyFrames.toRotationMatrix(pose);
    final shape = Location(Plane(Vector(pose.x, pose.y, pose.z),
      Vector(m[0], m[3], m[6]),
      Vector(m[2], m[5], m[8]))).apply(raw);
    placed.set(id, {key: key, shape: shape});
    return shape;
  }
  public function query(a:String, b:String, coarse:Float, station:String, side:String):{
    distanceMm:Float,
    overlapMm3:Float
  } {
    var x = world(a), y = world(b), gap = x.distance(y), volume = 0.0;
    if (gap < 0.001) {
      final common = x.common(y);
      if (common.subshapeCount(CadKit.ShapeKind.Solid) > 0) volume = common.volume();
      common.close();
    }
    checks.push({
      station: station,
      side: side,
      first: a,
      second: b,
      coarseDistanceMm: coarse,
      distanceMm: gap,
      overlapMm3: volume,
      wrist: AssemblyFrames.record(wrist),
      openingA: ts.joint("a-jaw-opening"),
      openingB: ts.joint("b-jaw-opening"),
      firstPose: AssemblyFrames.record(pose(a)),
      secondPose: AssemblyFrames.record(pose(b))
    });
    return {distanceMm: gap, overlapMm3: volume};
  }
  public function close():Void {
    for (p in placed) p.shape.close();
    for (s in local) s.close();
  }
}
