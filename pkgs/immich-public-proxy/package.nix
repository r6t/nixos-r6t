{ lib, buildNpmPackage, fetchFromGitHub, makeWrapper, nodejs }:

buildNpmPackage rec {
  pname = "immich-public-proxy";
  version = "4.1.2";

  src = fetchFromGitHub {
    owner = "alangrainger";
    repo = "immich-public-proxy";
    tag = "v${version}";
    hash = "sha256-MJ5VoBHXM5Mxch4nVaFk0B8/SNjkXf8oXQgnRwscc4E=";
  };

  # v4 is a workspace: build shared + app, but never install the upload service.
  npmDepsFetcherVersion = 2;
  npmDepsHash = "sha256-t1bZPs3gwgM6Lt1Ox/XDb+gU6pGKi5olQJFUCx4LUu4=";
  npmInstallFlags = [ "--workspace=app" ];
  npmRebuildFlags = [ "--ignore-scripts" ];
  nativeBuildInputs = [ makeWrapper ];

  postPatch = ''
    substituteInPlace app/src/index.ts --replace-fail \
      'const server = app.listen(port, () => {' \
      "const server = app.listen(port, '127.0.0.1', () => {"
  '';

  buildPhase = ''
    runHook preBuild
    npm run build --workspace=shared --workspace=app
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    npm prune --omit=dev --workspace=app --ignore-scripts
    root="$out/lib/immich-public-proxy"
    mkdir -p "$root/app" "$root/shared" "$out/bin"
    cp -r node_modules "$root/"
    cp -r app/dist app/public app/package.json app/config.json "$root/app/"
    cp -r shared/dist shared/public shared/package.json "$root/shared/"
    for workspace in app shared; do
      if [ -d "$workspace/node_modules" ]; then
        cp -r "$workspace/node_modules" "$root/$workspace/"
      fi
    done
    rm -f "$root/node_modules/immich-public-proxy-upload"
    install -m644 ${./redact.cjs} "$root/redact.cjs"
    makeWrapper ${lib.getExe nodejs} "$out/bin/immich-public-proxy" \
      --chdir "$root/app" \
      --set NODE_ENV production \
      --set APP_VERSION '${version}' \
      --add-flags "--require $root/redact.cjs $root/app/dist/index.js"
    runHook postInstall
  '';

  meta = {
    description = "Read-only Immich share viewer with loopback binding and credential-redacted diagnostics";
    homepage = "https://github.com/alangrainger/immich-public-proxy";
    changelog = "https://github.com/alangrainger/immich-public-proxy/releases/tag/v${version}";
    license = lib.licenses.agpl3Only;
    platforms = lib.platforms.linux;
    mainProgram = "immich-public-proxy";
  };
}
