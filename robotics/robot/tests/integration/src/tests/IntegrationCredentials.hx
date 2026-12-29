package tests;
/** Public test-only credentials matching fixtures/authorization.json. */
class IntegrationCredentials {
  public static function controller():materia.robot.auth.ClientCredentials return materia.robot
    .auth.ClientCredentials("test-controller",
    "robotkit-test-controller-token-0001");
  public static function observer():materia.robot.auth.ClientCredentials return materia.robot
    .auth.ClientCredentials("test-observer",
    "robotkit-test-observer-token-0001");
}
