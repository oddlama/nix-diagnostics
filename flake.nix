{
  description = "Structured diagnostics and source-aware rendering for pure Nix";

  inputs = { };

  outputs =
    { ... }:
    let
      diagnostics = import ./src;
    in
    {
      lib = diagnostics;

      # A rendered string rather than a runnable app, so this flake needs no
      # inputs at all and no output forces the development subflake. Read it
      # with `nix eval --raw <flake>#showcase`.
      showcase = diagnostics.render.ansi (import ./examples/showcase.nix { inherit diagnostics; });
    };
}
