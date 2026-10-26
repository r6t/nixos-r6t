{ lib, addresses }:
let
  sets = lib.partition (lib.hasInfix ":") (lib.unique addresses);
  elements = values: lib.optionalString (values != [ ])
    "elements = { ${lib.concatStringsSep ", " values} };";
in
''
  set peer4 { type ipv4_addr; ${elements sets.wrong} }
  set peer6 { type ipv6_addr; ${elements sets.right} }
''
