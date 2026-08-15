{ diagnostics }:
let
  cases = import ./cases.nix { inherit diagnostics; };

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
}
