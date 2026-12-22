import std.test.Shards;

/** Consolidated flexspline-hobber export, fixture, and study tool runner. */
class HobberTools {
  static final EXPORTERS = ["fem", "supplier-package", "casting-package", "machined-package", "spindle-package"];

  public static function main():Void {
    var args = std.process.Environment.arguments();
    if (args.length > 0 && EXPORTERS.indexOf(args[0]) >= 0) {
      var rest = args.slice(1);
      switch args[0] {
        case "fem":
          HobberFemExport.run(rest);
        case "supplier-package":
          SupplierPackageExport.run(rest);
        case "casting-package":
          CastingPackageExport.run(rest);
        case "machined-package":
          MachinedPackageExport.run(rest);
        case "spindle-package":
          SpindlePackageExport.run(rest);
        default:
      }
      return;
    }
    Shards.run([
      {name: "HobberMoldPreview", run: HobberMoldPreview.main},
      {name: "HobberSocketFixture", run: HobberSocketFixture.main},
      {name: "HobberTrayBom", run: HobberTrayBom.main},
      {name: "HobberTrayClearanceStudy", run: HobberTrayClearanceStudy.main},
      {name: "HobberTrayProposalPreview", run: HobberTrayProposalPreview.main}
    ]);
  }
}
