package materialkit;

import materialkit.MaterialDef;

/**
 * Built-in material definitions shared by generators, the BOM, and the editor.
 *
 * Visuals are metallic-roughness PBR, as SceneKit and glTF read them: `baseColor` is sRGB. A bare metal has
 * metallic 1 and its base colour is its reflectance at normal incidence (steel about 0.56 linear, sRGB 0.78;
 * aluminium about 0.91 linear), so metal reads as metal under the viewport look's studio room. Coatings that
 * hide the metal (black oxide, paint) are dark or dielectric instead.
 */
class MaterialLibrary {
  static function material(id:String,
      name:String,
      visual:MaterialVisual,
      physical:MaterialPhysical):MaterialDef return {
        id: id,
        name: name,
        visual: visual,
        physical: physical
      };

  /**
   * Friction values are assumed handbook figures for dry contact against steel (steel and aluminium 0.6, cast
   * iron 0.4, copper alloys and plastics 0.35, wood 0.45, polyurethane 0.8, rubber 1.0), not measured lots.
   */
  public static function all():Array<MaterialDef> return [
    material("neutral", "Neutral", {baseColor: [0.7, 0.7, 0.7], metallic: 0.0, roughness: 0.65}, {
      density: 1000,
      spec: "unspecified",
      friction: 0.5,
      conductive: null
    }),
    material("painted", "Painted steel", {baseColor: [0.24, 0.34, 0.43], metallic: 0.0, roughness: 0.48}, {
      density: 7850,
      spec: "painted steel",
      friction: 0.5,
      conductive: true
    }),
    material("machined-steel", "Machined steel", {baseColor: [0.77, 0.78, 0.79], metallic: 1.0, roughness: 0.34}, {
      density: 7850,
      spec: "steel",
      friction: 0.6,
      conductive: true
    }),
    material("steel-c45", "C45 steel", {baseColor: [0.77, 0.78, 0.79], metallic: 1.0, roughness: 0.34}, {
      density: 7850,
      spec: "steel C45",
      friction: 0.6,
      conductive: true
    }),
    material("steel-8", "Class 8 steel", {baseColor: [0.77, 0.78, 0.79], metallic: 1.0, roughness: 0.34}, {
      density: 7850,
      spec: "steel 8",
      friction: 0.6,
      conductive: true
    }),
    material("steel-8-8", "Class 8.8 steel", {baseColor: [0.77, 0.78, 0.79], metallic: 1.0, roughness: 0.34}, {
      density: 7850,
      spec: "steel 8.8",
      friction: 0.6,
      conductive: true
    }),
    material("steel-10-9", "Class 10.9 steel", {baseColor: [0.77, 0.78, 0.79], metallic: 1.0, roughness: 0.34}, {
      density: 7850,
      spec: "steel 10.9",
      friction: 0.6,
      conductive: true
    }),
    material("stainless-a2-70", "A2-70 stainless steel",
      {baseColor: [0.79, 0.79, 0.78], metallic: 1.0, roughness: 0.32}, {
        density: 7900,
        spec: "stainless A2-70",
        friction: 0.6,
        conductive: true
      }),
    material("steel-12-9", "Class 12.9 steel", {baseColor: [0.18, 0.19, 0.20], metallic: 0.55, roughness: 0.52}, {
      density: 7850,
      spec: "steel 12.9",
      friction: 0.6,
      conductive: true
    }),
    material("black-oxide", "Black oxide steel", {baseColor: [0.18, 0.19, 0.20], metallic: 0.55, roughness: 0.52}, {
      density: 7850,
      spec: "steel 12.9",
      friction: 0.6,
      conductive: true
    }),
    material("bearing-steel", "Bearing steel", {baseColor: [0.79, 0.80, 0.81], metallic: 1.0, roughness: 0.30}, {
      density: 7810,
      spec: "bearing steel",
      friction: 0.6,
      conductive: true
    }),
    aluminium6061(),
    material("rubber", "Rubber", {baseColor: [0.10, 0.10, 0.11], metallic: 0.0, roughness: 0.90}, {
      density: 1100,
      spec: "rubber",
      friction: 1.0,
      conductive: false
    }),
    material("nitrile-rubber", "Nitrile rubber", {baseColor: [0.10, 0.10, 0.11], metallic: 0.0, roughness: 0.90}, {
      density: 1100,
      spec: "nitrile rubber NBR",
      friction: 1.0,
      conductive: false
    }),
    // Nominal planning density; print-lot properties must be supplied for production validation.
    material("pa12-nylon", "PA12 nylon (nominal)", {baseColor: [0.68, 0.69, 0.71], metallic: 0.0, roughness: 0.85}, {
      density: 1000,
      spec: "PA12 nylon",
      friction: 0.35,
      conductive: false
    }),
    material("plastic", "Engineering plastic", {baseColor: [0.28, 0.30, 0.32], metallic: 0.0, roughness: 0.55}, {
      density: 1200,
      spec: "plastic",
      friction: 0.35,
      conductive: false
    }),
    // Moulded operator controls (buttons, knobs, caps): the colour a panel shows. Nominal ABS density.
    material("abs-black", "ABS, black", {baseColor: [0.07, 0.07, 0.08], metallic: 0.0, roughness: 0.45}, {
      density: 1050,
      spec: "ABS black",
      friction: 0.35,
      conductive: false
    }),
    material("abs-white", "ABS, white", {baseColor: [0.86, 0.86, 0.84], metallic: 0.0, roughness: 0.40}, {
      density: 1050,
      spec: "ABS white",
      friction: 0.35,
      conductive: false
    }),
    material("abs-red", "ABS, signal red", {baseColor: [0.78, 0.07, 0.06], metallic: 0.0, roughness: 0.32}, {
      density: 1050,
      spec: "ABS red",
      friction: 0.35,
      conductive: false
    }),
    material("abs-green", "ABS, signal green", {baseColor: [0.07, 0.52, 0.20], metallic: 0.0, roughness: 0.35}, {
      density: 1050,
      spec: "ABS green",
      friction: 0.35,
      conductive: false
    }),
    material("abs-yellow", "ABS, signal yellow", {baseColor: [0.95, 0.74, 0.06], metallic: 0.0, roughness: 0.35}, {
      density: 1050,
      spec: "ABS yellow",
      friction: 0.35,
      conductive: false
    }),
    material("abs-blue", "ABS, signal blue", {baseColor: [0.10, 0.28, 0.68], metallic: 0.0, roughness: 0.35}, {
      density: 1050,
      spec: "ABS blue",
      friction: 0.35,
      conductive: false
    }),
    material("abs-grey", "ABS, mid grey", {baseColor: [0.38, 0.39, 0.41], metallic: 0.0, roughness: 0.45}, {
      density: 1050,
      spec: "ABS grey",
      friction: 0.35,
      conductive: false
    }),
    material("pcb-blue", "FR-4 circuit board, blue", {baseColor: [0.06, 0.22, 0.56], metallic: 0.0, roughness: 0.42}, {
      density: 1850,
      spec: "FR4 PCB blue",
      friction: 0.35,
      conductive: false
    }),
    material("polyimide", "Polyimide film (flex circuit)", {
      baseColor: [0.80, 0.46, 0.08],
      metallic: 0.0,
      roughness: 0.35
    }, {
      density: 1420,
      spec: "polyimide film",
      friction: 0.35,
      conductive: false
    }),
    material("fr4-pcb", "FR-4 circuit board, green", {baseColor: [0.04, 0.33, 0.17], metallic: 0.0, roughness: 0.42}, {
      density: 1850,
      spec: "FR4 PCB",
      friction: 0.35,
      conductive: false
    }),
    // Housings of purchased electrical devices (DIN-rail modules, drives, controller cabinets): what is seen and what
    // the BOM names. Their mass comes from an assumed effective density, not this density (machinekit EffectiveDensities).
    material("device-housing", "Device housing, light grey", {
      baseColor: [0.80, 0.80, 0.78],
      metallic: 0.0,
      roughness: 0.55
    }, {
      density: 1200,
      spec: "device housing",
      friction: 0.35,
      conductive: false
    }),
    material("device-housing-dark", "Device housing, dark grey", {
      baseColor: [0.20, 0.21, 0.22],
      metallic: 0.0,
      roughness: 0.50
    }, {
      density: 1200,
      spec: "device housing dark",
      friction: 0.35,
      conductive: false
    }),
    polycarbonate(),
    material("polyurethane", "Polyurethane", {baseColor: [0.26, 0.34, 0.37], metallic: 0.0, roughness: 0.65}, {
      density: 1200,
      spec: "polyurethane PU",
      friction: 0.8,
      conductive: false
    }),
    routerMaterial("plywood-birch",
      "Birch plywood",
      680,
      0.12,
      0.08,
      0.15,
      0.25),
    // Assumed layout density; lot-specific permeability is supplied by the spoilboard recipe.
    routerMaterial("mdf", "MDF (nominal)", 750, 0.10, 0.08, 0.15, 0.25),
    routerMaterial("acrylic",
      "PMMA acrylic (assumed)",
      1180,
      0.30,
      0.05,
      0.10,
      0.18),
    toolingEPS(),
    toolingBoard(),
    mineralCast(),
    assumedReplication(),
    material("carbide", "Cemented carbide", {baseColor: [0.70, 0.71, 0.72], metallic: 1.0, roughness: 0.35}, {
      density: 14500,
      spec: "carbide",
      friction: 0.5,
      conductive: true
    }),
    material("cast-iron", "Cast iron", {baseColor: [0.58, 0.59, 0.60], metallic: 1.0, roughness: 0.55}, {
      density: 7200,
      spec: "cast iron",
      friction: 0.4,
      conductive: true
    }),
    material("bronze", "Bronze", {baseColor: [0.80, 0.60, 0.38], metallic: 1.0, roughness: 0.38}, {
      density: 8800,
      spec: "bronze",
      friction: 0.35,
      conductive: true
    }),
    material("brass", "Brass", {baseColor: [0.92, 0.82, 0.55], metallic: 1.0, roughness: 0.34}, {
      density: 8500,
      spec: "brass",
      friction: 0.35,
      conductive: true
    }),
    material("copper", "Copper", {baseColor: [0.88, 0.56, 0.38], metallic: 1.0, roughness: 0.32}, {
      density: 8960,
      spec: "copper",
      friction: 0.35,
      conductive: true
    }),
    material("spring-steel", "Spring steel", {baseColor: [0.72, 0.73, 0.75], metallic: 1.0, roughness: 0.38}, {
      density: 7850,
      spec: "spring steel",
      friction: 0.6,
      conductive: true
    }),
    // Insulators that keep a live part off a machine's frame (a hot wire's comb): densities are typical, assumed.
    material("phenolic", "Phenolic laminate", {baseColor: [0.45, 0.30, 0.18], metallic: 0.0, roughness: 0.6}, {
      density: 1350,
      spec: "phenolic laminate",
      friction: 0.35,
      conductive: false
    }),
    material("ptfe", "PTFE", {baseColor: [0.93, 0.93, 0.91], metallic: 0.0, roughness: 0.5}, {
      density: 2200,
      spec: "PTFE",
      friction: 0.1,
      conductive: false
    }),
    // Foams a hot wire cuts: nominal densities of common grades, assumed; their melt properties come with the kerf model.
    material("eps", "Expanded polystyrene (EPS)", {baseColor: [0.95, 0.95, 0.93], metallic: 0.0, roughness: 0.95}, {
      density: 20,
      spec: "EPS",
      friction: 0.35,
      conductive: false
    }),
    material("xps", "Extruded polystyrene (XPS)", {baseColor: [0.55, 0.75, 0.92], metallic: 0.0, roughness: 0.85}, {
      density: 35,
      spec: "XPS",
      friction: 0.35,
      conductive: false
    }),
    sheetSteel(),
    sheetAluminium(),
    enclosureMaterial("compact-laminate",
      "Compact laminate",
      1400,
      false),
    enclosureMaterial("grp",
      "Glass reinforced plastic",
      1800,
      false),
    enclosureMaterial("pp",
      "Polypropylene",
      900,
      false),
    enclosureMaterial("hdpe",
      "HDPE",
      950,
      false),
    enclosureMaterial("uhmw-pe",
      "UHMW polyethylene",
      930,
      false),
    enclosureMaterial("fr-acm",
      "FR aluminium composite panel",
      1800,
      true),
    enclosureMaterial("al-honeycomb",
      "Aluminium honeycomb panel",
      200,
      true),
    enclosureMaterial("insulated-sandwich",
      "Insulated sandwich panel",
      100,
      false),
    enclosureMaterial("stainless-sheet",
      "Stainless sheet",
      7900,
      true),
    enclosureMaterial("panel-adhesive",
      "Panel adhesive",
      1200,
      false),
    aluminiumAlloy("aluminium-6063", "Aluminium 6063", 2700),
    aluminiumAlloy("aluminium-7075", "Aluminium 7075", 2810),
    aluminiumAlloy("aluminium-a356", "Cast aluminium A356", 2680),
    steelGrade("steel-1018", "Steel 1018", 7870),
    steelGrade("steel-a36", "Steel A36", 7850),
    steelGrade("steel-s355", "Steel S355", 7850),
    steelGrade("steel-4130", "Steel 4130", 7850),
    steelGrade("steel-4140", "Steel 4140", 7850),
    steelGrade("stainless-304", "Stainless steel 304", 8000),
    steelGrade("stainless-316", "Stainless steel 316", 8000),
    material("titanium-6al4v", "Titanium 6Al-4V", {baseColor: [0.76, 0.74, 0.71], metallic: 1.0, roughness: 0.40}, {
      density: 4430,
      spec: "titanium 6Al-4V",
      friction: 0.4,
      conductive: true
    }),
    material("carbon-fiber", "Carbon fibre laminate", {
      baseColor: [0.09, 0.09, 0.10],
      metallic: 0.0,
      roughness: 0.38
    }, {
      density: 1600,
      spec: "carbon fibre laminate",
      friction: 0.35,
      conductive: true
    }),
    polymer("delrin-pom", "Delrin (POM)", 1410, [0.92, 0.92, 0.90]),
    polymer("pla", "PLA", 1240, [0.82, 0.83, 0.84]),
    polymer("petg", "PETG", 1270, [0.74, 0.79, 0.82])
  ];

  static function aluminiumAlloy(id:String, name:String, density:Float):MaterialDef
    return material(id, name, {baseColor: [0.88, 0.89, 0.90], metallic: 1.0, roughness: 0.38}, {
      density: density,
      spec: name.toLowerCase(),
      friction: 0.6,
      conductive: true
    });

  static function steelGrade(id:String, name:String, density:Float):MaterialDef
    return material(id, name, {baseColor: [0.77, 0.78, 0.79], metallic: 1.0, roughness: 0.34}, {
      density: density,
      spec: name.toLowerCase(),
      friction: 0.6,
      conductive: true
    });

  static function polymer(id:String, name:String, density:Float, baseColor:Array<Float>):MaterialDef
    return material(id, name, {baseColor: baseColor, metallic: 0.0, roughness: 0.55}, {
      density: density,
      spec: name,
      friction: 0.35,
      conductive: false
    });

  static function routerMaterial(id:String,
      name:String,
      density:Float,
      energy:Float,
      low:Float,
      nominal:Float,
      high:Float):MaterialDef {
    final spec = if (id == "mdf") "MDF" else if (id == "plywood-birch") "birch plywood" else "PMMA acrylic";
    final friction = id == "acrylic" ? 0.35 : 0.45;
    return {
      id: id,
      name: name,
      visual: {baseColor: [0.70, 0.55, 0.34], metallic: 0, roughness: 0.72},
      physical: {density: density, spec: spec, friction: friction, conductive: false},
      routerCutting: {
        assumed: true,
        specificEnergyJPerMm3: energy,
        chipLoads: [
          {minDiameterMm: 3, maxDiameterMm: 6, minChipMm: low, nominalChipMm: nominal, maxChipMm: high},
          {
            minDiameterMm: 6.000001,
            maxDiameterMm: 12,
            minChipMm: low * 1.5,
            nominalChipMm: nominal * 1.5,
            maxChipMm: high * 1.5
          }
        ]
      }
    };
  }

  /** Clear viewing sheet; visual opacity does not change physical material properties. */
  static function polycarbonate():MaterialDef return {
    id: "polycarbonate",
    name: "Polycarbonate",
    visual: {baseColor: [0.58, 0.74, 0.79], metallic: 0, roughness: 0.2, alpha: 0.18},
    physical: {density: 1200, spec: "polycarbonate", friction: 0.35, conductive: false}
  };

  /** Its cutting force is assumed at the high end of published 600-800 N/mm² values for 6061-T6. */
  static function aluminium6061():MaterialDef return {
    id: "aluminium",
    name: "Anodized aluminium 6061",
    visual: {baseColor: [0.86, 0.87, 0.88], metallic: 1.0, roughness: 0.42},
    physical: {density: 2700, spec: "aluminium 6061", friction: 0.6, conductive: true},
    machining: {specificCuttingForce: 800}
  };

  /** Planning densities only. IDs imply no chemical, fire or impact qualification. */
  static function enclosureMaterial(id:String, name:String, density:Float, conductive:Bool):MaterialDef return {
    id: id,
    name: name + " (assumed)",
    visual: {baseColor: [0.65, 0.68, 0.70], metallic: 0, roughness: 0.6},
    physical: {density: density, spec: name, friction: 0.5, conductive: conductive, propertiesAssumed: true}
  };

  /** Display/BOM assumptions only; supplier lot data belongs in tooling stock records. */
  static function toolingEPS():MaterialDef return {
    id: "tooling-eps",
    name: "EPS tooling (nominal)",
    visual: {baseColor: [0.93, 0.94, 0.95], metallic: 0, roughness: 0.95},
    physical: {density: 20, spec: "EPS tooling", friction: 0.5, conductive: false, propertiesAssumed: true}
  };
  static function toolingBoard():MaterialDef return {
    id: "tooling-coated-board",
    name: "Coated particleboard (nominal)",
    visual: {baseColor: [0.85, 0.83, 0.73], metallic: 0, roughness: 0.65},
    physical: {density: 650, spec: "coated particleboard", friction: 0.5, conductive: false, propertiesAssumed: true}
  };

  /** Sensitivity input only, not a selected product or qualified creep limit. */
  static function assumedReplication():MaterialDef return {
    id: "replication-compound-assumed",
    name: "Replication compound (assumed)",
    visual: {baseColor: [0.45, 0.47, 0.39], metallic: 0.0, roughness: 0.9},
    physical: {
      density: 1800,
      spec: "replication compound (assumed)",
      friction: 0.5,
      conductive: false,
      youngsModulusPa: 4e9,
      propertiesAssumed: true
    }
  };

  /** Assumed epoxy-granite bulk inputs, for checks that explicitly consume them.
      eta=0.02 uses an assumed cast-iron reference eta=0.0025 (8x); not a modal result. */
  static function mineralCast():MaterialDef return {
    id: "mineral-cast",
    name: "Mineral cast",
    visual: {baseColor: [0.16, 0.17, 0.18], metallic: 0.0, roughness: 0.95},
    physical: {
      density: 2400,
      spec: "mineral cast",
      friction: 0.5,
      conductive: false,
      youngsModulusPa: 35e9,
      dampingLossFactor: 0.02,
      thermalExpansionPerK: 14e-6,
      thermalConductivityWPerMK: 2,
      propertiesAssumed: true
    }
  };

  /** Plan material A. Mechanical values and development defaults are assumed, not lot certificates. */
  static function sheetSteel():MaterialDef return {
    id: "mild-steel",
    name: "Mild steel sheet",
    visual: {baseColor: [0.77, 0.78, 0.79], metallic: 1.0, roughness: 0.34},
    physical: {density: 7850, spec: "mild steel sheet", friction: 0.6, conductive: true},
    mechanical: {uts: 400, yield: 250, youngs: 205000},
    sheet: {
      kFactorTable: [{ratio: 0, k: 0.30}, {ratio: 1, k: 0.38}, {ratio: 3, k: 0.45}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 0.5,
      grain: true
    }
  };

  /** Plan material B. Mechanical values and development defaults are assumed, not lot certificates. */
  static function sheetAluminium():MaterialDef return {
    id: "aluminium-5052-h32",
    name: "5052-H32 aluminium sheet",
    visual: {baseColor: [0.88, 0.89, 0.90], metallic: 1.0, roughness: 0.38},
    physical: {density: 2680, spec: "aluminium 5052-H32 sheet", friction: 0.6, conductive: true},
    mechanical: {uts: 228, yield: 193, youngs: 70000},
    sheet: {
      kFactorTable: [{ratio: 0, k: 0.33}, {ratio: 1, k: 0.40}, {ratio: 3, k: 0.45}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 1,
      grain: true
    }
  };

  public static function sheetMaterials():Array<MaterialDef> {
    return [for (item in all()) if (item.sheet != null) item];
  }

  public static function get(id:String):Null<MaterialDef> {
    for (item in all()) {
      if (item.id == id) return item;
    }
    return null;
  }

  public static function require(id:String):MaterialDef {
    final result = get(id);
    if (result == null) throw 'Unknown material "$id"';
    return result;
  }

  /**
   * The built-in material an authored name refers to: its ID, a common alias or trade name, its specification or its
   * display name. Case, spaces, dots and underscores do not matter, and "aluminum" is read as "aluminium".
   */
  public static function resolve(query:String):Null<MaterialDef> {
    final key = lookupKey(query);
    if (key == "") return null;
    final id = canonicalId(key);
    final items = all();
    for (item in items) {
      if (item.id == id) return item;
    }
    for (item in items) {
      if (lookupKey(item.physical.spec) == key || lookupKey(item.name) == key) return item;
    }
    return null;
  }

  /** Density in kg/m3 of the material `query` resolves to, or `fallback` when it is missing or unknown. */
  public static function densityKgPerM3(query:Null<String>, fallback:Float = 1000.0):Float {
    final item = query == null ? null : resolve(query);
    return item == null ? fallback : item.physical.density;
  }

  static function lookupKey(text:String):String return text.trim().toLowerCase().replace(" ", "-").replace("_", "-")
    .replace(".", "-").replace("aluminum", "aluminium");

  /** The library ID behind an alias, or the key itself. */
  static function canonicalId(key:String):String return switch key {
    case "aluminium-6061", "aluminium-6061-t6", "6061", "6061-t6": "aluminium";
    case "aluminium-6063-t5", "aluminium-6063-t6", "6063", "6063-t5", "6063-t6": "aluminium-6063";
    case "aluminium-7075-t6", "7075", "7075-t6": "aluminium-7075";
    case "cast-aluminium-a356", "a356": "aluminium-a356";
    case "1018", "aisi-1018": "steel-1018";
    case "a36", "astm-a36": "steel-a36";
    case "s355", "s355jr", "s355j2": "steel-s355";
    case "4130", "aisi-4130": "steel-4130";
    case "4140", "aisi-4140", "42crmo4", "steel-42crmo4": "steel-4140";
    case "52100", "steel-52100": "bearing-steel";
    case "steel-mild", "steel-sheet", "steel-galvanized": "mild-steel";
    case "304", "aisi-304", "steel-304", "stainless", "stainless-steel": "stainless-304";
    case "316", "316l", "aisi-316", "steel-316", "stainless-316l": "stainless-316";
    case "gg25", "cast-iron-gg25": "cast-iron";
    case "c360", "brass-c360": "brass";
    case "c110", "copper-c110": "copper";
    case "titanium", "ti-6al-4v", "ti6al4v", "titanium-grade-5": "titanium-6al4v";
    case "delrin", "pom", "acetal": "delrin-pom";
    case "carbon-fibre", "cfrp": "carbon-fiber";
    case "epoxy-granite": "mineral-cast";
    case "abs", "abs-esd-black": "abs-black";
    case "eps-foam", "eps-foam-20": "eps";
    case "polycarbonate-clear": "polycarbonate";
    case "nbr", "nbr-rubber": "nitrile-rubber";
    case "nylon", "pa12": "pa12-nylon";
    default: key;
  };

  /** A project's own material, or else a built-in one, by exact ID. */
  public static function requireIn(id:String, custom:Null<Array<MaterialDef>>):MaterialDef {
    if (custom != null) {
      for (item in custom) {
        if (item.id == id) return item;
      }
    }
    return require(id);
  }

  /** Dry static friction coefficient against steel, defaulting to 0.5 when unset on legacy custom materials. */
  public static function frictionOf(item:MaterialDef):Float {
    final value = item.physical.friction;
    return value ?? 0.5;
  }

  /** Whether the material is declared electrically insulating; unspecified materials count as conducting. */
  public static function isInsulator(item:MaterialDef):Bool return item.physical.conductive == false;

  public static function specs():Array<String> {
    final result:Array<String> = [];
    for (item in all()) {
      if (!result.contains(item.physical.spec)) result.push(item.physical.spec);
    }
    return result;
  }

  public static function validateCustom(items:Array<MaterialDef>):Void {
    if (items == null || items.length > 1000) throw "Invalid custom material library";
    final seen = Map<String, Bool>();
    for (item in items) {
      if (item == null || item.id == null || item.id.trim() == "" || get(item.id) != null
        || seen.exists(item.id) || item.name == null || item.name.trim() == "" || item.visual == null
        || item.visual.baseColor == null || item.visual.baseColor.length != 3 || item.physical == null
        || !Math.isFinite(item.physical.density) || item.physical.density <= 0 || item.physical.spec == null
        || item.physical.spec.trim() == "" || !Math.isFinite(item.visual.metallic)
        || item.visual.metallic < 0 || item.visual.metallic > 1 || !Math.isFinite(item.visual.roughness)
        || item.visual.roughness < 0 || item.visual.roughness > 1) {
        throw "Invalid custom material";
      }
      for (channel in item.visual.baseColor) {
        if (!Math.isFinite(channel)
          || channel < 0 || channel > 1) {
          throw "Invalid custom material color";
        }
      }
      final emissive = item.visual.emissive;
      if (emissive != null) {
        if (emissive.length != 3) throw "Invalid custom material emissive color";
        for (channel in emissive) {
          if (!Math.isFinite(channel)
            || channel < 0 || channel > 1) {
            throw "Invalid custom material emissive color";
          }
        }
      }
      final alpha = item.visual.alpha;
      if (alpha != null && (!Math.isFinite(alpha) || alpha < 0 || alpha > 1)) throw "Invalid custom material alpha";
      final friction = item.physical.friction;
      if (friction != null && (!Math.isFinite(friction) || !(friction > 0) || friction > 10))
        throw "Invalid custom material friction";
      validateSheetProperties(item);
      validateMachiningProperties(item);
      seen.set(item.id, true);
    }
  }

  /** Validate optional cutting data without assigning defaults. */
  public static function validateMachiningProperties(item:MaterialDef):Void {
    final machining = item.machining;
    if (machining != null && (!Math.isFinite(machining.specificCuttingForce) || machining.specificCuttingForce <= 0))
      throw "Invalid material machining properties";
  }

  /** Validate optional structural and development data without assigning defaults. */
  public static function validateSheetProperties(item:MaterialDef):Void {
    final mechanical = item.mechanical;
    if (mechanical != null) {
      materialkit.sheetmetal.SheetMechanical(mechanical.uts, mechanical.yield, mechanical.youngs);
    }
    final sheet = item.sheet;
    if (sheet == null) return;
    if (!Math.isFinite(sheet.defaultRadiusRatio) || !Math.isFinite(sheet.minRadiusRatio)
      || sheet.minRadiusRatio < 0 || sheet.defaultRadiusRatio < sheet.minRadiusRatio) {
      throw materialkit.sheetmetal.SheetDiagnosis("sheet.invalid-material-radius",
        "Radius ratios must be finite and nonnegative, with default no smaller than minimum");
    }
    if (sheet.kFactorTable == null)
      throw materialkit.sheetmetal.SheetDiagnosis("sheet.invalid-k-table", "A sheet needs a K-factor table");
    materialkit.sheetmetal.KFactorTable([for (row in sheet.kFactorTable) row.ratio],
      [for (row in sheet.kFactorTable) row.k]);
  }

  public static function fromSpec(spec:Null<String>):String {
    if (spec == null) return "painted";
    for (item in all()) {
      if (item.physical.spec == spec) return item.id;
    }
    throw 'Unknown material specification "$spec"';
  }
}
