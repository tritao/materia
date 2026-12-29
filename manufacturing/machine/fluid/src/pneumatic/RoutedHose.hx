package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.machine.catalog.Catalog;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.PortKind;
import std.thread.Once;

/** A maker's stock hose, sold by length: its tube sizes and mass per metre. */
typedef HoseStockRow = {
  final maker:String;
  final designation:String;
  final label:String;
  final outerDiameterMm:Float;
  final innerDiameterMm:Float;
  final massPerMetreKg:Float;
  final material:String;
}

/** Optional service, material, recipe-visibility and catalogue metadata for `RoutedHose`. */
typedef RoutedHoseOptions = {
  ?serviceKind:PortKind,
  ?material:String,
  ?codeOnly:Bool,
  ?stockRow:HoseStockRow
}

/** One cut hose with an authored centreline in its member frame (millimetres): cut from a maker's stock
 * (`stock`) or from custom tube sizes. The solid envelope follows the route; mass follows centreline length. */
class RoutedHose extends MachineComponent {
  public static inline final CUSTOM = "custom";
  static final table = Once<Catalog<HoseStockRow>>();

  public static function catalog():Catalog<HoseStockRow> {
    return table.get(() -> Catalog("hose stock",
      row -> row.designation,
      [{
        maker: "Schmalz",
        designation: "10.07.09.00001",
        label: "VSL 4-2 PU MI-TR",
        outerDiameterMm: 4,
        innerDiameterMm: 2,
        massPerMetreKg: 0.011,
        material: "polyurethane PU"
      }],
      _ -> ({
        source: "https://www.schmalz.co.jp/en-jp/products/vacuum-technology-for-automation-301607/vacuum-components-301608/filters-and-connections-308965/hoses-and-connections-309034/vacuum-compressed-air-hoses-vsl-309035/10.07.09.00001",
        standard: null,
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope,
        verifiedFields: ["outerDiameterMm", "innerDiameterMm", "massPerMetreKg"]
      })));
  }

  /** A cut of stock `designation` along `route`; its part number is the stock and cut length. */
  public static function stock(designation:String, route:Array<Vector>, serviceKind:PortKind = Vacuum):RoutedHose {
    final row = catalog().get(designation);
    var length = 0.0;
    if (route != null) {
      for (i in 0...route.length - 1) {
        if (route[i] != null
          && route[i + 1] != null) {
          length += route[i + 1].subtract(route[i]).length();
        }
      }
    }
    return RoutedHose('${row.designation}-L${Dimension.format(length)}',
      route,
      row.outerDiameterMm,
      row.innerDiameterMm,
      row.massPerMetreKg,
      {serviceKind: serviceKind, material: row.material, codeOnly: false, stockRow: row});
  }

  /** The stock it is cut from, or null for a custom hose. */
  public final stockRow:Null<HoseStockRow>;
  static inline final COLLISION_SIDES:Int = 12;
  public final route:Array<Vector>;
  public final lengthMm:Float;
  public final serviceKind:PortKind;

  public function new(designation:String,
      route:Array<Vector>,
      public final outerDiameterMm:Float,
      public final innerDiameterMm:Float,
      public final massPerMetreKg:Float,
      ?options:RoutedHoseOptions) {
    final serviceKind = options?.serviceKind ?? PortKind.Vacuum;
    final material = options?.material ?? "polyurethane PU";
    final codeOnly = options?.codeOnly ?? true;
    final stockRow = options?.stockRow;
    this.serviceKind = serviceKind;
    if (route == null || route.length < 2 || !Math.isFinite(outerDiameterMm) || outerDiameterMm <= 0
      || !Math.isFinite(innerDiameterMm) || innerDiameterMm <= 0 || innerDiameterMm >= outerDiameterMm
      || !Math.isFinite(massPerMetreKg) || massPerMetreKg <= 0 || (serviceKind != Vacuum && serviceKind != Pneumatic
      && serviceKind != ScrewFeed)) {
      throw "Routed hose needs a route, wall thickness, mass per metre and fluid service";
    }
    final copied:Array<Vector> = [];
    for (point in route) {
      if (point == null || !Math.isFinite(point.x)
        || !Math.isFinite(point.y) || !Math.isFinite(point.z)) {
        throw "Routed hose points must be finite";
      }
      copied.push(Vector(point.x, point.y, point.z));
    }
    var length = 0.0;
    for (i in 0...copied.length - 1) {
      final segment = copied[i + 1].subtract(copied[i]);
      final extent = segment.length();
      if (!(extent > 0)) throw "Routed hose has a zero-length segment";
      length += extent;
    }
    final serviceLabel = if (serviceKind == Vacuum) "vacuum"
      else if (serviceKind == Pneumatic) "air" else "screw delivery";
    super(designation,
      'Routed $serviceLabel hose, ${Math.round(length)} mm cut',
      material,
      codeOnly);
    this.route = copied;
    this.stockRow = stockRow;
    this.lengthMm = length;
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", stockRow == null ? "Assumed" : "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", stockRow == null ? "" : catalog().metadata(stockRow.designation).source)));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("start", Mount, AssemblyFrames.axial(copied[0].x, copied[0].y, copied[0].z));
    final end = copied[copied.length - 1];
    addConnector("end", Mount, AssemblyFrames.axial(end.x, end.y, end.z));
    addPort({
      name: "input",
      kind: serviceKind,
      role: Consumer,
      iface: PushIn(outerDiameterMm),
      required: true,
      connector: "start"
    });
    addPort({
      name: "output",
      kind: serviceKind,
      role: Supply,
      iface: PushIn(outerDiameterMm),
      required: false,
      connector: "end"
    });
    addBridge("input", "output");
    var weightedX = 0.0;
    var weightedY = 0.0;
    var weightedZ = 0.0;
    for (i in 0...copied.length - 1) {
      final a = copied[i];
      final b = copied[i + 1];
      final fraction = b.subtract(a).length() / length;
      weightedX += fraction * (a.x + b.x) / 2;
      weightedY += fraction * (a.y + b.y) / 2;
      weightedZ += fraction * (a.z + b.z) / 2;
    }
    final mass = massPerMetreKg * length / 1000;
    var tensor = InertiaTensor.zero();
    for (i in 0...copied.length - 1) {
      final a = copied[i];
      final b = copied[i + 1];
      final delta = b.subtract(a);
      final segmentLength = delta.length();
      final segmentMass = mass * segmentLength / length;
      final ux = delta.x / segmentLength;
      final uy = delta.y / segmentLength;
      final uz = delta.z / segmentLength;
      final radius = outerDiameterMm / 2;
      final perpendicular = segmentMass * (segmentLength * segmentLength / 12 + radius * radius / 4);
      final parallel = segmentMass * radius * radius / 2;
      final difference = parallel - perpendicular;
      final centreX = (a.x + b.x) / 2 - weightedX;
      final centreY = (a.y + b.y) / 2 - weightedY;
      final centreZ = (a.z + b.z) / 2 - weightedZ;
      tensor = tensor.add(InertiaTensor(perpendicular + difference * ux * ux,
        difference * ux * uy,
        difference * ux * uz,
        perpendicular + difference * uy * uy,
        difference * uy * uz,
        perpendicular + difference * uz * uz).shifted(segmentMass,
        centreX,
        centreY,
        centreZ));
    }
    declareMass(mass, Vector(weightedX, weightedY, weightedZ), tensor);
    // The CAD union follows the routed centreline, but a single convex hull of
    // the whole hose would fill the empty space inside every bend. Keep one
    // conservative capsule hull per straight tube segment for collision use.
    addFacet(CollisionHullFacet(segmentCollisionHulls(copied, outerDiameterMm / 2)));
  }

  static function segmentCollisionHulls(route:Array<Vector>, radius:Float):Array<Array<Float>> {
    final expanded = radius / Math.cos(Math.PI / COLLISION_SIDES);
    final result:Array<Array<Float>> = [];
    for (i in 0...route.length - 1) {
      final start = route[i];
      final end = route[i + 1];
      final direction = end.subtract(start).normalized();
      final reference = Math.abs(direction.z) < 0.9 ? Vector.Z() : Vector.X();
      final u = direction.cross(reference).normalized();
      final v = direction.cross(u).normalized();
      final first = start.subtract(direction.scale(radius));
      final last = end.add(direction.scale(radius));
      final hull:Array<Float> = [];
      for (centre in [first, last]) {
        for (side in 0...COLLISION_SIDES) {
          final angle = 2 * Math.PI * side / COLLISION_SIDES;
          final point = centre.add(u.scale(expanded * Math.cos(angle))).add(v.scale(expanded * Math.sin(angle)));
          hull.push(point.x);
          hull.push(point.y);
          hull.push(point.z);
        }
      }
      result.push(hull);
    }
    return result;
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.pneumatic.routed-hose", [
      ComponentRecipeSupport.choice("stock", [CUSTOM].concat(catalog().designations().copy()), CUSTOM),
      ComponentRecipeSupport.text("designation", "HOSE"),
      ComponentRecipeSupport.text("route", ComponentRecipeSupport.defaultRoute()),
      ComponentRecipeSupport.length("outerDiameterMm", 4),
      ComponentRecipeSupport.length("innerDiameterMm", 2),
      ComponentRecipeSupport.scalar("massPerMetreKg", 0.01),
      ComponentRecipeSupport.choice("service", ["Vacuum", "Pneumatic", "ScrewFeed"], "Vacuum")
    ], v -> {
      final service = if (v.token("service") == "Vacuum") materia.machine.component.PortKind.Vacuum
        else if (v.token("service")
        == "Pneumatic") materia.machine.component.PortKind.Pneumatic else materia.machine.component.PortKind.ScrewFeed;
      // Stock sets the tube and part number; only the route and service are the cut's own.
      return v.token("stock") != CUSTOM ? stock(v.token("stock"),
        ComponentRecipeSupport.route(v.token("route")), service) : RoutedHose(v.token("designation"),
        ComponentRecipeSupport.route(v.token("route")),
        v.number("outerDiameterMm"),
        v.number("innerDiameterMm"),
        v.number("massPerMetreKg"),
        {serviceKind: service, material: "polyurethane PU", codeOnly: false});
    }, true, {bomExcludedInputs: ["route"]}).procured(v -> {
      final selected = v.token("stock");
      if (selected == CUSTOM) return Buy(null, null, null);
      final row = catalog().get(selected);
      return Buy(row.maker, row.designation, null);
    }).requiring(v -> {
      final selected = v.token("stock"), row = selected == CUSTOM ? null : catalog().get(selected);
      return [
        materia.machine.component.Procurement.ProcurementCodec.requirement("outerDiameter", "mm", null, null,
          row?.outerDiameterMm ?? v.number("outerDiameterMm")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("innerDiameter", "mm", null, null,
          row?.innerDiameterMm ?? v.number("innerDiameterMm")),
        materia.machine.component.Procurement.ProcurementCodec.choice("service", v.token("service")),
        materia.machine.component.Procurement.ProcurementCodec.choice("material",
          row?.material ?? v.token("material"))
      ];
    }));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(RoutedHose) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setToken("stock",
    stockRow?.designation ?? CUSTOM).setToken("designation",
    designation).setToken("route",
    ComponentRecipeSupport.routeText(route)).setNumber("outerDiameterMm",
    outerDiameterMm).setNumber("innerDiameterMm",
    innerDiameterMm).setNumber("massPerMetreKg",
    massPerMetreKg).setToken("service",
    '$serviceKind').setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final radius = outerDiameterMm / 2;
    // Segments overlap at bends but stop flush at the authored ports: extending the first or last end would bury the hose
    // in the part it connects to.
    return b.label(b.unionAll([for (i in 0...route.length - 1) {
      final delta = route[i + 1].subtract(route[i]), direction = delta.normalized();
      final before = i == 0 ? 0.0 : radius, after = i == route.length - 2 ? 0.0 : radius;
      b.cylinderAlong(route[i], direction, radius, -before, delta.length() + after);
    }]), "Hose");
  }
}
