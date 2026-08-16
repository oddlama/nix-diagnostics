let
  inherit (builtins) map;
  c0Hex = [
    "01"
    "02"
    "03"
    "04"
    "05"
    "06"
    "07"
    "08"
    "09"
    "0a"
    "0b"
    "0c"
    "0d"
    "0e"
    "0f"
    "10"
    "11"
    "12"
    "13"
    "14"
    "15"
    "16"
    "17"
    "18"
    "19"
    "1a"
    "1b"
    "1c"
    "1d"
    "1e"
    "1f"
    "7f"
  ];
  c1Hex = [
    "80"
    "81"
    "82"
    "83"
    "84"
    "85"
    "86"
    "87"
    "88"
    "89"
    "8a"
    "8b"
    "8c"
    "8d"
    "8e"
    "8f"
    "90"
    "91"
    "92"
    "93"
    "94"
    "95"
    "96"
    "97"
    "98"
    "99"
    "9a"
    "9b"
    "9c"
    "9d"
    "9e"
    "9f"
  ];
  jsonCharacter = code: builtins.fromJSON ''"\u${code}"'';
  c0Characters = map (hex: jsonCharacter "00${hex}") c0Hex;
  c1Characters = map (hex: jsonCharacter "00${hex}") c1Hex;
  directionalControls = map jsonCharacter [
    "202a"
    "202b"
    "202c"
    "202d"
    "202e"
    "2066"
    "2067"
    "2068"
    "2069"
  ];
  unsafeDisplayCharacters = c0Characters ++ c1Characters ++ directionalControls;

  sanitizeSingleLine =
    value:
    builtins.replaceStrings unsafeDisplayCharacters (map (
      character:
      if character == "\n" then
        "\\n"
      else if character == "\r" then
        "\\r"
      else if character == "\t" then
        "\\t"
      else
        "?"
    ) unsafeDisplayCharacters) value;

  sanitizeSourceLine =
    value:
    builtins.replaceStrings unsafeDisplayCharacters (map (
      character: if character == "\t" then "\t" else "?"
    ) unsafeDisplayCharacters) value;

  isPrintableAscii = value: builtins.match "[ -~]*" value != null;

in
{
  inherit
    isPrintableAscii
    sanitizeSingleLine
    sanitizeSourceLine
    ;
}
