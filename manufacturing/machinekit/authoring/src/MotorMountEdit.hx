package machinekit.authoring;

import machinekit.assembly.MachineAssembly;
import machinekit.assembly.MotorMountChecks;
import machinekit.assembly.MotorMountChecks.MotorBoltSeat;
import machinekit.assembly.MotorMountChecks.MotorScrewSeat;
import machinekit.assembly.MotorPlate;
import machinekit.standard.SocketHeadCapScrew;

/** Motor seat queries and fastener edits for one recipe revision. Caches live here, never on the revision. */
@:access(machinekit.authoring.RecipeDocument)
class MotorMountEdit {
  public final source:RecipeDocument;
  // Built on the first query and reused, since `source` never changes.
  var built:Null<MachineAssembly>;

  public function new(source:RecipeDocument) this.source = source;

  function machine():MachineAssembly {
    final assembly = built ?? RecipeAssembly.build(source, source.model).requireMachine();
    built = assembly;
    return assembly;
  }

  final seats = new Map<String, Result<Array<MotorScrewSeat>, String>>();

  /** The motor screw seats of occurrence `plate`, or why it has none. */
  public function screwSeats(plate:String):Result<Array<MotorScrewSeat>, String> {
    final known = seats.get(plate);
    if (known != null) return known;
    if (!isPlate(plate)) return Err("Screw placement supports motor plates only");
    final result:Result<Array<MotorScrewSeat>, String> = try MotorMountChecks.screwSeats(machine(), plate)
      catch (error:Exception) Err(error.message);
    seats.set(plate, result);
    return result;
  }

  /**
   * Seat one catalogue socket head cap screw head-first in a motor bolt hole. The result adds the screw, its fixed mate
   * and, where no compatible one exists, its recipe declaration and type. Existing source text is kept.
   */
  public function placeScrew(plate:String, connector:String, size:String,
      length:Float):Result<RecipeDocument, String> {
    final available = try screwSeats(plate);
    final seat = available.find(candidate -> candidate.connector == connector);
    if (seat == null) return Err('No screw seat "$connector" on #$plate');
    if (seat.occupant != null) return Err('Seat $connector already holds #${seat.occupant}');
    if (size != seat.size) return Err('Seat $connector takes ${seat.size} screws only');
    if (!seat.lengths.contains(length))
      return Err('Choose a ${seat.size} length of ${seat.lengths.join(", ")} mm');
    final insert = new HardwareInsert(source, plate);
    final alias = insert.recipe("screw", SocketHeadCapScrew.recipeType());
    final member = insert.screw(alias, size, length);
    insert.mate(plate, connector, member, "head");
    return insert.apply();
  }

  final boltSeatCache = new Map<String, Result<Array<MotorBoltSeat>, String>>();

  /** Whether `plate` sits on a drilled motor flange, so `boltSeats` applies rather than `screwSeats`. */
  public function throughBolted(plate:String):Bool
    return isPlate(plate) && MotorMountChecks.throughBolted(machine(), plate);

  /** The through bolt seats of occurrence `plate`, or why it has none. */
  public function boltSeats(plate:String):Result<Array<MotorBoltSeat>, String> {
    final known = boltSeatCache.get(plate);
    if (known != null) return known;
    if (!isPlate(plate)) return Err("Fastener placement supports motor plates only");
    final result:Result<Array<MotorBoltSeat>, String> = try MotorMountChecks.boltSeats(machine(), plate)
      catch (error:Exception) Err(error.message);
    boltSeatCache.set(plate, result);
    return result;
  }

  /**
   * Put one through bolt, its two washers and its nut in a drilled motor flange hole, with the derived size and length.
   * The result adds the four occurrences and fixed mates and any missing declarations. Existing source text is kept.
   */
  public function placeBoltStack(plate:String, connector:String):Result<RecipeDocument, String> {
    final available = try boltSeats(plate);
    final seat = available.find(candidate -> candidate.connector == connector);
    if (seat == null) return Err('No bolt seat "$connector" on #$plate');
    if (seat.occupant != null) return Err('Seat $connector already holds #${seat.occupant}');
    final hardware = seat.hardware;
    final insert = new HardwareInsert(source, plate);
    final washer = insert.recipe("washer", machinekit.standard.FlatWasher.recipeType());
    final screw = insert.recipe("screw", SocketHeadCapScrew.recipeType());
    final nut = insert.recipe("nut", machinekit.standard.HexNut.recipeType());
    final headWasher = insert.sized(washer, "Washer", "washer", hardware.size);
    insert.mate(plate, seat.connector, headWasher, "front");
    insert.mate(headWasher, "back", insert.screw(screw, hardware.size, hardware.length), "head");
    final nutWasher = insert.sized(washer, "Washer", "washer", hardware.size);
    insert.mate(plate, seat.nutConnector, nutWasher, "back");
    insert.mate(nutWasher, "front", insert.sized(nut, "Nut", "nut", hardware.size), "back");
    return insert.apply();
  }

  public function isPlate(id:String):Bool {
    final block = source.document.byId(id);
    return source.document.roots[0].kind == "assembly" && block != null && source.binding.isMember(block.kind)
      && source.binding.family(block.kind)?.recipe == MotorPlate.recipeType();
  }
}
