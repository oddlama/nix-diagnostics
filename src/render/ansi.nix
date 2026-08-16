let
  escape = builtins.fromJSON ''"\u001b"'';
  sequence = codes: "${escape}[${builtins.concatStringsSep ";" codes}m";
  reset = sequence [ "0" ];

  wrap =
    options: codes: value:
    if options.color == "ansi" && value != "" then sequence codes + value + reset else value;

  style =
    options:
    let
      apply = codes: value: wrap options codes value;
    in
    {
      bold = apply [ "1" ];
      dim = apply [ "2" ];
      error = apply [
        "1"
        "31"
      ];
      warning = apply [
        "1"
        "33"
      ];
      advice = apply [
        "1"
        "36"
      ];
      code = apply [ "1" ];
      location = apply [
        "1"
        "36"
      ];
      gutter = apply [ "34" ];
      primary = apply [
        "1"
        "31"
      ];
      secondary = apply [
        "1"
        "36"
      ];
      note = apply [ "2" ];
      help = apply [ "32" ];
      context = apply [ "36" ];
      suggestion = apply [ "32" ];
      url = apply [
        "4"
        "36"
      ];
      cause = apply [
        "1"
        "35"
      ];
      related = apply [
        "1"
        "34"
      ];
    };
in
{
  inherit
    escape
    reset
    style
    wrap
    ;
}
