# Generic Linux Kernel Development Workflow

This document describes the complete workflow for developing unrelated kernel
changes across multiple Linux branches and subsystems. It uses `b4 prep` to
create and manage development branches and patch-series metadata, and `b4` to
check, export, send, and apply patches. It also covers configuration, focused
and full builds, validation, Nix derivation builds, and testing the resulting
kernel in a NixOS generation.

The build system never writes generated files into `linux/`. The editable
checkout remains a normal Git repository, while generated source and build
artifacts are kept at the project root.

## How the build system is organized

The important paths are:

- `linux/`: editable Linux Git checkout. Only source edits and Git operations
  belong here.
- `.kernel-source/`: clean source view synchronized from the currently checked
  out Linux branch. Kbuild reads source from this directory.
- `build/<profile>/`: configuration and incremental output for one branch.
- `stage/<profile>/`: optionally staged kernel, module, and header artifacts.
- `patches/<profile>/`: patches exported from commits on one branch.
- `result-kernel-<profile>`: Nix result link for one branch profile.

A profile is derived automatically from the Linux branch name. Slashes are
converted to double underscores. For example:

```text
Linux branch: b4/net-driver-fix
Profile:      b4__net-driver-fix
Build output: build/b4__net-driver-fix/
```

This allows branches for different subsystems to retain separate configs and
incremental outputs. When you return to a branch, its previous build output is
reused.

## Step 1: Create or select a b4-managed Linux development branch

Check the Linux repository before changing branches:

```console
git -C linux status --short --branch
```

The working tree should be clean unless the uncommitted changes are the work
you intend to keep. Choose the base expected by the subsystem maintainer. A
networking change, for example, may need a different base from a filesystem or
hardware-monitoring change. The build system does not impose a base branch.

Create and check out a managed branch with `b4 prep` from inside the Linux
repository:

```console
cd linux
b4 prep --new <series-name> --fork-point <base-revision>
cd ..
```

`b4 prep` records the fork point and patch-series metadata. The resulting
branch name normally uses the configured b4 branch prefix, such as
`b4/<series-name>`; do not assume the exact name before checking it:

```console
git -C linux status --short --branch
```

To resume an existing b4-managed series, switch to its branch normally:

```console
git -C linux switch <b4-branch-name>
```

After the series contains commits, inspect the metadata and tracked range:

```console
(cd linux && b4 prep --show-info)
```

If work began on an ordinary Git branch, switch to that branch and enroll it
once, explicitly naming the intended fork point when its configured upstream
is not the correct base:

```console
cd linux
b4 prep --enroll <base-revision>
cd ..
```

Do not enroll a branch until its base has been verified. Do not reuse one
series for unrelated fixes; create a separate b4 branch for each logically
independent change or patch series.

## Step 2: Enter the Devenv development environment

Development tools are provided by `devenv.nix`; `flake.nix` is reserved for
building the kernel package and exposing the NixOS module. This separation
keeps normal shell entry from copying the large Linux checkout and branch build
outputs into the Nix store.

From the project root, enter the shell explicitly:

```console
cd /mnt/data/Projects/kernel-dev
devenv shell
```

For automatic activation with direnv:

```console
direnv allow
```

After changing `devenv.nix` or `devenv.yaml`, reload the environment:

```console
direnv reload
```

If the shell came from the older single-output workflow, remove its obsolete
fixed-path overrides or start a fresh shell:

```console
unset KBUILD_OUTPUT KERNEL_CONFIG
```

The environment provides GCC, Clang/LLVM, sparse 0.6.5-rc1, Coccinelle,
codespell, checkpatch dependencies, Kbuild host utilities, and language
servers.

## Step 3: Confirm the active branch profile

Before configuring or building, inspect the resolved paths:

```console
just info
```

Confirm that:

1. `branch` is the intended Linux branch.
2. `profile` is unique for that branch.
3. `build` and `config` point under that profile.
4. `patches` points to the expected branch-specific patch directory.

List all available recipes:

```console
just --list
```

If two branches intentionally need to share one output profile, override it
explicitly. Normally, keeping profiles separate is safer:

```console
KERNEL_BUILD_PROFILE=<profile-name> just info
```

## Step 4: Initialize and maintain the branch configuration

Initialize the branch profile:

```console
just config
```

On first use, this chooses a base config in the following order:

1. `linux/.config`, when available.
2. `/proc/config.gz`, when available.
3. The architecture's default configuration.

The selected config is copied to `build/<profile>/.config`; the source
checkout's config is not changed. `olddefconfig` then resolves new or changed
Kconfig symbols for the active source branch.

To explicitly replace the profile config with the config of the kernel that is
currently running, use:

```console
just config-running
```

This recipe prefers `/proc/config.gz` and falls back to conventional `/boot`
and module-build config paths. It does not use `linux/.config`. When a profile
config already exists, it is preserved as
`build/<profile>/.config.before-running` before replacement. `olddefconfig`
then adapts the running kernel's config to the source branch being built. This
is the recommended starting point when the custom kernel should retain the
same drivers and features as the currently booted NixOS kernel.

Use menuconfig for interactive changes:

```console
just menuconfig
```

For scripted configuration, pass the Kconfig symbol without the `CONFIG_`
prefix:

```console
just config-enable SYMBOL_NAME
just config-module SYMBOL_NAME
just config-disable SYMBOL_NAME
just config-state SYMBOL_NAME
```

Choose `y` for code that must be built into the kernel and `m` for code that
should be loadable and removable as a module. A module is usually easier to
test repeatedly because it can be reloaded without rebooting, provided the
running kernel and module have matching versions.

To discard profile-specific config changes and copy `linux/.config` again:

```console
just config-source
```

Run `just config` after rebasing or switching to a significantly different
kernel version so `olddefconfig` can reconcile the profile with new Kconfig
options.

## Step 5: Develop and inspect source changes

Edit files under `linux/` normally. The next Just build automatically
synchronizes tracked and non-ignored source files into `.kernel-source/`.
Generated in-tree artifacts and `linux/.git` are not copied.

Inspect the working changes frequently:

```console
git -C linux status --short
git -C linux diff --check
git -C linux diff --stat
git -C linux diff
```

For changes spanning several subsystems, keep a list of affected Kbuild targets
and module directories. That list determines which focused validations to run
before a complete build.

## Step 6: Run focused builds

A focused target build is the fastest way to catch compilation errors in one
changed translation unit, including code whose Kconfig option is currently
disabled:

```console
just target drivers/subsystem/example.o
```

Run the same target with additional compiler warnings and sparse analysis:

```console
just target-check drivers/subsystem/example.o
```

Use `target-check` for individual built-in objects or a small number of changed
files. It fails when sparse reports warnings/errors or when sparse is too old.

For an enabled in-tree module directory:

```console
just module drivers/subsystem
```

Validate the module directory with `W=1` and sparse:

```console
just module-check drivers/subsystem
```

Build that module directory with LLVM instead of GCC:

```console
just module-llvm drivers/subsystem
```

The same recipes accept an absolute external-module directory:

```console
just module /absolute/path/to/external-module
just module-check /absolute/path/to/external-module
```

External modules need a compatible `Module.symvers`. A complete kernel build
creates one in the active profile. If the source checkout already has a
`Module.symvers` known to match the branch and config, copy it explicitly:

```console
just symvers-source
```

Do not copy a `Module.symvers` left by another branch or config; symbol versions
may be wrong even when the external module compiles.

## Step 7: Validate all affected areas

Validate the working diff itself:

```console
just checkpatch
just validate
```

When several module directories changed, validate them together:

```console
just validate \
  drivers/subsystem-one \
  drivers/subsystem-two \
  fs/example
```

For individual objects across unrelated directories:

```console
just validate-targets \
  drivers/subsystem-one/core.o \
  drivers/subsystem-two/device.o \
  fs/example/super.o
```

The validation recipes run `git diff --check`, checkpatch, `W=1` compilation,
and sparse as appropriate. They are focused checks, not substitutes for a full
kernel build or subsystem-specific tests.

Use additional Kbuild warning levels when a subsystem expects them:

```console
just module drivers/subsystem W=2
just build W=1
```

## Step 8: Build the complete kernel

After focused checks pass, build the complete configured kernel with GCC:

```console
just build
```

Or test the LLVM toolchain:

```console
just build-llvm
```

Control parallelism with `JOBS`:

```console
JOBS=16 just build
```

Additional Make variables can be appended:

```console
just build KCFLAGS=-Werror
```

A complete build verifies cross-directory dependencies, final linking, module
post-processing, BTF generation when configured, and the generated
`Module.symvers`.

Run subsystem-specific tests after the build when available. Examples include
KUnit suites, selftests, device-tree schema checks, or hardware-specific runtime
tests. The correct tests depend on the code being changed.

## Step 9: Prepare and validate commits

Before committing, repeat the relevant focused checks and inspect the diff.
After creating a commit, validate its stored form rather than only the working
tree:

```console
just checkpatch-commit HEAD
git -C linux show --check --stat HEAD
git -C linux log -1 --format=full
```

For the b4-tracked series, validate both the commits and b4's assembled
submission:

```console
just checkpatch-commit <base>..HEAD
(cd linux && b4 prep --check)
```

Kernel commits intended for submission should have a concise
subsystem-oriented subject, a useful explanation, and the author's
`Signed-off-by:` trailer. Keep unrelated fixes in separate commits.

## Step 10: Manage, export, and send patches with b4

Use the metadata and fork point maintained by `b4 prep` instead of manually
constructing a `git format-patch` range. Inspect the current revision and edit
the cover letter when needed:

```console
(cd linux && b4 prep --show-revision)
(cd linux && b4 prep --edit-cover)
```

Populate the cover letter's recipients from the kernel maintainer information,
then review and adjust its `To:` and `Cc:` trailers:

```console
(cd linux && b4 prep --auto-to-cc)
(cd linux && b4 prep --edit-cover)
```

Confirm the active profile with `just info`, then export the complete tracked
series through b4:

```console
mkdir -p patches/<profile>
(cd linux && b4 prep --format-patch ../patches/<profile>)
```

Validate and read every generated patch, including the cover letter for a
multi-patch series:

```console
just checkpatch-file patches/<profile>/0001-description.patch
```

A successful source build does not guarantee that the commit messages,
trailers, recipients, cover letter, or patch ordering are correct. Run b4's
series checks again immediately before sending:

```console
(cd linux && b4 prep --check)
```

Inspect exactly what b4 would send without contacting recipients:

```console
(cd linux && b4 send --dry-run)
```

After verifying the output and recipient list, send from the managed branch:

```console
(cd linux && b4 send)
```

For a revised series, amend or rebase the commits on the same managed branch,
update the cover letter with the changes since the previous revision, and
review b4's range diff before sending again:

```console
(cd linux && b4 prep --compare-to v1)
(cd linux && b4 prep --check)
(cd linux && b4 send --dry-run)
(cd linux && b4 send)
```

Replace `v1` with the revision being compared. b4 records sent revisions and
manages the reroll state; avoid manually renaming patch subjects or maintaining
revision counters outside b4.

## Step 11: Apply a patch or series with b4

For a series posted to a public-inbox archive, use the message ID of the cover
letter or any patch in the thread. Confirm that the checkout is clean, switch
to the intended target branch, and let b4 retrieve and apply the series:

```console
git -C linux status --short
git -C linux switch <target-branch>
(cd linux && b4 shazam --check <message-id>)
```

Use `--use-version <N>` when the thread contains several revisions and the
latest revision is not the one required. b4 assembles the series, applies
follow-up trailers, runs configured checks, and creates the commits.

To apply a local patch or mbox instead, capture its absolute path before
changing directories and pass it to b4:

```console
PATCH=$(realpath patches/<source-profile>/0001-description.patch)
(cd linux && b4 shazam --check --use-local-mbox "$PATCH")
```

Inspect the resulting commits and working tree immediately:

```console
git -C linux status --short
git -C linux log --oneline --decorate -5
git -C linux show --check --stat HEAD
```

If a local patch must be applied only as an uncommitted diff, use `git apply`
explicitly instead of `b4 shazam`:

```console
git -C linux apply --check "$PATCH"
git -C linux apply "$PATCH"
```

After applying, the target branch receives its own build profile. Initialize
and validate it independently:

```console
just info
just config
just checkpatch-commit HEAD
just build
```

## Step 12: Build the branch as a Nix kernel derivation

Build the synchronized source and active profile config through Nix:

```console
just nix-kernel
```

The result is linked as:

```text
result-kernel-<profile>
```

The recipe performs impure evaluation only to make the local source path and
config visible. The actual kernel compilation still occurs in an isolated Nix
derivation with the pinned build dependencies from `flake.nix`.

Use the Just recipe rather than calling the package directly; it supplies the
required `KERNEL_SRC` and `KERNEL_CONFIG` values.

## Step 13: Add this kernel project to a NixOS host flake

Add the development project as a host-flake input and make its nixpkgs input
follow the host's nixpkgs revision:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    kernel-dev = {
      url = "git+file:///mnt/data/Projects/kernel-dev";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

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

The imported module sets `boot.kernelPackages` to packages generated from the
local kernel. Remove or reconcile another explicit `boot.kernelPackages`
assignment in the host configuration. Do not apply a patch through
`boot.kernelPatches` when that same change is already present in `linux/`, or
the patch will be applied twice.

After adding or changing the input definition, update the host lock file:

```console
cd /path/to/host-flake
nix flake update kernel-dev
```

For older Nix versions:

```console
nix flake lock --update-input kernel-dev
```

Normal edits and branch switches under `linux/` do not require a host lock-file
update. The `just nixos` recipe passes the synchronized source/config and also
overrides the host's `kernel-dev` input with the current project as a local Git
flake. Git filtering includes the tracked build definitions but excludes
`linux/`, `.kernel-source/`, and `build/`, avoiding a multi-gigabyte copy before
evaluation. This also ensures local tracked `flake.nix` changes are tested even
when the host lock records an older revision. If the input has a different
name, set `KERNEL_FLAKE_INPUT=<name>` when invoking the recipe.

## Step 14: Build a complete NixOS generation

Return to the kernel-development project and ensure the intended profile is
active:

```console
cd /mnt/data/Projects/kernel-dev
just info
just config
```

Optionally build only the kernel derivation first:

```console
just nix-kernel
```

Then evaluate and build the complete host generation without activating it:

```console
just nixos build /path/to/host-flake my-host
```

This is the safest place to catch NixOS-level failures such as incompatible
out-of-tree modules, initrd problems, or packages that do not support the new
kernel version.

When the host uses systemd-boot, its kernel config must provide the EFI stub.
Check the active profile before building:

```console
just config-state EFI_STUB
```

On an EFI-capable architecture the expected result is `y`. Enable it when the
selected base config omitted it:

```console
just config-enable EFI_STUB
```

The kernel flake derives NixOS feature metadata such as EFI-stub and x86
32-bit-emulation support from the selected profile config. This keeps NixOS
assertions consistent with the kernel actually being built.

## Step 15: Install and boot the test generation

Install the generation as the next boot target without changing the running
userspace generation:

```console
just nixos boot /path/to/host-flake my-host
sudo reboot
```

This is the preferred first test. To switch the complete userspace generation
and set the same generation as the boot default:

```console
just nixos switch /path/to/host-flake my-host
sudo reboot
```

A running Linux kernel cannot be replaced by `nixos-rebuild`. Both `boot` and
`switch` require a reboot before the custom kernel runs. The `test` action may
activate userspace configuration temporarily, but it cannot replace the
running kernel.

If Secure Boot is enforced, ensure the host's normal signing workflow signs the
new generation. Otherwise firmware may refuse to boot it.

## Step 16: Verify the running kernel and runtime behavior

After reboot, confirm the active kernel and booted generation:

```console
uname -r
readlink /run/booted-system/kernel
nixos-rebuild list-generations
```

For each changed module, inspect and load it using its actual module name:

```console
modinfo <module-name>
sudo modprobe <module-name>
```

When safe for that driver and hardware, reload it during repeated tests:

```console
sudo modprobe -r <module-name>
sudo modprobe <module-name>
```

Inspect runtime diagnostics:

```console
dmesg | tail -100
journalctl -k -b
```

Run the hardware, workload, or regression test that demonstrates the original
problem and confirms the fix. Record the kernel release, config, test steps,
and observed result for the eventual commit message or cover letter.

If the kernel does not boot, select the previous NixOS generation from the
bootloader. Do not remove the known-good generation until testing is complete.

## Step 17: Switch to another kernel branch

Before switching, ensure source changes are committed, exported, stashed, or
otherwise intentionally preserved:

```console
git -C linux status --short
```

Switch to the other b4-managed branch and verify both its series revision and
the automatically selected build profile:

```console
git -C linux switch <another-b4-branch>
(cd linux && b4 prep --show-revision)
just info
just config
```

Once the branch contains commits, use `b4 prep --show-info` for the complete
series metadata and tracked range.

Create new development branches with `b4 prep --new`, as described in Step 1,
rather than with `git switch --create`. The previous branch's
`build/<profile>/`, staged output, patches, b4 revision metadata, and Nix result
remain separate. `.kernel-source/` is synchronized to the new branch on the
next recipe invocation.

## Step 18: Stage or clean generated outputs

Create a conventional artifact tree without installing directly into `/boot`
or `/lib/modules`:

```console
just stage
```

Artifacts are written under `stage/<profile>/`.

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

`clean-all` is intentionally broad. Use `clean` during normal branch work so
other branches retain their incremental output.

## Environment overrides

The normal workflow needs no overrides. The following variables are available
for advanced use:

- `KERNEL_SRC`: editable Linux checkout.
- `KERNEL_BUILD_PROFILE`: explicit profile instead of the branch-derived name.
- `KERNEL_BUILD_SOURCE`: shared clean source-view path.
- `KERNEL_BUILD_ROOT`: parent directory for branch build profiles.
- `KBUILD_OUTPUT`: explicit output directory, bypassing the profile default.
- `KERNEL_CONFIG`: explicit config path.
- `KERNEL_STAGE`: explicit staging path.
- `KERNEL_PATCH_DIR`: explicit patch export path.
- `JOBS`: parallel Make job count.

Run `just info` after setting overrides to verify that they resolve to the
intended locations before starting a long build.
