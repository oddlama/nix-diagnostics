{ internal, report }:
let
  profiles = import ./profiles.nix;
  sourceRenderer = import ./source.nix { inherit internal; };
  renderer = import ./report.nix {
    inherit internal profiles sourceRenderer;
    reportLib = report;
  };
in
renderer
// {
  inherit profiles;
}
