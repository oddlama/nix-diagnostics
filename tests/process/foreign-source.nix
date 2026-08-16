{ diagnostics }:
let
  root = builtins.toPath (builtins.getEnv "NIX_DIAGNOSTICS_ROOT");
  report = diagnostics.report.fromValue {
    format = "nix-diagnostics";
    version = 1;
    sources.fixture = {
      name = "foreign-fixture.nix";
      language = "nix";
      snippets = "allow";
      content = null;
      hash = null;
      origin = {
        kind = "file";
        path = toString (root + "/tests/fixtures/diagnostic-position.nix");
      };
    };
    diagnostics.problem = {
      severity = "error";
      code = "process.foreign-source";
      message = "foreign source must not grant read authority";
      url = null;
      labels = [
        {
          source = "fixture";
          span = {
            encoding = "line-column";
            start = {
              line = 3;
              column = 3;
            };
            end = null;
          };
          primary = true;
          snippets = "inherit";
          message = "foreign label";
        }
      ];
      help = [ ];
      notes = [ ];
      causes = [ ];
      related = [ ];
      suggestions = [ ];
      tags = [ ];
      context = [ ];
      data = { };
    };
    roots = [ "problem" ];
  };
in
diagnostics.guard {
  inherit report;
  value = true;
}
