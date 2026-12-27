package machinekit.component;

import machinekit.component.Procurement.ProcurementCodec;

/**
 * One ground stock size: a plate or flat bar whose faces are ground, so a face that only needs to be flat and parallel
 * needs no machining.
 */
typedef GroundStockRow = {
  var id:String;
  /** "plate" or "flat bar". */
  var kind:String;
  /** A material library spec. */
  var material:String;
  var thickness:Float;
  var thicknessTolerance:Float;
  var flatness:Float;
  var parallelism:Float;
  var roughnessRa:Float;
  /** Where the tolerances come from: a standard or a supplier datasheet. */
  var source:String;
  /** True while the values are typical figures not yet taken from a supplier's row for the grade bought. */
  var assumed:Bool;
}

/** How a made part is produced. */
enum RouteKind {
  /** Cut from ground plate or flat bar; only the faces named in `machinedFaces` are touched after grinding. */
  GroundStock;
  /** Sawn bright drawn bar with drilled/counterbored and reamed joint holes. */
  SawnBar;
  /** Laser- or waterjet-cut plate, flat as rolled. */
  CutPlate;
  /** Cut and brake-formed sheet; bend count is distinct from machining setups. */
  FoldedSheet;
  /** CNC milled from a block, in `setups` setups on a 3-axis mill. */
  Milled;
  /** Turned on a lathe, in `setups` setups. */
  Turned;
}

typedef SheetForm = {
  final thickness:Float;
  final bends:Int;
  final insideRadius:Float;
}

typedef BarBlank = {
  final width:Float;
  final thickness:Float;
  final length:Float;
  final source:String;
  final assumed:Bool;
}

/** A machined face and what is asked of it. Faces not listed stay as the stock or the cut leaves them. */
typedef MachinedFace = {
  /** The part's own name for the face. */
  var name:String;
  /** Flatness (or position, for a bore) the function needs, mm. */
  var tolerance:Float;
  /** Surface roughness Ra, micrometres, or null when the process leaves it. */
  var roughnessRa:Null<Float>;
}

/**
 * A hole a made part carries, in the part's own frame: what the drawing's hole table lists. `kind` is `"tapped"` (cut at the tap
 * drill `diameter`, thread `thread`, to `depth`), `"clearance"` (a bolt of size `thread` passes), `"dowel"` (drilled `diameter`,
 * reamed to `fit` at assembly) or `"bore"` (a plain bore, `nominal` the diameter it is for). `position` is the mouth, `direction`
 * the unit vector into the part, `depth` measured from the mouth along it. A slot is one hole whose `diameter` is the slot width: it
 * runs `slotLength` mm between the centres of its two round ends, along the unit vector `slotAxis` (perpendicular to `direction`), `position`
 * the middle of the slot.
 */
typedef RouteHole = {
  var id:String;
  var kind:String;
  var thread:Null<String>;
  /** As cut in the model's solid, mm. */
  var diameter:Float;
  /** The thread's major diameter, the dowel's or the bore's finished diameter, mm. */
  var nominal:Float;
  var fit:Null<String>;
  var depth:Float;
  var position:Array<Float>;
  var direction:Array<Float>;
  @:optional var slotLength:Null<Float>;
  @:optional var slotAxis:Array<Float>;
}

/**
 * The production route of a made part: which stock or process, how many setups and what tolerance class, and which faces
 * are machined. The route states its process text (`process()`), which the BOM carries as the part's
 * `manufacturingProcess`, and which supplier group the part goes to (`supplier()`); the faces stay with the route for the
 * drawing package.
 *
 * Rules from the hobber frame plan: a milled part fits a 3-axis mill (at most `MAX_SETUPS` setups, longest side at most
 * `MAX_EXTENT` mm) and asks tight tolerances only of its listed functional faces.
 */
class ManufacturingRoute implements ComponentFacet {
  public static inline final MAX_SETUPS:Int = 2;
  public static inline final MAX_EXTENT:Float = 600;
  /** Tolerance classes of a milled or turned part, loosest first. */
  public static function toleranceClasses():Array<String> return ["general", "fine", "tight"];

  public final kind:RouteKind;
  public final setups:Int;
  public final toleranceClass:String;
  public final stock:Null<GroundStockRow>;
  final faces:Array<MachinedFace>;
  public final sheet:Null<SheetForm>;
  public final bar:Null<BarBlank>;

  function new(kind:RouteKind, setups:Int, toleranceClass:String, stock:Null<GroundStockRow>,
      machined:Array<MachinedFace>, ?sheet:SheetForm, ?bar:BarBlank) {
    if (setups < 0) throw "A route has a non-negative number of setups";
    if (!toleranceClasses().contains(toleranceClass)) throw 'Unknown tolerance class "$toleranceClass"';
    for (face in machined) {
      if (face.name == null || face.name == "") throw "A machined face needs a name";
      if (!(face.tolerance > 0)
        || !Math.isFinite(face.tolerance)) {
        throw 'Machined face "${face.name}" needs a positive tolerance';
      }
    }
    this.kind = kind;
    this.setups = setups;
    this.toleranceClass = toleranceClass;
    this.stock = stock;
    this.sheet = sheet;
    if (bar != null && (!(bar.width > 0) || !(bar.thickness > 0) || !(bar.length > 0)
      || !Math.isFinite(bar.width + bar.thickness + bar.length) || bar.source.trim() == "")) {
      throw "Bar blank requires positive dimensions and provenance";
    }
    this.bar = bar;
    faces = [for (face in machined) {name: face.name, tolerance: face.tolerance, roughnessRa: face.roughnessRa}];
  }

  /** Cut from ground stock `row`; `machined` lists the faces that are drilled, tapped or finished after cutting. */
  public static function groundStock(row:GroundStockRow, ?machined:Array<MachinedFace>):ManufacturingRoute {
    if (row == null) throw "A ground stock route needs its stock row";
    var list = machined ?? [];
    return new ManufacturingRoute(GroundStock, list.length == 0 ? 0 : 1, "general", row, list);
  }

  /** Laser- or waterjet-cut plate; holes and the profile come with the cut. */
  public static function cutPlate():ManufacturingRoute return new ManufacturingRoute(CutPlate, 0, "general", null, []);

  public static function sawnBar(blank:BarBlank, machined:Array<MachinedFace>):ManufacturingRoute
    return new ManufacturingRoute(SawnBar, 1, "general", null, machined, null, blank);

  public static function milledFromBar(blank:BarBlank, machined:Array<MachinedFace>):ManufacturingRoute {
    if (Math.max(blank.length, Math.max(blank.width, blank.thickness)) > MAX_EXTENT)
      throw "Milled bar exceeds the three-axis machine envelope";
    return new ManufacturingRoute(Milled, 1, "general", null, machined, null, blank);
  }

  /** Formed from one blank, with the specified finished inside bend radius. */
  public static function foldedSheet(thickness:Float, bends:Int, insideRadius:Float):ManufacturingRoute {
    if (!(thickness > 0) || !Math.isFinite(thickness) || bends < 1 || !(insideRadius > 0)
      || !Math.isFinite(insideRadius)) {
      throw "Invalid formed-sheet route";
    }
    return new ManufacturingRoute(FoldedSheet, 0, "general", null, [], {
      thickness: thickness,
      bends: bends,
      insideRadius: insideRadius
    });
  }

  /**
   * Milled in `setups` setups. `extent` is the longest side of the finished part, mm. A tight class needs at least one
   * listed face to be tight about; listing a face is how a drawing says which ones.
   */
  public static function milled(setups:Int, toleranceClass:String, machined:Array<MachinedFace>,
      extent:Float):ManufacturingRoute {
    if (setups < 1 || setups > MAX_SETUPS) throw 'A milled part takes 1 to $MAX_SETUPS setups, not $setups';
    if (!(extent > 0) || extent > MAX_EXTENT)
      throw 'A milled part is at most ${Dimension.format(MAX_EXTENT)} mm long, not ${Dimension.format(extent)}';
    if (toleranceClass != "general"
      && machined.length == 0) {
      throw "A milled part with a fine or tight class lists the faces it applies to";
    }
    return new ManufacturingRoute(Milled, setups, toleranceClass, null, machined);
  }

  /** Turned in `setups` setups (one per chucking). */
  public static function turned(setups:Int, toleranceClass:String, machined:Array<MachinedFace>):ManufacturingRoute {
    if (setups < 1 || setups > MAX_SETUPS) throw 'A turned part takes 1 to $MAX_SETUPS setups, not $setups';
    return new ManufacturingRoute(Turned, setups, toleranceClass, null, machined);
  }

  /** The machined faces, copied. */
  public function machinedFaces():Array<MachinedFace> return [for (face in faces) {
    name: face.name,
    tolerance: face.tolerance,
    roughnessRa: face.roughnessRa
  }];

  /** The process text a `Make` procurement and the BOM's `manufacturingProcess` carry. */
  public function process():String return switch kind {
    case GroundStock:
      var row = stock;
      if (row == null) throw "Ground stock route lost its row";
      "ground " + row.kind + " " + Dimension.format(row.thickness) + " mm, cut"
        + (faces.length == 0 ? "" : " and machined");
    case SawnBar:
      var blank = bar;
      if (blank == null) throw "Sawn bar route lost its blank";
      'bright drawn flat bar ${Dimension.format(blank.width)}x${Dimension.format(blank.thickness)} mm, sawn, drilled and reamed';
    case CutPlate:
      "cut plate";
    case FoldedSheet:
      var form = sheet;
      if (form == null) throw "Formed sheet route lost its specification";
      "cut and formed sheet, " + Dimension.format(form.thickness) + " mm, " + form.bends + " bends, inside R"
        + Dimension.format(form.insideRadius);
    case Milled:
      "CNC milling, " + setups + (setups == 1 ? " setup, " : " setups, ") + toleranceClass + " tolerance";
    case Turned:
      "turning, " + setups + (setups == 1 ? " setup, " : " setups, ") + toleranceClass + " tolerance";
  };

  /**
   * What a quote needs to know to make the part, as structured procurement requirements: the route, its setups and tolerance class,
   * the stock row of a ground part and the tightest machined-face tolerance. A made part is specified by this route and its drawing.
   */
  public function requirements():Array<machinekit.component.Procurement.ProcurementRequirement> {
    var out = [ProcurementCodec.choice("route", '$kind')];
    if (setups > 0) out.push(ProcurementCodec.requirement("setups", "count", null, null, setups));
    out.push(ProcurementCodec.choice("toleranceClass", toleranceClass));
    var row = stock;
    if (row != null) out.push(ProcurementCodec.requirement("stockThickness", "mm", null, null, row.thickness));
    var blank = bar;
    if (blank != null) {
      out.push(ProcurementCodec.choice("barStock", "bright drawn steel"));
      out.push(ProcurementCodec.requirement("barWidth", "mm", null, null, blank.width));
      out.push(ProcurementCodec.requirement("barThickness", "mm", null, null, blank.thickness));
      out.push(ProcurementCodec.requirement("blankLength", "mm", null, null, blank.length));
      out.push(ProcurementCodec.choice("stockBasis", blank.assumed ? "ASSUMED: " + blank.source : blank.source));
    }
    var form = sheet;
    if (form != null) {
      out.push(ProcurementCodec.requirement("sheetThickness", "mm", null, null, form.thickness));
      out.push(ProcurementCodec.requirement("bends", "count", null, null, form.bends));
      out.push(ProcurementCodec.requirement("insideBendRadius", "mm", null, null, form.insideRadius));
    }
    if (faces.length > 0) {
      var tightest = 1e9;
      for (face in faces) tightest = Math.min(tightest, face.tolerance);
      out.push(ProcurementCodec.requirement("machinedFaceTolerance", "mm", null, tightest));
    }
    return out;
  }

  /** The procurement intent of a part made by this route: `Make(process)` with `requirements()`. */
  public function intent():machinekit.component.ProcurementIntent return new machinekit.component.ProcurementIntent(Make(process()),
    requirements());

  /** Who the part goes to. */
  public function supplier():String return switch kind {
    case GroundStock:
      faces.length == 0 ? "stock supplier" : "stock supplier and machine shop";
    case SawnBar:
      "bar supplier and drilling shop";
    case CutPlate:
      "plate cutter";
    case FoldedSheet:
      "sheet metal shop";
    case Milled:
      "machine shop";
    case Turned:
      "lathe shop";
  };

  public function check(component:MachineComponent):Void {
    var duplicate = ManufacturingRoute.of(component);
    if (duplicate != null) throw 'Duplicate manufacturing route on "${component.designation}"';
  }

  public function describe():String {
    var text = "route: " + process() + " (" + supplier() + ")";
    if (faces.length > 0) {
      text += "; machined: "
        + [for (face in faces) face.name + " ±" + Dimension.format(face.tolerance)].join(", ");
    }
    return text;
  }

  public static function of(component:MachineComponent):Null<ManufacturingRoute> {
    var result:Null<ManufacturingRoute> = null;
    for (facet in component.facets()) {
      if ((facet is ManufacturingRoute)) {
        if (result != null) throw 'Duplicate manufacturing route on "${component.designation}"';
        result = facet;
      }
    }
    return result;
  }
}
