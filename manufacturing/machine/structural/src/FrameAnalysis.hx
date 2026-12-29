package materia.machine.structural;

import materia.cad.modeling.Vector;
import materia.machine.structural.Sections.SectionProperties;
import std.collections.ReadonlyArray;

/** A frame material: Young's and shear moduli (N/mm², MPa) and density (kg/m³). */
typedef FrameMaterial = {
  final youngs:Float;
  final shear:Float;
  final density:Float;
}

/** A load at a node: a force (N) and a moment (N mm), in world axes. */
typedef NodeLoad = {
  var node:String;
  var force:Array<Float>;
  @:optional var moment:Array<Float>;
}

/** What a static load case did: each node's translation (mm) and rotation (rad), in world axes. */
class FrameDeflection {

  public function new(final translations:Map<String, Array<Float>>, final rotations:Map<String, Array<Float>>) {}

  public function translation(node:String):ReadonlyArray<Float> {
    final value = translations.get(node);
    if (value == null) throw 'The frame has no node "$node"';
    return value;
  }

  public function rotation(node:String):ReadonlyArray<Float> {
    final value = rotations.get(node);
    if (value == null) throw 'The frame has no node "$node"';
    return value;
  }

  /** The size of node `node`'s translation, mm. */
  public function deflection(node:String):Float {
    final t = translation(node);
    return Math.sqrt(t[0] * t[0] + t[1] * t[1] + t[2] * t[2]);
  }
}

/**
 * A linear static and modal model of a frame (FC-D14): Euler-Bernoulli beams between named nodes, each member split into
 * `ELEMENTS` elements, joints rigid (welds and bolted nodes alike), supports fixing chosen degrees of freedom, loads
 * and point masses at nodes. Millimetres, newtons and kilograms outside; tonnes inside so that frequencies come out in
 * hertz. A member bends about its section's centroidal axes parallel to its profile's local X and Y (the product of
 * inertia of an unsymmetric section, an angle's, is left out) and acts along its node line.
 */
class FrameAnalysis {
  public static inline final ELEMENTS:Int = 8;
  /** Structural steel and 6063 aluminium. */
  public static final STEEL:FrameMaterial = {youngs: 205000, shear: 79000, density: 7850};
  public static final ALUMINIUM:FrameMaterial = {youngs: 69000, shear: 26000, density: 2700};

  final nodeIndex = Map<String, Int>();
  final positions:Array<Array<Float>> = [];
  final elements:Array<{
    a:Int,
    b:Int,
    section:SectionProperties,
    material:FrameMaterial,
    axes:Array<Array<Float>>
  }> = [];
  final fixed = Map<Int, Bool>();
  /** Each member's nodes in order along it, with their distance from its start. */
  final memberNodes = Map<String, Array<{at:Float, node:Int}>>();
  /** The free degrees of freedom and their stiffness's factor, kept until the frame changes. */
  var factored:Null<{free:Array<Int>, factor:Array<Array<Float>>}> = null;
  final masses = Map<Int, Float>();
  public final material:FrameMaterial;

  public function new(?material:FrameMaterial) {
    this.material = material ?? STEEL;
  }

  /** The members and nodes of `frame`, each member's section measured from its profile. */
  public static function of(frame:FrameAssembly, ?material:FrameMaterial):FrameAnalysis {
    final analysis = FrameAnalysis(material);
    for (name => point in frame.pointList()) analysis.node(name, point.x, point.y, point.z);
    final sections = Map<String, SectionProperties>();
    for (member in frame.memberList()) {
      final key = member.profile.profileDesignation();
      var section = sections.get(key);
      if (section == null) {
        section = Sections.of(member.profile);
        sections.set(key, section);
      }
      analysis.member(member.name, member.start, member.end, section, member.reference);
    }
    return analysis;
  }

  public function node(name:String, x:Float, y:Float, z:Float):Void {
    if (nodeIndex.exists(name)) throw 'Duplicate frame node "$name"';
    factored = null;
    nodeIndex.set(name, positions.length);
    positions.push([x, y, z]);
  }

  function index(name:String):Int {
    final found = nodeIndex.get(name);
    if (found == null) throw 'The frame has no node "$name"';
    return found;
  }

  /**
   * A member from `start` to `end` with `section`; its section's local Y follows `reference` across the member (the
   * `FrameAssembly` convention: +Z, or +Y for a nearly vertical member, when absent), and it is split into `ELEMENTS`
   * elements through nodes named `<name>#<k>`.
   */
  public function member(name:String,
      start:String,
      end:String,
      section:SectionProperties,
      ?reference:Vector,
      ?memberMaterial:FrameMaterial,
      ?stations:Array<Float>):Void {
    final a = positions[index(start)];
    final b = positions[index(end)];
    final axis = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
    final length = norm(axis);
    if (!(length > 0)) throw 'Member "$name" needs distinct ends';
    final ez = [for (v in axis) v / length];
    final ref = if (reference != null) [reference.x, reference.y, reference.z] else if (Math.abs(ez[2]) > 0.99) [
      0.0,
      1,
      0
    ] else [
      0.0,
      0,
      1
    ];
    final along = dot(ref, ez);
    var ey = [for (i in 0...3) ref[i] - along * ez[i]];
    final size = norm(ey);
    if (!(size > 1e-9)) throw 'Member "$name": its section reference runs along it';
    ey = [for (v in ey) v / size];
    final ex = cross(ey, ez);
    // Nodes at the uniform splits and at each requested station (where another member joins it), in order.
    final cuts = [for (k in 1...ELEMENTS) k * length / ELEMENTS];
    if (stations != null) {
      for (at in stations) {
        if (at > 1e-6 && at < length - 1e-6) cuts.push(at);
      }
    }
    cuts.sort((x, y) -> std.Comparison.compare(x, y));
    final places:Array<Float> = [];
    for (at in cuts) {
      if (places.length == 0 || at - places[places.length - 1] > 1e-6) places.push(at);
    }
    var previous = index(start);
    final list = [{at: 0.0, node: previous}];
    for (k in 0...places.length + 1) {
      final next = if (k == places.length) index(end) else {
        final share = places[k] / length;
        node('$name#$k', a[0] + share * axis[0], a[1] + share * axis[1], a[2] + share * axis[2]);
        index('$name#$k');
      }
      list.push({at: k == places.length ? length : places[k], node: next});
      // Element axes: e1 along the member (profile Z), e2 the profile's X, e3 its Y.
      elements.push({
        a: previous,
        b: next,
        section: section,
        material: memberMaterial ?? material,
        axes: [ez, ex, ey]
      });
      factored = null;
      previous = next;
    }
    memberNodes.set(name, list);
  }

  /** A stiff link between two nodes: what a weld makes of the gap between two members' centrelines. */
  static final LINK:SectionProperties = {
    area: 1e6,
    centroidX: 0,
    centroidY: 0,
    ixx: 1e9,
    iyy: 1e9,
    ixy: 0,
    torsion: 1e9
  };

  /**
   * `frame` as one rigid part: each joint (a weld, or a bolted bracket taken as rigid) joins its members where they
   * meet, by a stiff link from member `a`'s end nearest `b` to the nearest point of `b`'s centreline, or, for members
   * joined along each other (parallel), from each of `a`'s nodes. Members that share a named point are already joined.
   */
  public static function joined(frame:FrameAssembly,
      welds:Array<{a:String, b:String}>,
      ?material:FrameMaterial):FrameAnalysis {
    final points = frame.pointList();
    final lines = Map<String, {start:Vector, end:Vector, direction:Vector, length:Float}>();
    for (member in frame.memberList()) {
      final start = points.get(member.start), end = points.get(member.end);
      if (start == null || end == null) throw 'Member "${member.name}" has an unknown point';
      final length = end.subtract(start).length();
      lines.set(member.name,
        {start: start, end: end, direction: end.subtract(start).scale(1 / length), length: length});
    }
    function line(name:String):{start:Vector, end:Vector, direction:Vector, length:Float} {
      final found = lines.get(name);
      if (found == null) throw 'A weld names "$name", which is not a member';
      return found;
    }
    function along(name:String, point:Vector):Float {
      final l = line(name);
      return Math.max(0, Math.min(l.length, point.subtract(l.start).dot(l.direction)));
    }
    function onLine(name:String, at:Float):Vector {
      final l = line(name);
      return l.start.add(l.direction.scale(at));
    }
    // Pass 1: where each weld needs a node on its members.
    final joints:Array<{a:String, b:String, fromA:Array<Float>, onB:Array<Float>}> = [];
    final stations = Map<String, Array<Float>>();
    function station(name:String, at:Float):Void {
      var list = stations.get(name);
      if (list == null) {
        list = [];
        stations.set(name, list);
      }
      list.push(at);
    }
    for (weld in welds) {
      final la = line(weld.a), lb = line(weld.b);
      final fromA:Array<Float> = [], onB:Array<Float> = [];
      if (Math.abs(la.direction.dot(lb.direction)) > 0.99) {
        for (k in 0...ELEMENTS + 1) fromA.push(k * la.length / ELEMENTS);
      } else {
        final startGap = onLine(weld.b, along(weld.b, la.start)).subtract(la.start).length();
        final endGap = onLine(weld.b, along(weld.b, la.end)).subtract(la.end).length();
        fromA.push(startGap <= endGap ? 0.0 : la.length);
      }
      for (at in fromA) {
        station(weld.a, at);
        final on = along(weld.b, onLine(weld.a, at));
        station(weld.b, on);
        onB.push(on);
      }
      joints.push({a: weld.a, b: weld.b, fromA: fromA, onB: onB});
    }
    // Pass 2: the members with their stations, then the links.
    final analysis = FrameAnalysis(material);
    for (name => point in points) analysis.node(name, point.x, point.y, point.z);
    final sections = Map<String, SectionProperties>();
    for (member in frame.memberList()) {
      final key = member.profile.profileDesignation();
      var section = sections.get(key);
      if (section == null) {
        section = Sections.of(member.profile);
        sections.set(key, section);
      }
      analysis.member(member.name, member.start, member.end, section, member.reference, null,
        stations.get(member.name));
    }
    var links = 0;
    for (joint in joints) {
      for (k in 0...joint.fromA.length) {
        final from = analysis.nodeAt(joint.a, joint.fromA[k]), to = analysis.nodeAt(joint.b, joint.onB[k]);
        if (from == to) continue;
        final gap = analysis.distance(from, to);
        if (gap < 1e-6)
          throw 'Member "${joint.a}" meets "${joint.b}" on its centreline: give the frame a shared point there';
        analysis.link('weld$links', from, to);
        links++;
      }
    }
    return analysis;
  }

  /** The node of member `name` at distance `at` from its start (one of its stations). */
  function nodeAt(name:String, at:Float):Int {
    final list = memberNodes.get(name);
    if (list == null) throw 'The frame has no member "$name"';
    for (entry in list) {
      if (Math.abs(entry.at - at) <= 1e-6) return entry.node;
    }
    throw 'Member "$name" has no node at $at mm';
  }

  function distance(a:Int, b:Int):Float {
    final pa = positions[a];
    final pb = positions[b];
    return norm([pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]]);
  }

  /** A stiff link element between nodes `a` and `b` (a weld's gap): one element, its own axes. */
  function link(_name:String, a:Int, b:Int):Void {
    final pa = positions[a];
    final pb = positions[b];
    final axis = [pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]];
    final length = norm(axis);
    final ez = [for (v in axis) v / length];
    final ref = Math.abs(ez[2]) > 0.99 ? [0.0, 1, 0] : [0.0, 0, 1];
    final along = dot(ref, ez);
    var ey = [for (i in 0...3) ref[i] - along * ez[i]];
    final size = norm(ey);
    ey = [for (v in ey) v / size];
    elements.push({a: a, b: b, section: LINK, material: material, axes: [ez, cross(ey, ez), ey]});
    factored = null;
  }

  /** The node nearest (x, y, z): where a load acts on the frame. */
  public function nearestNode(x:Float, y:Float, z:Float):String {
    var best = "";
    var bestDistance = Math.POSITIVE_INFINITY;
    for (name => at in nodeIndex) {
      final p = positions[at];
      final d = norm([p[0] - x, p[1] - y, p[2] - z]);
      if (d < bestDistance) {
        bestDistance = d;
        best = name;
      }
    }
    return best;
  }

  /** Where node `name` is, mm. */
  public function position(name:String):Array<Float> return positions[index(name)].copy();

  /** Fixes node `name`'s degrees of freedom (all six, or those `which` marks: x, y, z, rx, ry, rz). */
  public function fix(name:String, ?which:Array<Bool>):Void {
    final at = index(name);
    for (dof in 0...6) {
      if (which == null || which[dof]) fixed.set(6 * at + dof, true);
    }
    factored = null;
  }

  /** A point mass (kg) at node `name`: a carried part. */
  public function addMass(name:String, kilograms:Float):Void {
    if (!(kilograms >= 0)) throw "A frame point mass is non-negative";
    final at = index(name);
    final before = masses.get(at);
    masses.set(at, (before ?? 0.0) + kilograms / 1000);
  }

  /** The nodes' displacements under `loads`. */
  public function solve(loads:Array<NodeLoad>):FrameDeflection {
    final system = factorization();
    final free = system.free;
    final force = [for (_ in 0...6 * positions.length) 0.0];
    for (load in loads) {
      final at = index(load.node);
      for (i in 0...3) {
        force[6 * at + i] += load.force[i];
        final moment = load.moment;
        if (moment != null) force[6 * at + 3 + i] += moment[i];
      }
    }
    final solution = substitute(system.factor, [for (dof in free) force[dof]]);
    final full = [for (_ in 0...6 * positions.length) 0.0];
    for (i in 0...free.length) full[free[i]] = solution[i];
    final translations = Map<String, Array<Float>>();
    final rotations = Map<String, Array<Float>>();
    for (name => at in nodeIndex) {
      translations.set(name, [full[6 * at], full[6 * at + 1], full[6 * at + 2]]);
      rotations.set(name, [full[6 * at + 3], full[6 * at + 4], full[6 * at + 5]]);
    }
    return FrameDeflection(translations, rotations);
  }

  /**
   * The lowest natural frequency (Hz), by inverse iteration on K x = w² M x with the members' own mass lumped at their
   * element nodes (with each lump's rotary inertia about its element) and the point masses added.
   */
  public function firstFrequency():Float {
    final system = factorization();
    final free = system.free;
    final factor = system.factor;
    final mass = lumpedMass();
    final m = [for (dof in free) mass[dof]];
    var x = [for (i in 0...free.length) 1.0 + 0.01 * (i % 7)];
    var omegaSquared = 0.0;
    for (_ in 0...300) {
      final y = substitute(factor, [for (i in 0...x.length) m[i] * x[i]]);
      var top = 0.0;
      var bottom = 0.0;
      for (i in 0...y.length) {
        top += y[i] * m[i] * x[i];
        bottom += y[i] * m[i] * y[i];
      }
      final next = top / bottom;
      var scale = 0.0;
      for (value in y) scale = Math.max(scale, Math.abs(value));
      x = [for (value in y) value / scale];
      if (Math.abs(next - omegaSquared) <= 1e-12 * next) {
        omegaSquared = next;
        break;
      }
      omegaSquared = next;
    }
    // Units: N/mm over tonnes gives 1/s² (1 N = 1 t mm/s²).
    return Math.sqrt(omegaSquared) / (2 * Math.PI);
  }

  /** The free degrees of freedom and their stiffness's Cholesky factor, built once until the frame changes. */
  function factorization():{free:Array<Int>, factor:Array<Array<Float>>} {
    final cached = factored;
    if (cached != null) return cached;
    final free = freeDofs();
    final made = {free: free, factor: cholesky(reduced(globalStiffness(), free))};
    factored = made;
    return made;
  }

  function freeDofs():Array<Int> return [for (dof in 0...6 * positions.length) if (!fixed.exists(dof)) dof];

  function globalStiffness():Array<Array<Float>> {
    final count = 6 * positions.length;
    final k = [for (_ in 0...count) [for (_ in 0...count) 0.0]];
    for (element in elements) {
      final local = elementStiffness(element);
      final t = element.axes;
      // Rotate each 3x3 block to world axes: K = T^T k T with T rows the element's axes.
      for (bi in 0...4) {
        for (bj in 0...4) {
          final gi = 6 * (bi < 2 ? element.a : element.b) + 3 * (bi % 2);
          final gj = 6 * (bj < 2 ? element.a : element.b) + 3 * (bj % 2);
          for (r in 0...3) {
            for (c in 0...3) {
              var sum = 0.0;
              for (p in 0...3) {
                for (q in 0...3) sum += t[p][r] * local[3 * bi + p][3 * bj + q] * t[q][c];
              }
              k[gi + r][gj + c] += sum;
            }
          }
        }
      }
    }
    return k;
  }

  /** The 12 x 12 stiffness of an element in its axes (dofs: u v w rx ry rz at each end; v along e2, w along e3). */
  function elementStiffness(element:{
    a:Int,
    b:Int,
    section:SectionProperties,
    material:FrameMaterial,
    axes:Array<Array<Float>>
  }):Array<Array<Float>> {
    final pa = positions[element.a], pb = positions[element.b];
    final l = norm([pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]]);
    final e = element.material.youngs, g = element.material.shear, s = element.section;
    // Bending in e2 (v) is about e3: the profile's ∫x² (iyy); bending in e3 (w) is about e2: its ∫y² (ixx).
    final iz = s.iyy, iy = s.ixx;
    final k = [for (_ in 0...12) [for (_ in 0...12) 0.0]];
    function put(i:Int, j:Int, value:Float):Void {
      k[i][j] += value;
      if (i != j) k[j][i] += value;
    }
    final axial = e * s.area / l, torsion = g * s.torsion / l;
    put(0, 0, axial);
    put(6, 6, axial);
    put(0, 6, -axial);
    put(3, 3, torsion);
    put(9, 9, torsion);
    put(3, 9, -torsion);
    final bz = e * iz / (l * l * l);
    put(1, 1, 12 * bz);
    put(7, 7, 12 * bz);
    put(1, 7, -12 * bz);
    put(1, 5, 6 * l * bz);
    put(1, 11, 6 * l * bz);
    put(7, 5, -6 * l * bz);
    put(7, 11, -6 * l * bz);
    put(5, 5, 4 * l * l * bz);
    put(11, 11, 4 * l * l * bz);
    put(5, 11, 2 * l * l * bz);
    final by = e * iy / (l * l * l);
    put(2, 2, 12 * by);
    put(8, 8, 12 * by);
    put(2, 8, -12 * by);
    put(2, 4, -6 * l * by);
    put(2, 10, -6 * l * by);
    put(8, 4, 6 * l * by);
    put(8, 10, 6 * l * by);
    put(4, 4, 4 * l * l * by);
    put(10, 10, 4 * l * l * by);
    put(4, 10, 2 * l * l * by);
    return k;
  }

  /** Each element's mass halved to its ends, with its rotary inertia, plus the point masses (tonnes, t mm²). */
  function lumpedMass():Array<Float> {
    final mass = [for (_ in 0...6 * positions.length) 0.0];
    for (element in elements) {
      final pa = positions[element.a];
      final pb = positions[element.b];
      final l = norm([pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]]);
      // kg/m³ to t/mm³ is 1e-12.
      final half = element.material.density * 1e-12 * element.section.area * l / 2;
      final rotary = half * l * l / 12;
      for (end in [element.a, element.b]) {
        for (i in 0...3) mass[6 * end + i] += half;
        for (i in 3...6) mass[6 * end + i] += rotary;
      }
    }
    for (at => tonnes in masses) {
      for (i in 0...3) mass[6 * at + i] += tonnes;
    }
    return mass;
  }

  static function reduced(full:Array<Array<Float>>, free:Array<Int>):Array<Array<Float>>
    return [for (i in free) [for (j in free) full[i][j]]];

  /** Lower triangle L with K = L L^T; throws when the frame is a mechanism (not supported enough). */
  static function cholesky(k:Array<Array<Float>>):Array<Array<Float>> {
    final n = k.length;
    final l = [for (_ in 0...n) [for (_ in 0...n) 0.0]];
    for (j in 0...n) {
      var sum = k[j][j];
      for (p in 0...j) sum -= l[j][p] * l[j][p];
      if (!(sum > 0))
        throw "The frame is not held: a support or a member is missing (its stiffness is singular)";
      final pivot = Math.sqrt(sum);
      l[j][j] = pivot;
      for (i in j + 1...n) {
        var value = k[i][j];
        for (p in 0...j) value -= l[i][p] * l[j][p];
        l[i][j] = value / pivot;
      }
    }
    return l;
  }

  static function substitute(l:Array<Array<Float>>, b:Array<Float>):Array<Float> {
    final n = l.length;
    final y = b.copy();
    for (i in 0...n) {
      for (p in 0...i) y[i] -= l[i][p] * y[p];
      y[i] /= l[i][i];
    }
    final x = y.copy();
    var i = n;
    while (i-- > 0) {
      for (p in i + 1...n) x[i] -= l[p][i] * x[p];
      x[i] /= l[i][i];
    }
    return x;
  }

  static function norm(v:Array<Float>):Float return Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
  static function dot(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  static function cross(a:Array<Float>, b:Array<Float>):Array<Float> return [
    a[1] * b[2] - a[2] * b[1],
    a[2] * b[0] - a[0] * b[2],
    a[0] * b[1] - a[1] * b[0]
  ];
}
