# Generic Linux Kernel Development Workflow

This project supports arbitrary kernel changes across multiple Linux branches,
subsystems, built-in objects, and modules. No recipe writes generated files
into `linux/`.

The current branch name is converted into a build profile. For example:

```text
linux branch: b4/net-driver-fix
profile:      b4__net-driver-fix
build:        build/b4__net-driver-fix/
stage:        stage/b4__net-driver-fix/
patches:      patches/b4__net-driver-fix/
```

Switching branches automatically selects that branch's previous config and
incremental build output. `.kernel-source/` is a shared clean source view that
is synchronized to the currently checked-out branch before every build.

## Enter the environment

```console
cd /mnt/data/Projects/kernel-dev
nix develop path:.
```

Or enable automatic direnv activation:

```console
direnv allow
```

After upgrading from the earlier single-output workflow, reload direnv (or
start a fresh shell) so the obsolete fixed output variables are removed:

```console
direnv reload
# In a manually managed existing shell, if needed:
unset KBUILD_OUTPUT KERNEL_CONFIG
```

The environment includes GCC, Clang/LLVM, sparse 0.6.5-rc1, Coccinelle,
codespell, checkpatch dependencies, Kbuild utilities, and language servers.

Inspect the current branch profile and available commands:

```console
just info
just --list
```

After changing branches, `just info` should show a different build directory:

```console
git -C linux switch another-branch
just info
```

Set `KERNEL_BUILD_PROFILE=name` to use an explicit profile instead of the
branch-derived name.

## Configure each branch

Initialize the current branch's config from `linux/.config`, `/proc/config.gz`,
or `defconfig`:

```console
just config
```

Interactively configure it:

```console
just menuconfig
```

Manipulate arbitrary Kconfig symbols without editing `linux/.config`:

```console
just config-enable SYMBOL_NAME
just config-module SYMBOL_NAME
just config-disable SYMBOL_NAME
just config-state SYMBOL_NAME
```

For example, `just config-module FOO_DRIVER` sets
`CONFIG_FOO_DRIVER=m` in the current profile's `.config`. `olddefconfig` runs
after each change so dependencies are resolved.

Reset the profile config from the source checkout when needed:

```console
just config-source
```

## Build arbitrary kernel code

Build the complete kernel incrementally:

```console
just build
just build-llvm
```

Build any Kbuild target, including an object that is not enabled in the config:

```console
just target drivers/subsystem/example.o
just target arch/x86/boot/bzImage
just target vmlinux
```

Build one target with `W=1` and sparse validation:

```console
just target-check drivers/subsystem/example.o
```

This is useful for a changed built-in object or one specific driver file.

Build all config-enabled modules under an arbitrary in-tree directory:

```console
just module drivers/subsystem
just module fs/example
```

Build with Clang/LLVM:

```console
just module-llvm drivers/subsystem
```

Build with `W=1` and sparse validation:

```console
just module-check drivers/subsystem
```

External module directories are also accepted:

```console
just module /absolute/path/to/external-module
just module-check /absolute/path/to/external-module
```

A complete kernel build generates the profile's `Module.symvers`. For a quick
external-module build, an existing `linux/Module.symvers` can be copied
explicitly only after confirming it matches the current branch and config:

```console
just symvers-source
just module /absolute/path/to/external-module
```

Use `JOBS` and normal Make variables as overrides:

```console
JOBS=16 just build
just build KCFLAGS=-Werror
just module drivers/subsystem W=2
```

## Validate changes in one or multiple subsystems

Check whitespace and all staged/unstaged changes relative to `HEAD`:

```console
just checkpatch
just validate
```

Validate multiple affected module directories in one command:

```console
just validate drivers/net/example drivers/hwmon fs/example
```

Validate multiple individual objects or Kbuild targets:

```console
just validate-targets \
  drivers/net/example/core.o \
  drivers/hwmon/example.o \
  fs/example/super.o
```

For committed changes, check one commit or a range:

```console
just checkpatch-commit HEAD
just checkpatch-commit HEAD~3..HEAD
```

Check a previously exported patch:

```console
just checkpatch-file /path/to/0001-change.patch
```

Also inspect commits directly:

```console
git -C linux show --check --stat HEAD
git -C linux log -1 --format=full
```

Kernel commits intended for submission should contain the author's
`Signed-off-by:` trailer.

## Export branch-specific patches

Export one commit into `patches/<branch-profile>/`:

```console
just patch HEAD
```

Export the current branch's series relative to a base:

```console
just patch-series origin/master
```

The equivalent direct Git commands remain available:

```console
git -C linux format-patch -1 HEAD -o ../patches
git -C linux format-patch origin/master..HEAD -o ../patches
```

Validate generated patch files with `just checkpatch-file`.

## Build the current branch through Nix

```console
just nix-kernel
```

The branch-specific output link is:

```text
result-kernel-<branch-profile>
```

The recipe passes the synchronized source view and the current branch profile's
`.config` to an isolated Nix kernel derivation.

## Use the local kernel in a NixOS host flake

Add this project as an input and import its module:

```nix
{
  inputs.kernel-dev.url = "path:/mnt/data/Projects/kernel-dev";

  outputs = { nixpkgs, kernel-dev, ... }: {
    nixosConfigurations.my-host = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./configuration.nix
        kernel-dev.nixosModules.default
      ];
    };
  };
}
```

After adding the input initially:

```console
nix flake lock --update-input kernel-dev
```

Linux source edits and branch changes do not require updating the host lock;
the recipes pass the current source and config through the impure local build.

Build the complete NixOS generation:

```console
just nixos build /path/to/host-flake my-host
```

Safest kernel test—set it for the next boot without switching the running
userspace generation:

```console
just nixos boot /path/to/host-flake my-host
sudo reboot
```

Or switch the complete generation and make it the next boot default:

```console
just nixos switch /path/to/host-flake my-host
sudo reboot
```

The kernel cannot be replaced live. A reboot is required after both `boot` and
`switch`; `test` can switch userspace state but cannot change the running
kernel.

After reboot, verify the kernel and any modules relevant to the branch:

```console
uname -r
modinfo module_name
sudo modprobe module_name
dmesg | tail -100
```

If the test kernel fails, select the previous NixOS generation in the
bootloader.

## Stage and clean branch outputs

Stage conventional kernel, module, header, map, and config artifacts without
installing into `/boot` or `/lib/modules`:

```console
just stage
```

Artifacts are written under `stage/<branch-profile>/`.

Remove only the current branch profile's build, stage, and Nix result:

```console
just clean
```

Remove only the shared source view:

```console
just clean-source-view
```

Remove generated outputs for every profile:

```console
just clean-all
```

Useful overrides are `KERNEL_SRC`, `KERNEL_BUILD_PROFILE`,
`KERNEL_BUILD_SOURCE`, `KERNEL_BUILD_ROOT`, `KBUILD_OUTPUT`, `KERNEL_CONFIG`,
`KERNEL_STAGE`, `KERNEL_PATCH_DIR`, and `JOBS`.
