{ pkgs, self, ... }:

let
  pick_1_6_0 = pkgs.python3.pkgs.buildPythonPackage rec {
    pname = "pick";
    version = "1.6.0";
    src = pkgs.fetchPypi {
      inherit pname version;
      hash = "sha256-Kv1GyJtQIxHTuDHs7hoA6Kv4kq1elubLr5PxcrKa4cU=";
    };
    pyproject = true;
    build-system = with pkgs.python3.pkgs; [
      poetry-core
    ];
  };

  qobuz-dl = pkgs.python3.pkgs.buildPythonApplication rec {
    pname = "qobuz-dl";
    version = "0.9.9.10";
    format = "pyproject";
    src = pkgs.fetchPypi {
      inherit pname version;
      hash = "sha256-q7TUl3scg+isoLB0xJvJLCtvJU7O+ogMlftt0O73qb4=";
    };
    nativeBuildInputs = with pkgs.python3.pkgs; [
      setuptools
      wheel
    ];
    propagatedBuildInputs = with pkgs.python3.pkgs; [
      requests
      pycryptodome
      mutagen
      rich
      itunespy
      pathvalidate
      tqdm
      pick_1_6_0
      beautifulsoup4
      colorama
    ];
  };

  baseTools = with pkgs; [
    fish
    mr
  ];
  pythonTools = with pkgs; [
    (python3.withPackages (ps: with ps; [
      black
      chardet
      isort
      jq
      lxml
      openpyxl
      pip
      pylint
      pypdf
      python-docx
      pyyaml
      yq
    ]))
  ];
  nodeTools = with pkgs; [
    nodejs
    prettier
    eslint
  ];

  baseShellHook = name: ''
    export DEVSHELL_NAME="${name}"
  '';

  mkShell = { name, extraPackages ? [ ] }:
    pkgs.mkShell {
      nativeBuildInputs = baseTools ++ [ pkgs.python3Packages.pip ];
      packages = pythonTools ++ nodeTools ++ extraPackages;
      shellHook = ''
        ${
          if pkgs.stdenv.hostPlatform.system == "x86_64-linux"
          then self.checks.${pkgs.stdenv.hostPlatform.system}.pre-commit-check.shellHook or ""
          else ""
        }
        ${baseShellHook name}
      '';
    };

  awsBase = {
    nativeBuildInputs = baseTools ++ (with pkgs; [
      awscli2
      aws-cdk-cli
      cfn-nag
      nodejs_24
      python3
      ssm-session-manager-plugin
      uv
    ]);
    packages = [ ];
  };

  awsShellHook = ''
    ${
      if pkgs.stdenv.hostPlatform.system == "x86_64-linux"
      then self.checks.${pkgs.stdenv.hostPlatform.system}.pre-commit-check.shellHook or ""
      else ""
    }
    ${baseShellHook "aws"}
    # aws-cdk-lib/constructs/cdk-nag aren't in nixpkgs (weekly releases); they
    # live in a project-local uv venv pinned to this shell's Nix Python.
    export UV_PYTHON_PREFERENCE="only-system"
    export UV_PYTHON="${pkgs.python3}/bin/python3"
  '';

in
{
  default = mkShell { name = "nix"; };

  aws = pkgs.mkShell (awsBase // {
    shellHook = awsShellHook;
  });

  media = mkShell {
    name = "media";
    extraPackages = with pkgs; [
      (chromaprint.override { withTools = true; }) # Includes fpcalc.
      yt-dlp
      qobuz-dl
      ffmpeg
      flac
      (python3.withPackages (ps: with ps; [
        audible-cli
        pytest
      ]))
    ];
  };
}
