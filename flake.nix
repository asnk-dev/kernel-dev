{
  description = "Linux kernel development, validation, and local NixOS kernel builds";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;

      mkEsbonio = pkgs: pkgs.python3Packages.callPackage ./nix/esbonio.nix { };

      # KERNEL_SRC is intentionally impure: it lets every edit in ./linux be
      # rebuilt without adding or changing anything in that source checkout.
      mkLocalKernel =
        pkgs:
        let
          lib = pkgs.lib;
          sourceDir =
            let
              value = builtins.getEnv "KERNEL_SRC";
            in
            if value == "" then
              throw "Set KERNEL_SRC to the absolute Linux source path and evaluate with --impure"
            else
              value;
          makefile = builtins.readFile "${sourceDir}/Makefile";
          makeLines = lib.splitString "\n" makefile;
          makeVariable =
            name:
            let
              prefix = "${name} = ";
              line = lib.findFirst (
                value: lib.hasPrefix prefix value
              ) (throw "Linux Makefile does not define ${name}") makeLines;
            in
            lib.removePrefix prefix line;
          version = lib.concatStrings [
            (makeVariable "VERSION")
            "."
            (makeVariable "PATCHLEVEL")
            "."
            (makeVariable "SUBLEVEL")
            (makeVariable "EXTRAVERSION")
          ];
          source = builtins.path {
            name = "linux-${version}-local-source";
            path = sourceDir;
            filter =
              path: type:
              let
                base = baseNameOf path;
              in
              lib.cleanSourceFilter path type && base != ".config" && base != ".config.old";
          };
          configPath =
            let
              value = builtins.getEnv "KERNEL_CONFIG";
            in
            if value == "" then "${sourceDir}/.config" else value;
          config = builtins.path {
            name = "linux-${version}-config";
            path = configPath;
          };
        in
        pkgs.linuxManualConfig {
          inherit version;
          src = source;
          configfile = config;
        };
    in
    {
      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          esbonio = mkEsbonio pkgs;
          # Linux 7.x requires sparse's typeof_unqual support, which is not
          # present in the sparse revision currently packaged by nixpkgs. The
          # minimal backport is kept in patches/, while rc1 also supplies the
          # follow-up parser fixes needed for useful C=1/C=2 validation.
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
          default = (pkgs.mkShell.override { stdenv = pkgs.gccStdenv; }) {
            name = "linux-kernel-dev";
            hardeningDisable = [ "all" ];

            nativeBuildInputs = with pkgs; [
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

              # GCC/LLVM builds and kernel validation.
              llvmPackages.clang
              llvmPackages.clang-tools
              llvmPackages.lld
              llvmPackages.llvm
              coccinelle
              codespell
              sparseForKernel

              # Workflow tools.
              git
              just
              uv
              taplo
              esbonio
              yaml-language-server
              bash-language-server
              package-version-server
              vscode-json-languageserver
            ];

            buildInputs = with pkgs; [
              elfutils
              ncurses
              openssl
              zlib
            ];

            CHECKPATCH_CODESPELL = "${pkgs.codespell}/${pkgs.python3.sitePackages}/codespell_lib/data/dictionary.txt";

            shellHook = ''
              export KERNEL_SRC="''${KERNEL_SRC:-$PWD/linux}"
              export KBUILD_OUTPUT="''${KBUILD_OUTPUT:-$PWD/build}"
              export KERNEL_CONFIG="''${KERNEL_CONFIG:-$KBUILD_OUTPUT/.config}"
              echo "Kernel development shell (GCC default; use LLVM=1 for Clang)"
              echo "Run: just --list"
            '';
          };
        }
      );

      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          esbonio = mkEsbonio pkgs;
          kernel = mkLocalKernel pkgs;
        in
        {
          inherit esbonio kernel;
          default = kernel;
        }
      );

      # Import this module into a host flake to build a complete NixOS
      # generation around the local kernel package.
      nixosModules.default = { pkgs, ... }: {
        boot.kernelPackages = pkgs.linuxPackagesFor (mkLocalKernel pkgs);
      };

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);
    };
}
