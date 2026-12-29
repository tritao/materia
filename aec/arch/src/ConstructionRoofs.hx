package materia.arch;

import materia.arch.ConstructionContext.MaterialLinks;
import materia.arch.FramingExtension.FramingDefaults;
import materia.bim.core.Assembly;
import materia.bim.core.Layer;

/** Roof specifications with trim, drainage, openings and purlins. */
internal class ConstructionRoofs {
  public static function buildRoofSpec(r:materia.arch.BuildingRoofInput.RoofInput, assemblies:Map<String, Assembly>,
      links:MaterialLinks, wallIds:Map<String, String>,
      ?framing:FramingExtension):Result<materia.bim.core.Roof.RoofSpec, String> {
    final key = try Plan.identity(r.header);
    final gables:Array<materia.bim.core.RoofEnd.GableSpec> = [];
    for (g in r.gable) gables.push(materia.bim.core.RoofEnd.GableSpec(try Plan.identity(g.header), g.owner, g.face));
    final slopes:Array<materia.bim.core.RoofEnd.SlopeSpec> = [];
    for (s in r.slope) {
      slopes.push(materia.bim.core.RoofEnd.SlopeSpec(try Plan.identity(s.header), s.owner, s.face,
        s.pitch));
    }
    final eaves:Array<materia.bim.core.RoofEnd.EaveSpec> = [];
    for (e in r.eave) {
      final eaveId = try Plan.identity(e.header);
      eaves.push(materia.bim.core.RoofEnd.EaveSpec(eaveId, e.owner, e.face, try Plan.mm(e.overhang, eaveId)));
    }
    final cover = assemblies.get(r.cassetteCover ?? "");
    final assembly = assemblies.get(r.assembly ?? "");
    final thickness = assembly?.thickness?.toInt() ?? try Plan.mm(r.thickness, key, true);
    final trim = try buildRoofTrim(r, key, assemblies, links);
    function component(partId:String, name:String, value:String, t:Int):Layer
      return roofLayer(links, partId + "-" + name, name, t, value);
    final penetrations:Array<materia.bim.core.RoofPenetration> = [];
    for (p in r.penetration) {
      final penId = try Plan.identity(p.header);
      penetrations.push(materia.bim.core.RoofPenetration(penId, p.header.labels[0], p.kind, p.profile,
        try Plan.mm(p.x, penId), try Plan.mm(p.y, penId), try Plan.mm(p.width, penId, true),
        try Plan.mm(p.depth, penId, true), try Plan.mm(p.height, penId, true),
        component(penId, p.kind, p.bodyMaterial, try Plan.mm(p.thickness, penId, true)),
        component(penId, "Flashing", p.flashingMaterial, 2)));
    }
    final dormers:Array<materia.bim.core.Dormer> = [];
    for (d in r.dormer) {
      final dormerId = try Plan.identity(d.header);
      dormers.push(materia.bim.core.Dormer(dormerId, d.header.labels[0], try Plan.mm(d.x, dormerId),
        try Plan.mm(d.y, dormerId), try Plan.mm(d.width, dormerId, true), try Plan.mm(d.depth, dormerId, true),
        try Plan.mm(d.height, dormerId, true), d.form, d.pitch,
        component(dormerId, "Walls", d.wallMaterial, 120), component(dormerId, "Roof", d.roofMaterial, 120),
        component(dormerId, "Frame", d.frameMaterial, 60), component(dormerId, "Glass", d.glassMaterial, 24),
        d.junction, try Plan.mm(d.overhang, dormerId + ".overhang")));
    }
    final lights:Array<materia.bim.core.Skylight> = [];
    for (s in r.skylight) {
      final lightId = try Plan.identity(s.header);
      lights.push(materia.bim.core.Skylight(lightId, s.header.labels[0], try Plan.mm(s.x, lightId),
        try Plan.mm(s.y, lightId), try Plan.mm(s.width, lightId, true), try Plan.mm(s.depth, lightId, true),
        component(lightId, "Frame", s.frameMaterial, try Plan.mm(s.frameWidth, lightId, true)),
        component(lightId, "Glass", s.glassMaterial, 24)));
    }
    if (r.purlins.length > 1) return Err('Roof #$key needs one purlins block');
    var purlins:Null<materia.bim.core.PurlinSpec> = null;
    for (p in r.purlins) {
      function wall(reference:String):String return wallIds.get(reference) ?? reference;
      final girders:Array<materia.bim.core.PurlinSpec.RoofGirder> = [];
      for (g in p.girder) {
        final girderId = try Plan.identity(g.header);
        girders.push(materia.bim.core.PurlinSpec.RoofGirder(girderId, g.header.labels[0], g.profile,
          wall(g.line), wall(g.start), wall(g.end), try Plan.mm(g.startOverhang, girderId),
          try Plan.mm(g.endOverhang, girderId)));
      }
      final purlinId = try Plan.identity(p.header);
      purlins = materia.bim.core.PurlinSpec(purlinId, p.header.labels[0], p.profile, p.lines,
        p.walls.map(wall), girders,
        try Plan.mm(p.carrierSpacing, purlinId, true), try Plan.mm(p.carrierRise, purlinId));
    }
    return Ok(materia.bim.core.Roof.RoofSpec(key, r.header.labels[0], r.level, r.form, r.ridge, r.pitch,
      thickness, try Plan.mm(r.overhang, key), gables, slopes, eaves, assembly, r.cassettePattern,
      try Plan.mm(r.cassetteSpacing, key + ".cassetteSpacing", true), trim, lights, dormers, penetrations,
      cover, try Plan.mm(r.ventGap, key + ".ventGap"),
      cover == null || purlins != null ? 0 : FramingDefaults.eaveBearingClearance(framing), purlins:));
  }

  static function buildRoofTrim(r:materia.arch.BuildingRoofInput.RoofInput, key:String,
      assemblies:Map<String, Assembly>,
      links:MaterialLinks):Result<Null<materia.bim.core.RoofTrim.TrimSpec>, String> {
    final drop = try Plan.mm(r.fasciaDrop, key + ".fasciaDrop");
    final ft = try Plan.mm(r.fasciaThickness, key + ".fasciaThickness", true);
    final st = try Plan.mm(r.soffitThickness, key + ".soffitThickness", true);
    if (drop < 0) return Err("Fascia drop cannot be negative");
    if (!r.parapet && !r.fascia && r.soffit == "none" && r.gutter == "none" && r.rimAssembly == null)
      return Ok(null);
    final rim = assemblies.get(r.rimAssembly ?? "");
    if (rim != null && rim.wallContribution != "")
      return Err('Choose a layered assembly for the rim of roof #$key');
    function board(label:String, t:Int, value:String):Layer
      return roofLayer(links, key + "-" + label.toLowerCase(), label, t, value);
    if (r.gutter == "scupper" && r.scupperEdge == "") return Err("Choose a scupper edge or auto");
    final drainage = r.gutter == "none" ? null : materia.bim.core.RoofDrainage(board("Gutter", 2, r.gutterMaterial),
      board("Downpipe", 2, r.downpipeMaterial), r.gutter == "half-round",
      try Plan.mm(r.gutterWidth, key + ".gutterWidth", true),
      try Plan.mm(r.gutterDepth, key + ".gutterDepth", true),
      r.downpipe, try Plan.mm(r.downpipeSize, key + ".downpipeSize", true),
      try Plan.mm(r.downpipeInset, key + ".downpipeInset"),
      r.gutter == "scupper" ? r.scupperEdge : "", try Plan.mm(r.downpipeGap, key + ".downpipeGap"));
    final parapet = !r.parapet ? null : materia.bim.core.Parapet(board("Parapet",
      try Plan.mm(r.parapetThickness, key + ".parapetThickness", true), r.parapetMaterial),
      try Plan.mm(r.parapetHeight, key + ".parapetHeight", true),
      r.parapetOpen.split(" ").filter(name -> name != ""));
    return Ok(materia.bim.core.RoofTrim.TrimSpec(r.fascia ? board("Fascia", ft, r.fasciaMaterial) : null, drop,
      r.soffit == "none" ? null : board("Soffit", st, r.soffitMaterial), r.soffit == "horizontal", drainage,
      parapet, rim?.layers ?? [], try Plan.mm(r.rimInset, key + ".rimInset")));
  }

  static function roofLayer(links:MaterialLinks, layerId:String, label:String, t:Int, value:String):Layer {
    final link = links.get(value);
    return link == null ? Layer(layerId, label, t) : Layer(layerId, link.definition.name, t,
      definition: link.definition, origin: link.ref.origin);
  }
}
