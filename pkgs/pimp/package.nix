{ coreutils
, diffutils
, exiftool
, findutils
, fish
, lib
, makeWrapper
, stdenv
}:

stdenv.mkDerivation {
  pname = "pimp";
  version = "1.0.1";

  dontUnpack = true;
  dontBuild = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    install -Dm755 ${./pimp.fish} $out/bin/pimp
    substituteInPlace $out/bin/pimp --replace-fail '#!/usr/bin/env fish' '#!${lib.getExe fish}'
    wrapProgram $out/bin/pimp \
      --prefix PATH : ${lib.makeBinPath [ coreutils diffutils exiftool findutils ]}

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export PIMP_CAMERAS_ROOT="$TMPDIR/Pictures/cameras"
    dest="$PIMP_CAMERAS_ROOT/body"
    mkdir -p "$dest" card
    echo old > "$dest/P.ORF"
    echo first > card/P.ORF
    echo second > card/P-1.ORF
    printf '\nbody\n' | "$out/bin/pimp" --yes card
    test "$(cat "$dest/P.ORF")" = old
    test "$(cat "$dest/P-1.ORF")" = second
    test "$(cat "$dest/P-2.ORF")" = first
    test -z "$(ls -A card)"
    runHook postInstallCheck
  '';

  meta = {
    description = "Collision-safe photo import helper for camera cards";
    license = lib.licenses.gpl3;
    mainProgram = "pimp";
    platforms = lib.platforms.unix;
  };
}
