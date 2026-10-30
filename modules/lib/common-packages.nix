# Packages shared between bare-metal hosts (r6t-base) and LXC containers (base.nix).
# Each consumer adds their own extras on top.
pkgs: with pkgs; [
  curl
  dig
  ethtool
  fd
  git
  # Tests mock the optional CLI plugin; avoid importing either CLI's SDK.
  (git-remote-codecommit.overridePythonAttrs (old: {
    nativeCheckInputs = lib.filter (input: (input.pname or "") != "awscli") old.nativeCheckInputs;
    postPatch = (old.postPatch or "") + ''
      substituteInPlace test/context_test.py \
        --replace-fail "with patch('awscli.plugin.load_plugins', Mock()):" \
          "with patch.dict('sys.modules', {'awscli': Mock(), 'awscli.plugin': Mock()}):"
    '';
  }))
  gnumake
  htop
  lshw
  neovim
  netcat
  nmap
  openssl
  pciutils
  ripgrep
  rsync
  tcpdump
  tree
  unzip
  usbutils
  wget
  zip
]
