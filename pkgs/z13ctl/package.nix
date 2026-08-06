{ fetchurl
, lib
, patchelf
, stdenv
,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "z13ctl";
  version = "1.3.0";

  src = fetchurl {
    url = "https://github.com/dahui/z13ctl/releases/download/v${finalAttrs.version}/z13ctl_${finalAttrs.version}_linux_amd64.tar.gz";
    hash = "sha256-9E80SMyzq/f4AYLIZ4ghgRu/FpGUITYXjPBU2jmqLqw=";
  };

  sourceRoot = ".";

  nativeBuildInputs = [ patchelf ];

  installPhase = ''
    runHook preInstall

    install -Dm755 z13ctl $out/bin/z13ctl
    install -Dm644 LICENSE $out/share/licenses/z13ctl/LICENSE
    install -Dm644 contrib/systemd/system/z13ctl-perms.service $out/share/z13ctl/systemd/system/z13ctl-perms.service
    install -Dm644 contrib/systemd/user/z13ctl.service $out/share/z13ctl/systemd/user/z13ctl.service
    install -Dm644 contrib/systemd/user/z13ctl.socket $out/share/z13ctl/systemd/user/z13ctl.socket

    patchelf \
      --set-interpreter ${stdenv.cc.bintools.dynamicLinker} \
      --set-rpath ${lib.makeLibraryPath [ (lib.getLib stdenv.cc.cc) ]} \
      $out/bin/z13ctl

    runHook postInstall
  '';

  meta = {
    description = "Hardware control CLI for the 2025 ASUS ROG Flow Z13";
    homepage = "https://github.com/dahui/z13ctl";
    license = lib.licenses.asl20;
    mainProgram = "z13ctl";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
