import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

typedef CabinetPanelPickup = {panel:String, present:Bool, fixtureReleased:Bool, vacuumReady:Bool};

/** Kinematic panel handling, with explicit process feedback and real CAD
 * cup/material checks. A seal/retention process input does not qualify vacuum
 * forces, payload or moment capacity. Recipe precedence belongs to the caller.
 */
class CabinetPanelTransfer {
  final captures:Map<String, Transform3> = [];
  final targets:Map<String, Transform3> = [];
  final fixtures:Map<String, Transform3> = [];
  public function new(final owner:CabinetToolExchange, final product:CabinetProduct, final poses:CabinetPoseInput) {
    if (poses == null) throw "Panel placement needs an explicit pose source";
  }
  function part(id:String):CabinetParts {
    if (id != "backplate" && id != "cover") throw "Lifter transfer requires a named product panel";
    return cast(product.member(id).component, CabinetParts);
  }
  function grasp(id:String):Transform3 {
    final panel = part(id);
    return Transform3.from(Vec3(0, 0, (panel.height + CabinetBackplateLayout.CONTACT_GAP_MM) * 0.001),
      Quat(1, 0, 0, 0));
  }
  static function raised(p:Transform3,
      z:Float):Transform3 return Transform3.from(p.translation().add(Vec3(0, 0, z)), p.rotation());
  public function approach(id:String):Void {
    final member = "work/" + id;
    final local = grasp(id);
    if (owner.carriesPanel(member) || (owner.cell.parent(member) != null && owner.cell.parent(member) != "fixture"))
      throw "Panel approach requires an uninstalled, uncarried kit/fixture member";
    final estimated = poses.pair(member, "work/enclosure", std.Int64.fromFloat(owner.cell.timeSeconds * 1e9));
    final target = estimated.part.pose.compose(local);
    final mate = id == "backplate" ? "backplate" : "cover";
    fixtures.set(id, estimated.fixture.pose);
    targets.set(id, raised(estimated.fixture.pose.compose(owner.metricConnector("work/enclosure", mate))
      .compose(owner.metricConnector(member, "mount").inverse()), CabinetBackplateLayout.CONTACT_GAP_MM * 0.001));
    owner.setLifterContact(member);
    owner.moveTool(raised(target, 0.06));
    owner.moveTool(raised(target, 0.001));
    owner.moveTool(target);
  }
  public function capture(id:String, input:CabinetPanelPickup):Void {
    final panel = part(id);
    final member = "work/" + id;
    if (!targets.exists(id) || !fixtures.exists(id)) throw "Panel capture requires its qualified approach observations";
    if (input == null || input.panel != member || !input.present || !input.vacuumReady)
      throw "Panel pickup needs its identified present part and seal feedback";
    final world = owner.worldPose(member);
    final inverse = world.inverse();
    final seen:Map<Int, Bool> = [];
    for (i in 0...4) {
      final cup = 'lifter/payload/cup$i';
      final contact = owner.worldPose(cup).compose(owner.metricConnector(cup, "contact"));
      final local = inverse.compose(contact);
      var site = -1;
      final sites = CabinetLifterTool.sites();
      for (j in 0...sites.length) {
        if (Math.abs(local.translation().x - sites[j].x * 0.001) < 0.00005
          && Math.abs(local.translation().y - sites[j].y * 0.001) < 0.00005) {
          site = j;
        }
      }
      if (site < 0 || seen.exists(site) || Math.abs(local.translation().z - panel.height * 0.001) > 0.00005
        || local.rotation().rotate(Vec3(0, 1, 0)).dot(Vec3(0, 0, -1)) < Math.cos(0.0001)) {
        throw "All four independent cup contacts must meet the panel plane and normal";
      }
      seen.set(site, true);
      final x = local.translation().x * 1000;
      final y = local.translation().y * 1000;
      final radius = 10.0;
      if (Math.abs(x) + radius > panel.width / 2 || Math.abs(y) + radius > panel.depth / 2)
        throw "Cup footprint extends outside actual panel material";
      for (bore in panel.bores) {
        if (Math.sqrt(Math.pow(x - bore.x, 2) + Math.pow(y - bore.y, 2))
          <= radius + bore.radius) {
          throw "Cup footprint overlaps an actual panel opening";
        }
      }
    }
    owner.capturePanel(member, grasp(id), input.fixtureReleased, input.vacuumReady);
    captures.set(id, owner.worldPose(member).inverse().compose(owner.activeToolFrame()));
    owner.planner.wait(0.25); // Reference seal/fixture-release process, not pressure physics.
  }
  public function placeCaptured(id:String):Void {
    final member = "work/" + id;
    final local = captures.get(id);
    if (local == null || !owner.carriesPanel(member)) throw "Panel transfer needs its actual captured transform";
    final parent = "work/enclosure";
    final mate = id == "backplate" ? "backplate" : "cover";
    final target = targets.get(id);
    final fixture = fixtures.get(id);
    if (target == null || fixture == null) throw "Panel placement lost its qualified fixture observation";
    final drop = target.compose(local);
    // Small initial/final separation edges keep a constant-attitude panel clear
    // near its intentional support interface. All edges use the same full-arm
    // CAD certifier; the broad transfer runs above the enclosure wall.
    final clearance = fixture.translation().z + product.enclosure.height * 0.001 + 0.02;
    if (owner.worldPose(member).translation().z < clearance) liftCaptured(id);
    final height = owner.worldPose(member).translation().z - target.translation().z;
    owner.moveTool(raised(drop, height));
    owner.moveTool(raised(drop, 0.005));
    owner.moveTool(drop);
    owner.seatPanel(member, parent, owner.metricConnector(member, "mount"), owner.metricConnector(parent, mate));
    captures.remove(id);
    targets.remove(id);
    fixtures.remove(id);
    owner.planner.wait(0.25);
    final release = owner.activeToolFrame();
    owner.moveTool(raised(release, 0.001));
    owner.moveTool(raised(release, 0.06));
    owner.setLifterContact(null);
  }
  public function liftCaptured(id:String):Void {
    final member = "work/" + id;
    final local = captures.get(id);
    if (local == null || !owner.carriesPanel(member)) throw "Lift requires the actual captured panel";
    final start = owner.worldPose(member).compose(local);
    final fixture = fixtures.get(id);
    if (fixture == null) throw "Panel lift lost its qualified fixture observation";
    final clearance = fixture.translation().z + product.enclosure.height * 0.001 + 0.02;
    final distance = Math.max(0.08, clearance - owner.worldPose(member).translation().z);
    owner.moveTool(raised(start, 0.001));
    owner.moveTool(raised(start, distance));
  }
}
