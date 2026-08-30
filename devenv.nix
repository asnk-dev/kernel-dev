{ pkgs, ... }:
{
  packages = with pkgs; [
    gnumake
    bc
    flex
    bison
    pkg-config
    perl
    python3
    ncurses
    openssl
    elfutils
    zlib
    pahole
    gcc
    binutils
    llvmPackages.clang
    llvmPackages.lld
    llvmPackages.llvm
    clang-tools
    git
    cpio
    rsync
    vscode-json-languageserver
    yaml-language-server
    taplo
  ];
  git-hooks = {
    enable = true;
    hooks = {
      convco = {
        enable = true;
      };
    };
  };
}
