package materia.machine.process.cnc;

import NativeKitScene;

import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cam.CamJob;
import materia.cam.CamJobCompiler.CamJobCompileOptions;
import materia.cam.commands.CamJobVerifier;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncDialect;
import materia.cnc.CncWriter;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.scene.GeometryData;
import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.CutMoves;
import materia.stock.Stock;
import materia.stock.StockColoring;
import materia.stock.StockLattice;
import materia.stock.StockTimeline;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import std.collections.ReadonlyArray;

/** A move's straight piece in the object's frame, in metres. */
struct StockPathSegment {
  public final from:Vec3;
  public final to:Vec3;
  public final rapid:Bool;
}

/** A job's clamp in the object's frame, in metres. */
struct StockFixtureBox {
  public final name:String;
  public final min:Vec3;
  public final max:Vec3;
}

/** Result of verifying a `StockSimulationSession` by 3D StockKit ray-dexel simulation. */
struct StockSimulationVerification {
  public final moveCount:Int;
  public final rapidContacts:Int;
  public final collisions:Int;
  public final removedVolumeMm3:Float;
  public final remainingVolumeMm3:Float;
  public final deepestGougeMm:Float;
  public final passed:Bool;
}

/** What a session simulates, in the object's frame. The session takes over `target`. */
struct StockSimulationProgram {
  public final gcode:Array<String>;
  public final moves:Array<CutMove>;
  /** The operation, counted from one, by `CutMove.opIndex`. */
  public final operations:Array<Int>;
  public final lattice:StockLattice;
  /** The finished part; null when there is none to compare with. */
  public final target:Null<Stock>;
  public final fixtures:Array<StockFixtureBox>;
  public final job:Null<MachiningJobAttachment>;
}

/**
  A machining program cut from a block of stock by StockKit, for the editor's
  stock-simulation objects. It is either a `.job.hxon` (`fromMachiningJob`)
  or, without one, a built-in demo sized to the block: an island pocket and
  four drilled holes, written to G-code by CamKit. Both are compiled back by
  CncKit, so every simulated surface leads to a real G-code line.

  The block spans the object's width, height and depth, centred on its
  origin; the demo's work origin is the block's top corner at minimum x
  and y, and a job's is where the job puts it.
 **/
class StockSimulationSession implements std.Disposable {
  public static inline final KIND = "stock-simulation";
  /** Ray spacing of the simulation: 0.25 mm. */
  public static inline final SPACING = 0.00025;
  static final OPERATION_COLOURS:ReadonlyArray<Int> = [0x3A86C8FF, 0xE0A030FF, 0x5DB36AFF, 0xC0504DFF, 0x8E6CC0FF];
  static inline final UNTOUCHED = 0xC8C8C8FF;
  static inline final ON_TARGET = 0x6FB66FFF;
  static inline final LEFTOVER = 0xE0C040FF;
  static inline final GOUGE = 0xD04040FF;
  /** Deviation below this counts as on target, in metres. */
  static inline final TOLERANCE = 0.00001;

  /** The program as G-code, one entry per line. */
  public final gcode:Array<String>;
  public final moves:Array<CutMove>;
  public final timeline:StockTimeline;
  public final toolpathSegments:Array<StockPathSegment>;
  public final fixtureBoxes:Array<StockFixtureBox>;
  /** The job being simulated; null for the demo or a standalone `ToolpathProgram`. */
  public final job:Null<MachiningJobAttachment>;
  /** True when the session simulates an explicit job or `ToolpathProgram` rather than the built-in demo. */
  public final customProgram:Bool;
  /** "operation" or "deviation". */
  public private(set) var colorBy:String = "operation";
  public private(set) var picked:Null<CutMove> = null;
  final operations:Array<Int>;
  final target:Null<Stock>;
  var disposed = false;

  public function new(public final width:Float, public final height:Float, public final depth:Float,
      ?program:StockSimulationProgram) {
    if (program == null && (!(width > 0.01) || !(height > 0.01) || !(depth > 0.003) || width > 0.5 || height > 0.5
      || depth > 0.2)) {
      throw "Stock simulation needs a block between 10 × 10 × 3 mm and 500 × 500 × 200 mm";
    }
    final input = program ?? demoInput(width, height, depth);
    customProgram = program != null;
    gcode = input.gcode;
    moves = input.moves;
    operations = input.operations;
    target = input.target;
    job = input.job;
    fixtureBoxes = input.fixtures;
    toolpathSegments = segmentsOf(moves);
    timeline = StockTimeline(Stock.box(input.lattice, -width / 2, -height / 2, -depth / 2, width / 2, height / 2,
      depth / 2),
      moves,
      250);
  }

  /**
    The simulation of a `.job.hxon`, its block the job's stock. A relative
    `part` needs `options.baseDir`. Without `spacing` the rays are `SPACING`
    apart, or farther for a stock too large for that.
   **/
  public static function fromMachiningJob(jobSource:String, ?options:CamJobCompileOptions,
      ?spacing:Float):Result<StockSimulationSession, String> {
    final job = try CamJobVerifier.parseJob(null, jobSource);
    return fromAttachment(job, options, spacing);
  }

  /**
    Simulate any `ToolpathProgram` whose first setup declares a `SetupStock` (for example a CabinetryKit nested
    panel sheet, foam board, or custom milling program). Posts to LinuxCNC G-code and compiles back through CncKit so
    every simulated surface traces to a real G-code line. Optional `targetMesh` (closed outward-CCW triangles in
    metres, centred in the stock frame) enables deviation colouring and gouge measurement.
   **/
  public static function fromToolpathProgram(program:ToolpathProgram, ?spacing:Float,
      ?targetMesh:{positions:Array<Float>, indices:Array<Int>}):Result<StockSimulationSession, String> {
    if (program.setups.length == 0) return Err("ToolpathProgram has no setup");
    final stock = program.setups[0].stock;
    if (stock == null) return Err("ToolpathProgram setup has no stock");
    final width = stock.maxX - stock.minX;
    final height = stock.maxY - stock.minY;
    final depth = stock.top - stock.bottom;
    if (!(width > 0.0) || !(height > 0.0) || !(depth > 0.0))
      return Err("ToolpathProgram stock dimensions must be positive");
    final frame = Vec3((stock.minX + stock.maxX) * 0.5, (stock.minY + stock.maxY) * 0.5,
      (stock.bottom + stock.top) * 0.5);
    final faces = width * height + height * depth + depth * width;
    final resolvedSpacing = spacing ?? Math.max(SPACING, Math.sqrt(faces / 1900000.0));
    if (!Math.isFinite(resolvedSpacing) || resolvedSpacing <= 0.0)
      return Err("Stock simulation spacing must be positive");
    try {
      final controller = CncController(CncDialect.LinuxCnc, program.tools);
      final text = CncWriter.write(program, controller);
      final read = CncCompiler.compileDetailed(text, controller, Vec3(0.0, 0.0, stock.safeZ));
      if (read.diagnostics.length > 0) return Err('The posted program does not read back: ${read.diagnostics[0]}');
      final moves = CutMoves.fromProgram(read.program, frame);
      final operations = [for (i in 0...read.program.ops.length) {
        final idx = provenanceOf(read.program.ops[i]).operationIndex;
        idx ?? 1;
      }];
      final lattice = StockLattice.covering(-width / 2, -height / 2, -depth / 2, width / 2, height / 2, depth / 2,
        resolvedSpacing);
      final target:Null<Stock> = if (targetMesh != null && targetMesh.positions.length > 0
        && targetMesh.indices.length > 0) {
          Stock.fromTriangles(lattice, targetMesh.positions, targetMesh.indices);
        } else {
        null;
      };
      try {
        return Ok(StockSimulationSession(width, height, depth,
          StockSimulationProgram(text.split("\n"), moves, operations, lattice, target, [], null)));
      } catch (error:Exception) {
        target?.dispose();
        return Err(error.message);
      }
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  /** The simulation of an attached job; see `fromMachiningJob`. */
  public static function fromAttachment(job:MachiningJobAttachment, ?options:CamJobCompileOptions,
      ?spacing:Float):Result<StockSimulationSession, String> {
    final plan = try CamJobVerifier.plan(job, options, null, true);
    final low = plan.low.sub(plan.frame);
    final high = plan.high.sub(plan.frame);
    final width = high.x - low.x;
    final height = high.y - low.y;
    final depth = high.z - low.z;
    final faces = width * height + height * depth + depth * width;
    final lattice = try CamJobVerifier.lattice(plan, spacing ?? Math.max(SPACING, Math.sqrt(faces / 1900000.0)));
    final target = try CamJobVerifier.targetStock(plan, lattice, options);
    final fixtures = [for (fixture in plan.compiled.setup.stock?.fixtures ?? [])
      StockFixtureBox(fixture.name, Vec3(fixture.minX, fixture.minY, fixture.minZ).sub(plan.frame),
      Vec3(fixture.maxX, fixture.maxY, fixture.maxZ).sub(plan.frame))];
    try {
      return Ok(StockSimulationSession(width, height, depth,
        StockSimulationProgram(plan.gcode, plan.moves, plan.operationNumbers, lattice, target, fixtures, job)));
    } catch (error:Exception) {
      target?.dispose();
      return Err(error.message);
    }
  }

  /** The built-in program and the part it should leave. */
  static function demoInput(width:Float, height:Float, depth:Float):StockSimulationProgram {
    final program = demoProgram(width, height, depth);
    final controller = CncController(LinuxCnc, program.program.tools);
    final setup = Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: 0, maxX: width, minY: 0, maxY: height, top: 0, bottom: -depth, safeZ: program.safeZ
    }));
    final authored = ToolpathProgram(program.program.ops, program.program.tools, [setup]);
    final text = CncWriter.write(authored, controller);
    final compiled = CncCompiler.compileDetailed(text, controller);
    if (compiled.diagnostics.length > 0) throw "Stock simulation program does not compile: " + compiled.diagnostics[0];
    if (compiled.program.ops.length
      != program.program.ops.length) {
      throw "Stock simulation G-code does not match its CAM operations";
    }
    // Compiled ops follow the CAM ops one for one; each CAM op records its operation number.
    final operations = [for (op in program.program.ops) {
      final index = provenanceOf(op).operationIndex;
      index ?? 0;
    }];
    // Work coordinates put the block's top corner at the origin; the object centres the
    // block, so object = work - (width / 2, height / 2, -depth / 2).
    final moves = CutMoves.fromProgram(compiled.program, Vec3(width / 2, height / 2, -depth / 2));
    // Rays at cell centres, so none lies exactly on the program's millimetre-round walls,
    // where cut stock and the finished part's mesh could disagree about which side it is on.
    final faces = width * height + height * depth + depth * width;
    final resolvedSpacing = Math.max(SPACING, Math.sqrt(faces / 400000.0));
    final lattice = StockLattice.covering(-width / 2, -height / 2, -depth / 2, width / 2, height / 2, depth / 2,
      resolvedSpacing);
    final part = finishedPart(width, height, depth, program);
    defer part.close();
    final target = materia.stock.cad.CadStock.fromMesh(lattice, part.shape.tessellate(1e-6, 0.1));
    return StockSimulationProgram(text.split("\n"), moves, operations, lattice, target, [], null);
  }

  /** The moves as straight pieces, arcs in half-millimetre chords. */
  static function segmentsOf(moves:Array<CutMove>):Array<StockPathSegment> {
    final segments:Array<StockPathSegment> = [];
    for (move in moves) {
      if (move.motion is Path(geometry)) {
        final length = GeometryTools.length(geometry);
        final count = switch geometry {
          case Line(_, _):
            1;
          case _:
            Math.max(1, Math.ceil(length / 0.0005)).toInt();
        };
        var previous = GeometryTools.pointAt(geometry, 0.0);
        for (index in 1...count + 1) {
          final next = GeometryTools.pointAt(geometry, index == count ? length : length * index / count);
          segments.push(StockPathSegment(previous, next, move.rapid));
          previous = next;
        }
      }
    }
    return segments;
  }

  /** The toolpath as thin ribbons, cuts and rapids in their own colours; null without moves. */
  public function toolpathOverlayGeometry():Null<GeometryData> return CamJobToolpathOverlay.toolpath(toolpathSegments);

  /** The job's clamps as boxes; null without any. */
  public function fixtureOverlayGeometry():Null<GeometryData> return CamJobToolpathOverlay.fixtures(fixtureBoxes);

  public function moveCount():Int return moves.length;

  public function position():Int return timeline.position;

  public function seek(position:Int):Void {
    timeline.seek(Math.max(0, Math.min(moves.length, position)).toInt());
    if (picked != null && !timeline.stock.history.contains(picked)) picked = null;
  }

  public function setColorBy(mode:String):Void {
    if (mode != "operation" && mode != "deviation") throw 'Unknown stock colouring "$mode"';
    if (mode == "deviation" && target == null) throw "There is no finished part to compare the stock with";
    colorBy = mode;
  }

  /** The stock as it is now, in the object's frame, coloured by the current mode. */
  public function geometry():GeometryData {
    final stock = timeline.stock;
    final part = target;
    final coloring:StockColoring = colorBy == "deviation" && part != null
      ? ByDeviation(part, TOLERANCE, ON_TARGET, LEFTOVER, GOUGE) : BySource(operationColour, UNTOUCHED);
    final mesh = stock.contour(0, 0, stock.tilesX(), stock.tilesY(), coloring);
    final geometry = GeometryData();
    geometry.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, mesh.positions, mesh.vertexCount,
      12);
    geometry.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, mesh.normals, mesh.vertexCount, 12);
    geometry.addStream(NksceneVertexSemantic.Color0, NksceneVertexFormat.Unorm8x4, mesh.colors, mesh.vertexCount, 4);
    geometry.setIndexBuffer(mesh.indices, mesh.triangleCount * 3);
    geometry.setBounds(-width / 2, -height / 2, -depth / 2, width / 2, height / 2, depth / 2);
    lastMesh = mesh;
    return geometry;
  }
  var lastMesh:Null<materia.stock.StockMesh> = null;

  /**
    Picks the surface under triangle `triangle` of the last geometry: the move
    that made it becomes `picked`, or null for untouched stock.
   **/
  public function pick(triangle:Int):Null<CutMove> {
    final mesh = lastMesh;
    if (mesh == null || triangle < 0 || triangle >= mesh.triangleCount) return picked = null;
    final source = mesh.sourceAt(triangle);
    return picked = source < 0 ? null : timeline.stock.history[source];
  }

  /** "Operation 1 · line 42: G1 X12 Y8" for a move. */
  public function describe(move:CutMove):String {
    final line = move.provenance.line;
    final text = line >= 1 && line <= gcode.length ? gcode[line - 1].trim() : "";
    return 'Operation ${operationOf(move)} · line $line: $text';
  }

  public function operationOf(move:CutMove):Int return operations[move.opIndex];

  /** Moves that removed stock at rapid feed, over the whole program. */
  public function rapidContacts():Int {
    var count = 0;
    for (outcome in timeline.outcomes) {
      if (outcome.move.rapid && outcome.removed > 0.0) count++;
    }
    return count;
  }

  /** Moves whose shank or holder touched stock, over the whole program. */
  public function collisions():Int {
    var count = 0;
    for (outcome in timeline.outcomes) {
      if (outcome.shankContact > 0.0 || outcome.holderContact > 0.0) count++;
    }
    return count;
  }

  /** Deepest gouge into the finished part at the current position, in metres. */
  public function deepestGouge():Float {
    var deepest = 0.0;
    final part = target;
    if (part == null) return deepest;
    for (comparison in timeline.stock.compareAll(part)) deepest = Math.max(deepest, comparison.deepestGouge());
    return deepest;
  }

  /** Run the full program through StockKit and return structured contact, removal, and gouge verification metrics. */
  public function verify(gougeToleranceMm:Float = 0.5):StockSimulationVerification {
    seek(moves.length);
    final rapids = rapidContacts();
    final cols = collisions();
    var removedM3 = 0.0;
    for (outcome in timeline.outcomes) removedM3 += outcome.removed;
    final remainingM3 = timeline.stock.volume();
    final gougeMm = (deepestGouge() * 1000.0).roundTo(3);
    final ok = rapids == 0 && cols == 0 && gougeMm <= gougeToleranceMm;
    return StockSimulationVerification(moves.length, rapids, cols, (removedM3 * 1e9).roundTo(2),
      (remainingM3 * 1e9).roundTo(2), gougeMm, ok);
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    timeline.dispose();
    timeline.stock.dispose();
    target?.dispose();
  }

  static function provenanceOf(op:ToolpathOp):materia.toolpath.path.Provenance return switch op {
    case SetSetup(_, provenance), Move(_, _, _, _, provenance), MachineMove(_, _, _, _, provenance), PositionJoint(_,
      _,
      provenance), WaitSignal(_,
      _,
      _,
      provenance), FeedPerRevolution(_,
      _,
      _,
      provenance), ElectronicGear(_,
      _,
      provenance), ReleaseGear(_,
      provenance), Dwell(_,
      provenance), Spindle(_,
      _,
      provenance), Coolant(_,
      _,
      provenance), ToolChange(_,
      provenance), ToolLengthOffset(_,
      _,
      provenance), OptionalStop(provenance), ProgramStop(provenance), End(provenance), Deposit(_,
      _,
      _,
      provenance), DepositOff(provenance), FilamentMove(_,
      _,
      provenance), Heat(_,
      _,
      _,
      provenance), Fan(_,
      _,
      provenance), Layer(_,
      _,
      provenance), Feature(_,
      provenance), PrintObject(_,
      _,
      provenance):
      provenance;
  };

  function operationColour(move:CutMove):Int return OPERATION_COLOURS[(operationOf(move)
    - 1) % OPERATION_COLOURS.length];

  /** Work-coordinate geometry of the demo, in metres. */
  static function demoProgram(width:Float, height:Float, depth:Float):{
    program:ToolpathProgram,
    safeZ:Float,
    outer:Array<Float>,
    boss:Array<Float>,
    pocketDepth:Float,
    holes:Array<Vec3>,
    holeDiameter:Float,
    holeDepth:Float
  } {
    final size = Math.min(width, height);
    final margin = 0.15 * size;
    final outer = [margin, margin, width - margin, height - margin];
    final bossHalfX = 0.15 * (width - 2 * margin), bossHalfY = 0.15 * (height - 2 * margin);
    final boss = [width / 2 - bossHalfX, height / 2 - bossHalfY, width / 2 + bossHalfX, height / 2 + bossHalfY];
    final diameter = Math.max(0.002, Math.min(0.006, size / 15));
    final pocketDepth = Math.min(0.5 * depth, 0.004);
    final mill = Tool.shaped(1, 0.0, CutterProfile.flat(diameter, 0.02).withShank(diameter, 0.02));
    final drillDiameter = Math.max(0.0015, diameter / 2);
    final drill = Tool.shaped(2, 0.0, CutterProfile.vee(drillDiameter, 118 * Math.PI / 180, 0.02));
    final holeDepth = Math.min(0.8 * depth, 0.008);
    final inset = margin / 2;
    final holes = [
      Vec3(inset, inset, 0),
      Vec3(width - inset, inset, 0),
      Vec3(width - inset, height - inset, 0),
      Vec3(inset, height - inset, 0)
    ];
    final mm = 1000.0;
    function rectangle(r:Array<Float>):Curve return Curve.polyline([
      Vector(r[0] * mm, r[1] * mm),
      Vector(r[2] * mm, r[1] * mm),
      Vector(r[2] * mm, r[3] * mm),
      Vector(r[0] * mm, r[3] * mm)
    ],
      true);
    final outerCurve = rectangle(outer), bossCurve = rectangle(boss);
    final sketch = Sketch.face(outerCurve, [bossCurve]);
    final face = sketch.shape.faces().at(0);
    final safeZ = 0.005;
    final program = CamJob(safeZ, 10000).pocketFace(face,
      mill,
      -pocketDepth,
      0.005,
      0.45 * diameter,
      0.001,
      {unit: "mm", chordToleranceMetres: 0.00005, plungeFeed: 0.001}).drill(holes,
      drill,
      -holeDepth,
      0.002,
      0.002).finish();
    face.close();
    sketch.close();
    outerCurve.close();
    bossCurve.close();
    return {
      program: program,
      safeZ: safeZ,
      outer: outer,
      boss: boss,
      pocketDepth: pocketDepth,
      holes: holes,
      holeDiameter: drillDiameter,
      holeDepth: holeDepth
    };
  }

  /**
    The part the demo program should leave, in the object's frame: the block
    minus the pocket around the boss (square corners: a round cutter leaves
    fillets there, which show as leftover) and minus the drilled holes as
    cylinders (the drill's cone tip shows as leftover below them).
   **/
  static function finishedPart(width:Float, height:Float, depth:Float, program:{
    program:ToolpathProgram,
    safeZ:Float,
    outer:Array<Float>,
    boss:Array<Float>,
    pocketDepth:Float,
    holes:Array<Vec3>,
    holeDiameter:Float,
    holeDepth:Float
  }):Part {
    final parts:Array<Part> = [];
    // `parts` owns what this returns.
    @:borrowed function place(part:Part, x:Float, y:Float, z:Float):Part {
      final placed = part.translated(Vector(x, y, z));
      parts.push(part);
      parts.push(placed);
      return placed;
    }
    final ox = -width / 2, oy = -height / 2, top = depth / 2;
    final outer = program.outer, boss = program.boss;
    final result = place(Part.box(width, height, depth, Min, Min, Min), ox, oy, -depth / 2);
    final cavity = place(Part.box(outer[2] - outer[0], outer[3] - outer[1], program.pocketDepth + 0.001, Min, Min, Min),
      ox + outer[0],
      oy + outer[1],
      top - program.pocketDepth);
    final island = place(Part.box(boss[2] - boss[0], boss[3] - boss[1], program.pocketDepth + 0.002, Min, Min, Min),
      ox + boss[0],
      oy + boss[1],
      top - program.pocketDepth - 0.001);
    final pocket = cavity.subtract(island);
    parts.push(pocket);
    var next = result.subtract(pocket);
    for (hole in program.holes) {
      final cylinder = Part.cylinderSpan(program.holeDiameter / 2,
        top - program.holeDepth,
        top + 0.001,
        ox + hole.x,
        oy + hole.y);
      parts.push(cylinder);
      parts.push(next);
      next = next.subtract(cylinder);
    }
    for (part in parts) {
      if (part != next) part.close();
    }
    return next;
  }
}
