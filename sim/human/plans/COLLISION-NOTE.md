# Note for the collision plan (kinematics/plans/COLLISION.md, branch `collision`)

Written 2026-10-02 from the humankit side. Two additions to the plan, offered for whoever owns it; nothing here changes CL1.

## 1. Humans are a geometry source (belongs with CL3)

CL-D1 says geometry sources stay outside materia-collision: RobotKit, CadKit, the scene, terrain. Humankit is one more.

- **Bodies.** `HumanBodyProxy` places 15 capsules (`CapsulePlacement`: centre and rotation) from the character's pose and
  its root, each tick. Radii are proportions of stature; the hand capsule is extended past the knuckle. These are the shapes
  and poses to register, one body per capsule or one body for the person with 15 shapes.
- **Rules (CL-D3).** Capsules of neighbouring bones overlap at rest and in every pose: the "overlap at reference within one
  articulation" rule covers them. A person against the environment is checked. A hand against the part it is closing on or
  holding is allowed for the grasp window, the same shape as CL-D9's attachments: pick starts it, release ends it.
- **Environment.** The scene's fixed boxes (collision enabled, not dynamic, not a worker). The example's rack and table are
  0.8 m square slabs 10 cm thick at 1 m, so no legs: a person can stand under them.
- **Measured need.** Every capsule against those boxes over the saved example job: before humankit routed round them the
  abdomen went 165 mm into the rack, the thigh 75 mm; at the table the chest and abdomen are 6-9 cm and the forearms and upper
  arms 9-10 cm inside the slab while placing. The humankit probes (`HUMANKIT_BODYCLEAR`, `APP_BODYCLEAR`) do this with a
  handwritten segment-against-box loop; CL4's validation would replace it, and `JobGate`'s one-point belly check.
- **Cost.** Poses change every tick (15 shapes plus the boxes). A package that links materia-collision's native half compiles
  coal (about a minute); without a backend the check reports "unchecked", which humankit's tests must treat as not passed.

## 2. Planar walking is outside the plan, but uses the world as its check

CL6/CL7 plan in joint space. A person crossing a floor needs 2D routing with a body radius. Humankit now has a small
router (`humankit/haxe/humankit/action/RouteAround.hx`: shortest path on the visibility graph of the obstacle footprints
grown by the body's half-width), fed by `HumanJobTargets.obstacles()`. When CL3 lands, `obstacles()` can come from the world
(footprints of its static bodies within the body's height band), and the router's "is this leg clear" test can ask the world
for a capsule sweep instead of a rectangle test. Nothing in the world's interface needs to change for that.

## 3. Not covered: keeping a limb clear

CL5's avoidance rows turn pair results into rows with a robot's point Jacobians. Humankit's arm and leg solver is its own
native two-bone IK with a bend field, so it would consume the same pair results (bodies, closest points, normal, distance)
through its own adapter. That is later, and humankit would ask for the pair results only.
