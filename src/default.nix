# Standalone, builtins-only diagnostic protocol and pure-Nix renderer. This
# subtree intentionally imports no other Quiver modules so it can be extracted.
let
  internal = import ./internal.nix;
  source = import ./source.nix { inherit internal; };
  span = import ./span.nix { inherit internal source; };
  label = import ./label.nix { inherit internal source span; };
  suggestion = import ./suggestion.nix { inherit internal source span; };
  context = import ./context.nix {
    inherit
      internal
      label
      source
      span
      ;
  };
  diagnostic = import ./diagnostic.nix {
    inherit
      context
      internal
      label
      suggestion
      ;
  };
  report = import ./report.nix {
    inherit
      diagnostic
      internal
      source
      span
      ;
  };
  render = import ./render { inherit internal report; };
  guardModule = import ./guard.nix { inherit internal render report; };
in
{
  inherit
    context
    diagnostic
    label
    render
    report
    source
    span
    suggestion
    ;

  inherit (diagnostic) advice error warning;
  inherit (guardModule) guard guardOf;

  schema = {
    inherit (report) format version;
  };
}
