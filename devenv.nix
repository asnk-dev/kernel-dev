{ pkgs, ... }:
let
  esbonio = pkgs.python3Packages.callPackage ./nix/esbonio.nix { };
  sparseForKernel = pkgs.sparse.overrideAttrs (_: {
    version = "0.6.5-rc1";
    src = pkgs.fetchgit {
      url = "https://kernel.googlesource.com/pub/scm/devel/sparse/sparse";
      rev = "37156835e3d725b6d750f000be33ba3814bb2310";
      hash = "sha256-662n1ENn8ZsiBtSBx6Vr1MrRAwzvob0Y1ifnBVtfB5k=";
    };
  });
in
{
  env = {
    LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath [ pkgs.openssl ];
    NIX_HARDENING_ENABLE = "";
    CHECKPATCH_CODESPELL = "${pkgs.codespell}/${pkgs.python3.sitePackages}/codespell_lib/data/dictionary.txt";
  };

  packages = with pkgs; [
    # Kbuild and host utilities.
    bc
    binutils
    bison
    flex
    gcc
    gnumake
    hexdump
    perl
    pkg-config
    python3
    cpio
    kmod
    pahole
    rsync

    # Kernel and module compression.
    bzip2
    gzip
    lz4
    xz
    zstd

    # Libraries used by Kbuild host programs.
    elfutils
    ncurses
    openssl
    zlib

    # GCC/LLVM builds and validation.
    llvmPackages.clang
    llvmPackages.clang-tools
    llvmPackages.lld
    llvmPackages.llvm
    coccinelle
    codespell
    sparseForKernel

    # Workflow and editor tooling.
    uv
    b4
    nh
    git
    just
    taplo
    esbonio
    yaml-language-server
    bash-language-server
    package-version-server
    vscode-json-languageserver
  ];

  git-hooks = {
    enable = true;
    hooks.convco.enable = true;
  };

  enterShell = ''
    export KERNEL_SRC="''${KERNEL_SRC:-$DEVENV_ROOT/linux}"
  '';
}
