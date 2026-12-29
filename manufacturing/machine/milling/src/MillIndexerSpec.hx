package materia.machine.milling;

import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentValues;
import materia.material.ValueBasis;

typedef MillIndexerField = {name:String, value:Float, unit:String, basis:ValueBasis, reason:String};

/** A bought 4th-axis rotary (worm-driven, braked) with its tailstock and work chuck. Every value keeps its own
 * provenance, as `materia.machine.motion.RotaryAxisSpec` does for direct-drive tables. Lengths in mm.
 *
 * Frame: the A axis runs along +X at `centreHeight` above the mounting face; X zero is the faceplate's front face.
 */
class MillIndexerSpec {
  final data:ComponentValues;

  /** Reads its own fields from `values`, which may be a member's full recipe inputs. */
  public function new(?values:ComponentValues) {
    final own = ComponentValues();
    if (values != null) {
      for (parameter in parameters()) {
        final value = values.get(parameter.name);
        if (value != null) own.set(parameter.name, value);
      }
    }
    data = P.resolve(parameters(), own);
    for (row in all()) {
      if (!Math.isFinite(row.value) || row.value <= 0 || row.reason.trim() == "")
        throw 'Invalid indexer value ${row.name}';
    }
    if (number("housingRadius") >= number("centreHeight") || number("faceDiameter") / 2 >= number("centreHeight")
      || number("chuckDiameter") / 2 >= number("centreHeight") || number("bore") >= number("faceDiameter")) {
      throw "Indexer housing, faceplate and chuck must clear the mounting face and keep a through bore";
    }
  }

  public function number(name:String):Float return data.number(name);

  public function basis(name:String):ValueBasis return switch data.token(name + "Basis") {
    case "Catalog": Catalog;
    case "Measured": Measured;
    case "Derived": Derived;
    case "Stated": Stated;
    case "Assumed": Assumed;
    default: throw "Invalid indexer value basis";
  };

  public function reason(name:String):String return data.token(name + "Reason");

  public function all():Array<MillIndexerField>
    return [for (row in defaults()) {
      name: row.name,
      value: number(row.name),
      unit: row.unit,
      basis: basis(row.name),
      reason: reason(row.name)
    }];

  public function report():Array<{name:String, value:Float, unit:String, basis:String, reason:String}>
    return [for (row in all()) {
      name: row.name,
      value: row.value,
      unit: row.unit,
      basis: '${row.basis}',
      reason: row.reason
    }];

  public function values():ComponentValues return data.copy();

  /** Radius the rotating members sweep about A: faceplate or chuck, whichever is larger. */
  public function rotatingRadius():Float return Math.max(number("faceDiameter"), number("chuckDiameter")) / 2;

  /** Highest point of the stationary rotary body above its mounting face. */
  public function bodyTop():Float return Math.max(number("centreHeight") + number("housingRadius"),
    number("motorHeight"));

  public static function parameters():Array<ComponentParameter> {
    final out:Array<ComponentParameter> = [];
    for (row in defaults()) {
      out.push(P.quantity(row.name, row.value, row.unit));
      out.push(P.choice(row.name + "Basis", ["Catalog", "Measured", "Assumed", "Derived", "Stated"],
        '${row.basis}'));
      out.push(P.text(row.name + "Reason", row.reason));
    }
    return out;
  }

  /** A 180-class NC rotary (Lyndex-Nikken CNCZ180 class). The catalogue PDFs could not be retrieved, so the published
   * values come from a used-unit listing and every outline value is assumed until a vendor drawing replaces it. */
  public static function defaults():Array<MillIndexerField> {
    final listing =
      "Lyndex-Nikken CNCZ180 class, published in a used-unit listing (equipt.com 170737); confirm on the vendor drawing.";
    final outline = "Assumed outline for a 180-class worm rotary; replace from the vendor drawing.";
    return [
      {name: "centreHeight", value: 135, unit: "mm", basis: Catalog, reason: listing + " 5.31 in."},
      {name: "faceDiameter", value: 180, unit: "mm", basis: Catalog, reason: listing + " 7 in face."},
      {name: "bore", value: 60, unit: "mm", basis: Catalog, reason: listing + " 2.36 in through bore."},
      {name: "clampTorque", value: 303, unit: "N m", basis: Catalog, reason: listing},
      {name: "faceThickness", value: 25, unit: "mm", basis: Assumed, reason: outline},
      {
        name: "bodyLength",
        value: 190,
        unit: "mm",
        basis: Assumed,
        reason: outline + " Housing behind the faceplate, along A."
      },
      {name: "bodyWidth", value: 210, unit: "mm", basis: Assumed, reason: outline + " Base across A."},
      {
        name: "housingRadius",
        value: 100,
        unit: "mm",
        basis: Assumed,
        reason: outline + " Round worm-wheel housing about A."
      },
      {
        name: "motorWidth",
        value: 100,
        unit: "mm",
        basis: Assumed,
        reason: outline + " Servo and cover beside the housing, -Y side."
      },
      {name: "motorHeight", value: 170, unit: "mm", basis: Assumed, reason: outline},
      {name: "wormRatio", value: 90, unit: "ratio", basis: Assumed, reason: "Typical 180-class worm ratio; confirm."},
      {
        name: "servoPower",
        value: 750,
        unit: "W",
        basis: Assumed,
        reason: "Typical 180-class rotary servo, a generic 750 W class; confirm with the vendor."
      },
      {
        name: "wormEfficiency",
        value: 0.6,
        unit: "ratio",
        basis: Assumed,
        reason: "Typical single-start worm set at this ratio; confirm with the vendor."
      },
      {
        name: "maxSpeed",
        value: 33.3 * Math.PI / 30,
        unit: "rad/s",
        basis: Assumed,
        reason: "3000 rpm servo through 1:90; confirm with the vendor."
      },
      {
        name: "indexAccuracy",
        value: 20 * Math.PI / 648000,
        unit: "rad",
        basis: Assumed,
        reason: "Typical worm indexer, 20 arcsec; confirm."
      },
      {
        name: "repeatability",
        value: 4 * Math.PI / 648000,
        unit: "rad",
        basis: Assumed,
        reason: "Typical worm indexer, 4 arcsec; confirm."
      },
      {
        name: "loadWithTailstock",
        value: 150,
        unit: "kg",
        basis: Assumed,
        reason: "Typical 180-class rating with tailstock; confirm."
      },
      {name: "mass", value: 60, unit: "kg", basis: Assumed, reason: "Typical 180-class unit with servo; confirm."},
      {
        name: "rotatingMass",
        value: 8,
        unit: "kg",
        basis: Assumed,
        reason: "Faceplate, spindle and worm wheel share of the unit mass."
      },
      {
        name: "brakePressure",
        value: 500000,
        unit: "Pa",
        basis: Assumed,
        reason: "Pneumatic brake at 5 bar; confirm the rated pressure."
      },
      {
        name: "tailstockLength",
        value: 170,
        unit: "mm",
        basis: Assumed,
        reason: "Manual tailstock outline; replace from the vendor drawing."
      },
      {
        name: "tailstockWidth",
        value: 140,
        unit: "mm",
        basis: Assumed,
        reason: "Manual tailstock outline; replace from the vendor drawing."
      },
      {
        name: "quillDiameter",
        value: 40,
        unit: "mm",
        basis: Assumed,
        reason: "MT3 quill; replace from the vendor drawing."
      },
      {
        name: "quillStroke",
        value: 30,
        unit: "mm",
        basis: Assumed,
        reason: "Manual quill stroke; replace from the vendor drawing."
      },
      {name: "tailstockMass", value: 15, unit: "kg", basis: Assumed, reason: "Typical manual tailstock; confirm."},
      {
        name: "chuckDiameter",
        value: 160,
        unit: "mm",
        basis: Assumed,
        reason: "Ø160 pneumatic 4-jaw self-centring chuck: grips the 90 mm square bar (127 mm diagonal) and the Op 2 bracket shank."
      },
      {
        name: "chuckJawStroke",
        value: 3,
        unit: "mm",
        basis: Assumed,
        reason: "Pneumatic 4-jaw chuck stroke per jaw; confirm with the vendor."
      },
      {
        name: "chuckGripForce",
        value: 18000,
        unit: "N",
        basis: Assumed,
        reason: "Total grip at 6 bar for a Ø160 pneumatic chuck; confirm with the vendor."
      },
      {
        name: "chuckAirPressure",
        value: 600000,
        unit: "Pa",
        basis: Assumed,
        reason: "Shop air through the rotary union; confirm the union rating."
      },
      {name: "jawMass", value: 0.4, unit: "kg", basis: Assumed, reason: "Hard jaw, 25 x 24 x 35 mm steel."},
      {
        name: "chuckLength",
        value: 85,
        unit: "mm",
        basis: Assumed,
        reason: "Ø160 chuck body with adapter plate; replace from the vendor drawing."
      },
      {name: "chuckMass", value: 12, unit: "kg", basis: Assumed, reason: "Ø160 4-jaw chuck with adapter; confirm."}
    ];
  }
}
