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

      kernelSourceDir =
        let
          value = builtins.getEnv "KERNEL_SRC";
        in
        if value == "" then "${toString ./.}/linux" else value;
      kernelSourceAvailable = builtins.pathExists "${kernelSourceDir}/Makefile";
      mkLocalKernel =
        pkgs:
        let
          lib = pkgs.lib;
          sourceDir = kernelSourceDir;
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
          configText = builtins.readFile configPath;
          configLines = lib.splitString "\n" configText;
          configIsEnabled = symbol: builtins.elem "CONFIG_${symbol}=y" configLines;
          configIsAvailable =
            symbol: configIsEnabled symbol || builtins.elem "CONFIG_${symbol}=m" configLines;
          configFile = builtins.path {
            name = "linux-${version}-config";
            path = configPath;
          };
          configAttrs = lib.listToAttrs (
            lib.concatMap (
              line:
              let
                match = builtins.match "(CONFIG_[^=]+)=([ym])" line;
              in
              lib.optional (match != null) {
                name = builtins.elemAt match 0;
                value = builtins.elemAt match 1;
              }
            ) configLines
          );
          features =
            lib.optionalAttrs (configIsEnabled "EFI_STUB") { efiBootStub = true; }
            // lib.optionalAttrs (configIsEnabled "IA32_EMULATION") { ia32Emulation = true; }
            // lib.optionalAttrs (configIsAvailable "IP_NF_MATCH_RPFILTER") {
              netfilterRPFilter = true;
            };
        in
        pkgs.linuxManualConfig {
          inherit version features;
          src = source;
          configfile = configFile;
          config = configAttrs;
        };
    in
    {
      packages = forAllSystems (
        system:
        if kernelSourceAvailable then
          let
            pkgs = import nixpkgs { inherit system; };
            kernel = mkLocalKernel pkgs;
          in
          {
            inherit kernel;
            default = kernel;
          }
        else
          { }
      );

      nixosModules.default =
        { lib, pkgs, ... }:
        lib.mkIf kernelSourceAvailable {
          boot.kernelPackages = pkgs.linuxPackagesFor (mkLocalKernel pkgs);
        };

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);
    };
}
