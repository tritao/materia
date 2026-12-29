import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblySubdefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution.WallComponent;
import materia.cabinetry.BaseCabinets.CabinetPart;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming.ResolvedWallFraming;

/** One generated piece. `component` is the generator's own ID and `host` scopes it. */
struct Piece {
  public final storey:String;
  public final host:String;
  public final component:String;
  /** Geometry key. Pieces share a definition only when every generated field in the key agrees. */
  public final part:String;
  /** Centred part frame inside the host wall frame, in millimetres. */
  public final local:AssemblyFrame;
  public function key():String return storey + "/" + host + "/" + component;
}

/** Read-only projection of generated AEC pieces onto ProjectKit's assembly definition. */
class PhysicalView {
  /** Length runs along local X and height along Z. Matches the positions in ArchitectureGeometry. */
  public static function hostFrame(wall:Wall, storey:Storey):AssemblyFrame return wall.vertical
    ? AssemblyFrames.fromRotationMatrix(wall.x, wall.bottom(), storey.elevation, [0, -1, 0, 1, 0, 0, 0, 0, 1])
    : AssemblyFrames.translation(wall.left(), wall.y, storey.elevation);

  /** The viewport's own arithmetic from ArchitectureGeometry, kept separate as the oracle. */
  public static function viewportCentre(w:Wall, l:Storey, item:WallComponent):Array<Float> {
    final along = item.along + item.width / 2;
    return [
      w.vertical ? w.x - item.offset : w.left() + along,
      w.vertical ? w.bottom() + along : w.y + item.offset,
      l.elevation + item.base + item.height / 2
    ];
  }

  static function centred(c:WallComponent, columns:Array<Array<Float>>):AssemblyFrame {
    final x = columns[0];
    final y = columns[1];
    final z = columns[2];
    return AssemblyFrames.fromRotationMatrix(c.along + c.width / 2, c.offset, c.base + c.height / 2,
      [x[0], y[0], z[0], x[1], y[1], z[1], x[2], y[2], z[2]]);
  }

  static function cross(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

  /**
   * Put a panel's cut length on X and its cut width on Y. The generator records extents and cut sizes only,
   * so the sign of each axis is this prototype's convention and carries no face or edge meaning.
   */
  public static function panelFrame(c:WallComponent, length:Float, width:Float, thickness:Float):AssemblyFrame {
    final extent = [c.width, c.depth, c.height];
    final axes:Array<Array<Float>> = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    final fits:Array<Array<Int>> = [];
    for (i in 0...3) {
      for (j in 0...3) {
        if (i != j) {
          final k = 3 - i - j;
          if (extent[i] == length && extent[j] == width && extent[k] == thickness) fits.push([i, j]);
        }
      }
    }
    if (fits.length != 1) throw Exception('${c.id} matches its cut size in ${fits.length} orientations');
    final x = axes[fits[0][0]];
    final y = axes[fits[0][1]];
    return centred(c, [x, y, cross(x, y)]);
  }

  public static function cabinet(part:CabinetPart, wall:Wall, storey:Storey):Piece return Piece(storey.id, wall.id,
    part.component.id, 'panel/${part.material}/${part.length}x${part.width}x${part.thickness}',
    panelFrame(part.component, part.length, part.width, part.thickness));

  /** Null when the pose needs one of the role-specific rules in materia.framing.geometry.MachinedProfile.placementFor. */
  public static function channel(entry:MemberSchedule, wall:Wall, storey:Storey):Null<Piece> {
    final m = entry.member;
    final c = m.component;
    final section = c.section;
    if (section == null || m.strap != null || m.sheetPiece != null || m.braceRise != 0 || m.trackSlope != 0
      || m.lattice || m.role == "opening-header" || m.role == "block-clip") {
      return null;
    }
    // Same axes as MachinedProfile.placement: across the web, along the member, up the flange.
    final sign = section.flipped ? -1.0 : 1.0;
    final station = section.horizontal ? [1.0, 0.0, 0.0] : [0.0, 0.0, 1.0];
    final normal = section.horizontal ? [0.0, 0.0, sign] : [sign, 0.0, 0.0];
    final operations = [for (op in entry.operations)
      '${op.kind}/${op.station}/${op.length}/${op.diameter}/${op.step}/${op.lead}/${op.reversed}/${op.bore?.key()}'];
    operations.sort((a, b) -> std.Comparison.compare(a, b));
    // Bores use the host axes, so a flipped piece with bores stays a separate part. Rake cuts do as well.
    final handed = m.headSlope != 0 || entry.operations.exists(op -> op.bore != null) ? '/${section.flipped}' : "";
    final flange = section.horizontal ? c.height : c.width;
    return Piece(storey.id, wall.id, c.id,
      'channel/${m.profile}/${c.depth}x${flange}x${section.lip}x${section.thickness}/${m.length}/${m.headSlope}$handed|'
      + operations.join(";"), centred(c, [cross(station, normal), station, normal]));
  }

  /** The pin has an axis and no recorded spin. AssemblyFrames.alongY picks one. */
  public static function rivet(pin:Rivet, wall:Wall, storey:Storey):Piece return Piece(storey.id, wall.id,
    pin.id.substr(wall.id.length + 1), pin.key(), AssemblyFrames.alongY(pin.x, pin.y, pin.z, pin.dx, pin.dy, pin.dz));

  /** Steel members and rivets of one wall, plus the members without a plain pose. */
  public static function framing(run:ResolvedWallFraming, unresolved:Array<String>):Array<Piece> {
    final out:Array<Piece> = [];
    for (entry in run.schedule) {
      final piece = channel(entry, run.wall, run.storey);
      if (piece == null) unresolved.push(entry.member.role);
      else out.push(piece);
    }
    for (pin in run.rivets) out.push(rivet(pin, run.wall, run.storey));
    return out;
  }

  /** ProjectKit IDs are single path segments. The bar is reserved by BIMKit, so this is reversible. */
  public static function segment(id:String):String return id.replace("/", "|");

  public static function distinct(pieces:Array<Piece>):Array<String> {
    final out:Array<String> = [];
    final seen:Map<String, Bool> = [];
    for (p in pieces) {
      if (!seen.exists(p.part)) {
        seen.set(p.part, true);
        out.push(p.part);
      }
    }
    return out;
  }

  static function definitions(pieces:Array<Piece>):Array<AssemblyComponentDefinition>
    return [for (part in distinct(pieces)) {id: segment(part), connectors: []}];

  static function members(pieces:Array<Piece>, name:(Piece) -> String):Array<AssemblyComponentOccurrence>
    return [for (p in pieces) {id: segment(name(p)), definition: segment(p.part), initialPose: p.local}];

  static function root(id:String, occurrences:Array<AssemblyComponentOccurrence>,
      assemblies:Array<AssemblySubdefinition>):AssemblyDefinition return {
        schemaVersion: AssemblyDefinitionCodec.VERSION, id: id, lengthUnit: "mm", definitions: [],
        occurrences: occurrences, joints: [], assemblies: assemblies
      };

  /** One subassembly per host wall. */
  public static function walls(id:String,
      hosts:Array<{wall:Wall, storey:Storey, pieces:Array<Piece>}>):AssemblyDefinition
    return root(id, [for (h in hosts) {
      id: segment(h.storey.id + "/" + h.wall.id), definition: "wall:" + h.wall.id, assembly: "wall:" + h.wall.id,
      initialPose: hostFrame(h.wall, h.storey)
    }], [for (h in hosts) {
      id: "wall:" + h.wall.id, definitions: definitions(h.pieces), occurrences: members(h.pieces, p -> p.component),
      joints: []
    }]);

  /**
   * One reused cabinet subassembly below its wall. The cabinet has no record of its own. Its identity is the
   * generated ID prefix and its origin is recovered from the "left" slot, both checked by the caller.
   */
  public static function cabinetRun(id:String, wall:Wall, storey:Storey, pieces:Array<Piece>,
      origin:(String) -> Float):AssemblyDefinition {
    final cabinets:Array<String> = [];
    for (p in pieces) {
      final cabinet = p.component.substr(0, p.component.lastIndexOf("/"));
      if (!cabinets.contains(cabinet)) cabinets.push(cabinet);
    }
    function own(cabinet:String):Array<Piece> return [for (p in pieces) if (p.component.startsWith(cabinet + "/"))
      p.with(component: p.component.substr(cabinet.length + 1),
      local: AssemblyFrames.translated(p.local, -origin(cabinet), 0, 0))];
    final first = own(cabinets[0]);
    for (cabinet in cabinets) {
      final other = own(cabinet);
      for (i in 0...first.length) {
        if (other[i].component != first[i].component || other[i].part != first[i].part
          || !near(other[i].local, first[i].local)) {
          throw Exception('$cabinet differs from ${cabinets[0]}');
        }
      }
    }
    return root(id, [{
      id: segment(storey.id + "/" + wall.id), definition: "run", assembly: "run", initialPose: hostFrame(wall, storey)
    }], [
      {
        id: "run", definitions: [], joints: [], occurrences: [for (cabinet in cabinets) {
          id: segment(cabinet), definition: "cabinet", assembly: "cabinet",
          initialPose: AssemblyFrames.translation(origin(cabinet), 0, 0)
        }]
      },
      {id: "cabinet", definitions: definitions(first), occurrences: members(first, p -> p.component), joints: []}
    ]);
  }

  public static function near(a:AssemblyFrame, b:AssemblyFrame):Bool {
    for (axis in [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]) {
      final p = AssemblyFrames.transformPoint(a, axis[0], axis[1], axis[2]);
      final q = AssemblyFrames.transformPoint(b, axis[0], axis[1], axis[2]);
      if (Math.abs(p.x - q.x) + Math.abs(p.y - q.y) + Math.abs(p.z - q.z) > 1e-6) return false;
    }
    return true;
  }
}
