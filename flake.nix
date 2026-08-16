{
  description = "Structured diagnostics and source-aware rendering for pure Nix";

  inputs = { };

  outputs =
    { self }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      testSupport = builtins.getFlake (
        builtins.unsafeDiscardStringContext "path:${self}?dir=tests&narHash=${self.narHash}"
      );
    in
    {
      lib = import ./src;

      apps = builtins.listToAttrs (
        builtins.map (system: {
          name = system;
          value.showcase = testSupport.apps.${system}.showcase;
        }) systems
      );
    };
}
