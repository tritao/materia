import hobber.HobberSkeleton;
import hobber.HobberYPart;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.ScrewLinearModule;
import materia.machine.component.ComponentValues;
import materia.machine.design.DesignRequirement;

class HobberYStage extends HobberUnit {
  public final yModule:ScrewLinearModule;
  public function new(skeleton:HobberSkeleton) {
    super("yStage", skeleton);
    yModule = ScrewLinearModule(layout.moduleSpec(),
      HobberYPart(layout, ComponentValues().setToken("role", "base")),
      HobberYPart(layout, ComponentValues().setToken("role", "carriage")));
    yModule.takeServiceRemoval("carriage");
    include("Ymodule", yModule, heights.yModule);
    externalMate("Ymodule-mount", "Ymodule/base", "aHead", "output",
      F.alongY(0, layout.swivelNativeX, heights.hobCentreZ, 0, -1, 0));
    host("carriage", "Ymodule/carriage");
    exposePort("Y.biss", "Ymodule/scaleHead", "biss");

  }

}
