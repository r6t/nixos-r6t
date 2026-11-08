{ coreutils
, exiftool
, fish
, lib
, makeWrapper
, rsync
, stdenv
}:

stdenv.mkDerivation {
  pname = "pimp";
  version = "1.0.0";

  dontUnpack = true;
  dontBuild = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    install -Dm755 ${./pimp.fish} $out/bin/pimp
    wrapProgram $out/bin/pimp \
      --prefix PATH : ${lib.makeBinPath [ coreutils exiftool fish rsync ]}

    runHook postInstall
  '';

  meta = {
    description = "Collision-safe photo import helper for camera cards";
    license = lib.licenses.gpl3;
    mainProgram = "pimp";
    platforms = lib.platforms.unix;
  };
}
