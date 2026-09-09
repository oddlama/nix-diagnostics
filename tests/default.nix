{ diagnostics }:
let
  cases =
    (import ./cases.nix { inherit diagnostics; })
    ++ (import ./graph-limits.nix { inherit diagnostics; });

  normalize = test: {
    inherit (test) name ok;
    diagnostics =
      if test.ok then
        [ ]
      else
        [
          {
            severity = "error";
            code = "test.failed";
            message = "test failed: ${test.name}";
          }
        ];
  };

  tests = builtins.map normalize cases;
  failed = builtins.filter (test: !test.ok) tests;
in
{
  ok = failed == [ ];
  inherit tests;

  summary = {
    total = builtins.length tests;
    failed = builtins.length failed;
  };

  # A ready-to-print result for runners, so the flake output and the shell
  # runner report failures the same way instead of each rebuilding the message.
  status =
    if failed == [ ] then
      "ok (${toString (builtins.length tests)} cases)\n"
    else
      throw ''
        nix-diagnostics expression tests failed:
          ${builtins.concatStringsSep "\n  " (builtins.map (test: test.name) failed)}'';
}
