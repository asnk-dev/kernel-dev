# Linux Kernel Patch Workflow

This guide has two parts:

1. **Patch workflow** — the steps to follow, in order, from a clean checkout to
   a reviewed patch series.
2. **Command reference** — every repository `just` command, plus the Git, b4,
   build, NixOS, and runtime commands used by this workflow.

The normal submission path uses a separate `b4 prep` branch for each logical
change. Builds are out of tree and isolated by branch, so generated files do
not modify `linux/`.

## Repository layout

| Path | Purpose |
| --- | --- |
| `linux/` | Editable Linux Git checkout. Make source changes and kernel commits here. |
| `.kernel-source/` | Generated clean source view used by Kbuild. Do not edit it. |
| `build/<profile>/` | Per-branch configuration and incremental build output. |
| `stage/<profile>/` | Optional staged kernel, modules, and headers. |
| `patches/<profile>/` | Exported patch files. |
| `result-kernel-<profile>` | Nix kernel build result link. |

The profile comes from the current Linux branch. Slashes become double
underscores, so branch `b4/net-driver-fix` uses profile
`b4__net-driver-fix`. Run `just info` whenever there is doubt about which
paths are active.

## Part 1: Step-by-step patch workflow

### 1. Enter the development environment

Run all `just` commands from the project root:

```console
cd /mnt/data/Projects/kernel-dev
devenv shell
```

Alternatively, enable automatic shell activation once:

```console
direnv allow
```

After changing `devenv.nix` or `devenv.yaml`, use `direnv reload`. A shell left
over from the old single-output workflow should discard its obsolete fixed
paths:

```console
unset KBUILD_OUTPUT KERNEL_CONFIG
```

**Continue only when:** `b4`, `git`, `just`, the compiler, and the kernel build
dependencies are available in the shell.

### 2. Check the Linux checkout and choose the correct base

```console
git -C linux status --short --branch
git -C linux remote -v
git -C linux log --oneline --decorate -5
```

The tree should be clean unless the displayed changes are work that must be
kept. Choose the base requested by the subsystem maintainer; do not assume that
all patches should start at `origin/master`.

Fetch the remote if the local base needs updating:

```console
git -C linux fetch <remote>
```

This workflow intentionally does not prescribe a merge or reset. Verify the
exact `<base-revision>` before creating the patch branch.

**Continue only when:** the working tree is understood and
`<base-revision>` resolves to the intended upstream commit.

### 3. Create one b4 branch for one logical series

Create the managed branch from inside the Linux checkout:

```console
cd linux
b4 prep --new <series-name> --fork-point <base-revision>
cd ..
```

Verify what b4 created:

```console
git -C linux status --short --branch
(cd linux && b4 prep --show-revision)
```

The branch normally has a name such as `b4/<series-name>`. Do not combine
unrelated fixes in one series.

To resume an existing series instead:

```console
git -C linux switch <b4-branch-name>
(cd linux && b4 prep --show-info)
```

To enroll work that already exists on an ordinary branch, first verify its
base, switch to it, and enroll it once:

```console
git -C linux switch <existing-branch>
(cd linux && b4 prep --enroll <base-revision>)
```

**Continue only when:** `git status` names the intended branch and b4 recognizes
it as a managed series.

### 4. Select and verify the branch build profile

```console
just info
```

Check the reported branch, profile, source, build directory, config, stage
directory, and patch directory. Separate branches normally use separate
profiles.

Initialize the profile config:

```console
just config
```

On first use, `just config` selects a config in this order:

1. `linux/.config`;
2. `/proc/config.gz`;
3. the architecture default config.

To deliberately start from the running kernel's config instead:

```console
just config-running
```

A previous profile config is saved as `.config.before-running`. Inspect or
change required symbols without the `CONFIG_` prefix:

```console
just config-state <SYMBOL>
just config-enable <SYMBOL>
just config-module <SYMBOL>
just config-disable <SYMBOL>
```

Use `y` for code that must be built in and `m` for a reloadable module. Run
`just config` again after a rebase or a substantial kernel-version change so
`olddefconfig` can resolve new Kconfig symbols.

**Continue only when:** `just info` shows the intended profile and all options
needed to compile the changed code are enabled appropriately.

### 5. Make one focused source change

Edit only files under `linux/`. Follow the nearest code, subsystem rules,
`linux/Documentation/process/coding-style.rst`, and
`linux/Documentation/process/submitting-patches.rst`.

Inspect the change frequently:

```console
git -C linux status --short
git -C linux diff --check
git -C linux diff --stat
git -C linux diff
```

Keep generated files out of the commit. Keep unrelated refactoring and fixes
out of the series. If the series needs multiple commits, each commit should be
reviewable and buildable in sequence.

**Continue only when:** the diff contains only the intended source and
documentation changes, with no whitespace errors.

### 6. Run the smallest useful build first

For one changed translation unit, build its Kbuild target even if its Kconfig
option is disabled in the profile:

```console
just target drivers/subsystem/example.o
just target-check drivers/subsystem/example.o
```

`target-check` adds `W=1` and sparse analysis.

For an enabled module directory:

```console
just module drivers/subsystem
just module-check drivers/subsystem
just module-llvm drivers/subsystem
```

For several affected module directories:

```console
just validate \
  drivers/subsystem-one \
  drivers/subsystem-two
```

For several individual objects:

```console
just validate-targets \
  drivers/subsystem-one/core.o \
  drivers/subsystem-two/device.o
```

The `validate*` commands run `git diff --check`, checkpatch, warning-enabled
builds, and sparse as applicable.

**Continue only when:** every changed object or module has passed a focused
build and relevant static checks.

### 7. Build the kernel and run broad validation

Check the complete working diff:

```console
just checkpatch
just validate
```

Then build the configured kernel normally:

```console
just build
```

Optionally verify Clang/LLVM compatibility:

```console
just build-llvm
```

Control parallelism or pass extra Make variables when needed:

```console
JOBS=16 just build
just build W=1
just build KCFLAGS=-Werror
```

#### Optional: build and boot the kernel on NixOS

When the patch needs NixOS integration or runtime testing, build the same
active profile as a Nix kernel derivation:

```console
just nix-kernel
```

For a host flake that imports this project's NixOS module, optionally build a
complete host generation without activating it:

```console
just nixos build /path/to/host-flake <host>
```

To test the kernel on the host, install the generation as the next boot target
and reboot:

```console
just nixos boot /path/to/host-flake <host>
sudo reboot
```

After reboot, verify the actual kernel and run the regression test:

```console
uname -r
readlink /run/booted-system/kernel
nh os info
modinfo <module-name>
sudo modprobe <module-name>
journalctl -k -b
```

Keep a known-good bootloader generation until testing is complete. Secure Boot
systems also need the host's normal kernel-signing workflow. The one-time host
flake setup is documented in the Nix and NixOS command reference below.

Run the tests appropriate to the subsystem: KUnit, selftests, device-tree
schema checks, filesystem tests, networking tests, or a hardware regression
test. A full build does not replace subsystem-specific testing.

**Continue only when:** focused checks, the appropriate full build, and
relevant subsystem tests pass. If NixOS testing was selected, its build and
runtime test must pass too. Record the exact commands and results for the
commit message or cover letter.

### 8. Create and inspect the kernel commit

Review the final unstaged/staged diff, then commit with a sign-off:

```console
git -C linux diff --check
git -C linux diff
git -C linux add <paths>
git -C linux diff --cached --check
git -C linux diff --cached
git -C linux commit -s
```

Use a subsystem-oriented subject, an imperative lowercase summary with no
trailing period, and a body that explains:

- the problem and its user-visible effect;
- why it happens;
- how the change fixes it;
- how the change was tested.

Inspect the stored commit rather than relying on the working diff:

```console
git -C linux show --check --stat HEAD
git -C linux show --format=fuller --no-ext-diff HEAD
just checkpatch-commit HEAD
```

Repeat Steps 5–8 for each additional logical commit.

**Continue only when:** every commit has the intended author, subject, message,
`Signed-off-by:` trailer, diff, and ordering.

### 9. Validate the complete b4 series

Inspect b4's tracked range and validate all commits:

```console
(cd linux && b4 prep --show-info)
just checkpatch-commit <base-revision>..HEAD
(cd linux && b4 prep --check)
```

For a multi-patch series, edit the cover letter:

```console
(cd linux && b4 prep --edit-cover)
```

Populate candidate recipients, then review them manually:

```console
(cd linux && b4 prep --auto-to-cc)
(cd linux && b4 prep --edit-cover)
```

`--auto-to-cc` is a starting point, not a substitute for checking the relevant
maintainer file, mailing lists, and recent subsystem practice.

**Continue only when:** b4's series check passes and the cover letter,
recipients, patch order, and revision are correct.

### 10. Export and review exactly what will be sent

Confirm the profile-specific patch destination:

```console
just info
mkdir -p patches/<profile>
(cd linux && b4 prep --format-patch ../patches/<profile>)
```

Read every exported file and check each patch, for example:

```console
just checkpatch-file patches/<profile>/0001-description.patch
```

Finally, inspect b4's complete outgoing messages without contacting recipients:

```console
(cd linux && b4 prep --check)
(cd linux && b4 send --dry-run)
```

For easier inspection, write the raw outgoing messages to a temporary
directory:

```console
(cd linux && b4 send --output-dir /tmp/<series-name>-send)
```

**Stop here for review unless sending was explicitly intended.** A successful
build does not prove that commit messages, recipients, trailers, or the cover
letter are correct.

### 11. Send the series

Only after reviewing the dry run:

```console
(cd linux && b4 send)
```

Keep the branch and b4 metadata after sending. They are needed for replies and
new revisions.

### 12. Prepare a revised series

Apply review feedback by amending or rebasing commits on the same managed
branch. Rerun the focused checks, full validation, and tests affected by the
changes. Update the cover letter with a `Changes in vN` summary, then compare
the new series with the previously sent revision:

```console
(cd linux && b4 prep --compare-to v1)
(cd linux && b4 prep --check)
(cd linux && b4 send --dry-run)
(cd linux && b4 send)
```

Replace `v1` with the revision being compared. b4 records the sent revision and
manages the reroll number; do not manually add revision counters to commit
subjects.

## Part 2: Command reference

This section lists every command exposed by this repository's `justfile`, then
the supporting Git and b4 commands used above. Run `just --list` to see the
live recipe list.

### Environment and inspection commands

| Command | Description |
| --- | --- |
| `devenv shell` | Enter the development shell with kernel tools and build dependencies. |
| `direnv allow` | Trust `.envrc` and enable automatic shell activation. |
| `direnv reload` | Reload the environment after Devenv configuration changes. |
| `just` | Run the default recipe, which lists all available recipes. |
| `just --list` | List every `just` recipe and its short description. |
| `just shell` | Enter the Devenv shell through the repository recipe. |
| `just info` | Show the active Linux branch, profile, source view, build config, staging path, and patch path. |
| `just source-view` | Synchronize tracked and non-ignored Linux files into `.kernel-source/`; normally runs automatically as a dependency. |

### Configuration commands

Kconfig arguments use the symbol name without `CONFIG_`.

| Command | Description |
| --- | --- |
| `just config` | Initialize the profile config if needed and run `olddefconfig`. |
| `just config-running` | Replace the profile config with the running kernel's config, backing up an existing config first. |
| `just config-source` | Replace the profile config with `linux/.config`, then run `olddefconfig`. |
| `just menuconfig` | Open interactive Kconfig for the active profile. |
| `just config-enable SYMBOL` | Set `CONFIG_SYMBOL=y`, then resolve dependencies with `olddefconfig`. |
| `just config-module SYMBOL` | Set `CONFIG_SYMBOL=m`, then resolve dependencies with `olddefconfig`. |
| `just config-disable SYMBOL` | Disable `CONFIG_SYMBOL`, then run `olddefconfig`. |
| `just config-state SYMBOL` | Print `y`, `m`, `n`, or `undef` for a symbol. |
| `just prepare` | Run `modules_prepare` for in-tree or external module builds. |
| `just symvers-source` | Copy `linux/Module.symvers` into the active build profile. Use only when it is known to match the branch and config. |

### Build commands

Additional arguments after a recipe are passed to Make where indicated.

| Command | Description |
| --- | --- |
| `just target TARGET [MAKE_ARGS...]` | Build one Kbuild target, such as an object, image, or test target. |
| `just target-check TARGET [MAKE_ARGS...]` | Build one target with `W=1`, then run sparse and fail on diagnostics. |
| `just module PATH [MAKE_ARGS...]` | Build modules in an in-tree directory or absolute external-module directory. |
| `just module-check PATH [MAKE_ARGS...]` | Build a module directory with `W=1`, then run sparse and fail on diagnostics. |
| `just module-llvm PATH [MAKE_ARGS...]` | Build a module directory with Clang/LLVM. |
| `just build [MAKE_ARGS...]` | Incrementally build the complete configured kernel with GCC. |
| `just build-llvm [MAKE_ARGS...]` | Incrementally build the complete configured kernel with Clang/LLVM. |
| `JOBS=N just build` | Override the default parallel job count returned by `nproc`. |
| `just stage` | Build and install kernel, modules, headers, maps, and config under `stage/<profile>/`; does not install into the host. |

External modules need a compatible `Module.symvers`. A complete profile build
creates one. Never reuse one from a different branch or config merely because
the module compiles.

### Validation commands

| Command | Description |
| --- | --- |
| `just checkpatch` | Run strict checkpatch on all staged and unstaged kernel changes relative to `HEAD`. |
| `just checkpatch-commit [REVISION]` | Run strict checkpatch on one commit or range; defaults to `HEAD`. |
| `just checkpatch-file PATCH` | Run strict checkpatch on an exported patch file. |
| `just validate [MODULE_PATH...]` | Run `git diff --check`, checkpatch, and `module-check` for each supplied directory. With no paths, validate only the diff and checkpatch. |
| `just validate-targets [TARGET...]` | Run `git diff --check`, checkpatch, and `target-check` for each supplied Kbuild target. |
| `git -C linux diff --check` | Detect whitespace errors in uncommitted changes. |
| `git -C linux show --check HEAD` | Detect whitespace errors stored in the latest commit. |

Checkpatch and sparse are useful review tools, not proofs of correctness. Run
the tests required by the changed subsystem.

### Patch export commands

The b4 commands are preferred for a b4-managed submission. The two `just`
export recipes are available for simple local exports and do not use b4's
tracked series metadata.

| Command | Description |
| --- | --- |
| `just patch [COMMIT]` | Export one commit, default `HEAD`, with `git format-patch` into `patches/<profile>/`. |
| `just patch-series [BASE]` | Export `BASE..HEAD`, default `origin/master..HEAD`, into `patches/<profile>/`. Supply the base explicitly when the default is not correct. |
| `(cd linux && b4 prep --format-patch ../patches/<profile>)` | Export the complete b4-tracked series, including series metadata. |

### Nix and NixOS commands

The `just nixos` recipes invoke `nh os`, which provides structured build output,
package diffs, and clearer errors while handling privilege elevation for
activation.

| Command | Description |
| --- | --- |
| `just nix-kernel` | Build the synchronized source and active config as a Nix kernel derivation, linked at `result-kernel-<profile>`. |
| `just nixos build HOST_FLAKE HOST` | Build a complete host generation without activating it. |
| `just nixos test HOST_FLAKE HOST` | Temporarily activate userspace from the generation; it cannot replace the running kernel. |
| `just nixos boot HOST_FLAKE HOST` | Install the generation as the next boot target; reboot is required to run the kernel. |
| `just nixos switch HOST_FLAKE HOST` | Activate userspace and make the generation the boot default; reboot is still required to run the new kernel. |
| `nix flake update kernel-dev` | Update the host flake lock entry after adding or changing the project input. |

#### One-time host flake integration

Add the project as an input and import its module:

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

Update that input after changing its definition:

```console
nix flake update kernel-dev
```

Normal edits and branch switches under `linux/` do not require a host lock-file
update. Do not also apply the same source patch through
`boot.kernelPatches`. Reconcile any other explicit `boot.kernelPackages`
assignment in the host config.

On EFI systems, verify `just config-state EFI_STUB` prints `y` before a NixOS
build. Enable it with `just config-enable EFI_STUB` if the selected base config
omitted it.

### Cleanup commands

These commands remove generated output, not Linux commits or source edits.

| Command | Description |
| --- | --- |
| `just clean` | Remove only the active profile's build, stage, and Nix result. This is the normal cleanup command. |
| `just clean-source-view` | Remove `.kernel-source/` and its manifest; the next build recreates them. |
| `just clean-all` | Remove generated build and staging output for **every** profile, the shared source view, and all kernel result links. Use deliberately. |

### Git commands used for patch work

All kernel Git commands must target the separate `linux/` checkout.

| Command | Description |
| --- | --- |
| `git -C linux status --short --branch` | Show the current branch, upstream, staged files, and unstaged files. |
| `git -C linux fetch REMOTE` | Update remote-tracking refs without changing the working tree. |
| `git -C linux switch BRANCH` | Switch to an existing branch. Refuses when unsafe changes would be overwritten. |
| `git -C linux diff` | Review unstaged changes. |
| `git -C linux diff --cached` | Review changes staged for the next commit. |
| `git -C linux diff --stat` | Show a compact file/change summary. |
| `git -C linux diff --check` | Check uncommitted changes for whitespace errors. |
| `git -C linux add PATH...` | Stage only the named paths. |
| `git -C linux commit -s` | Create a commit and add the author's `Signed-off-by:` trailer. |
| `git -C linux show --check --stat REVISION` | Inspect a stored commit and check it for whitespace errors. |
| `git -C linux log --oneline --decorate -5` | Inspect recent history and branch labels. |
| `git -C linux log --format=full BASE..HEAD` | Review complete commit messages and trailers in a series. |
| `git -C linux apply --check PATCH` | Check whether a local patch applies without changing files. |
| `git -C linux apply PATCH` | Apply a local patch as uncommitted changes. |

Do not use destructive cleanup, history rewrites, commits, pushes, branch
creation, or worktrees unless they are intentional for the current task.

### b4 commands used for patch work

Run b4 from `linux/`, shown here with a subshell so the project-root working
directory is restored automatically.

| Command | Description |
| --- | --- |
| `(cd linux && b4 prep --new NAME --fork-point BASE)` | Create a new managed series branch at the verified base. |
| `(cd linux && b4 prep --enroll BASE)` | Enroll the current ordinary branch as a managed series using an explicit base. |
| `(cd linux && b4 prep --show-info)` | Show tracked series metadata, including the commit range and fork point. |
| `(cd linux && b4 prep --show-revision)` | Print the current series revision. |
| `(cd linux && b4 prep --edit-cover)` | Edit the series cover letter in the configured editor. |
| `(cd linux && b4 prep --auto-to-cc)` | Add candidate `To:` and `Cc:` cover-letter trailers from maintainer data. Review the result. |
| `(cd linux && b4 prep --check)` | Run b4's checks on the assembled series. |
| `(cd linux && b4 prep --format-patch OUTPUT_DIR)` | Export the tracked series as patch files. |
| `(cd linux && b4 prep --compare-to vN)` | Show a range diff against a previously sent revision. |
| `(cd linux && b4 send --dry-run)` | Render outgoing messages to standard output without sending. |
| `(cd linux && b4 send --output-dir DIR)` | Write outgoing messages to a directory without sending. |
| `(cd linux && b4 send)` | Send the checked series to its configured recipients. |
| `(cd linux && b4 shazam --check MESSAGE_ID)` | Download a public-inbox series, run checks, and apply it as commits. |
| `(cd linux && b4 shazam --check --use-version N MESSAGE_ID)` | Apply a specific revision from a thread containing multiple versions. |
| `(cd linux && b4 shazam --check --use-local-mbox PATH)` | Check and apply a local patch or mbox as commits. |

#### Applying an incoming series safely

For a public-inbox thread:

```console
git -C linux status --short
git -C linux switch <target-branch>
(cd linux && b4 shazam --check <message-id>)
git -C linux status --short
git -C linux log --oneline --decorate -5
git -C linux show --check --stat HEAD
```

For a local patch or mbox, resolve its path before entering `linux/`:

```console
PATCH=$(realpath patches/<source-profile>/0001-description.patch)
(cd linux && b4 shazam --check --use-local-mbox "$PATCH")
```

If the patch is wanted only as an uncommitted diff:

```console
git -C linux apply --check "$PATCH"
git -C linux apply "$PATCH"
```

The target branch has its own profile. After applying, run `just info`,
`just config`, relevant focused checks, and `just build`.

### Runtime inspection commands

| Command | Description |
| --- | --- |
| `uname -r` | Print the release of the currently running kernel. |
| `readlink /run/booted-system/kernel` | Show the kernel store path from the booted NixOS generation. |
| `nh os info` | List NixOS generations, including their kernel versions and configuration revisions. |
| `modinfo MODULE` | Show module filename, version, aliases, parameters, and metadata. |
| `sudo modprobe MODULE` | Load a module and its dependencies. |
| `sudo modprobe -r MODULE` | Unload a module when the driver and hardware can safely be detached. |
| `dmesg | tail -100` | Show recent kernel-ring-buffer messages. Access may require root. |
| `journalctl -k -b` | Show kernel messages from the current boot. |

### Environment overrides

The default branch-derived paths are safest. If an override is needed, set it
for the command and verify the result with `just info` before a long build.

| Variable | Description |
| --- | --- |
| `KERNEL_SRC` | Editable Linux checkout; defaults to `linux/`. |
| `KERNEL_BUILD_PROFILE` | Explicit profile name instead of the branch-derived name. |
| `KERNEL_BUILD_SOURCE` | Shared generated source-view path. |
| `KERNEL_BUILD_ROOT` | Parent directory for per-profile build output. |
| `KBUILD_OUTPUT` | Explicit Kbuild output directory, bypassing the profile default. |
| `KERNEL_CONFIG` | Explicit kernel config path. |
| `KERNEL_STAGE` | Explicit staging path. |
| `KERNEL_PATCH_DIR` | Explicit patch-export path. |
| `KERNEL_FLAKE_INPUT` | Host-flake input name; defaults to `kernel-dev`. |
| `JOBS` | Parallel Make job count; defaults to `nproc`. |
| `CHECKPATCH_CODESPELL` | Path to a codespell dictionary used by checkpatch when set to an existing file. |

Example:

```console
KERNEL_BUILD_PROFILE=test-profile JOBS=16 just info
KERNEL_BUILD_PROFILE=test-profile JOBS=16 just build
```

### Switching between series

Before switching, preserve or intentionally discard all source changes:

```console
git -C linux status --short
git -C linux switch <another-b4-branch>
(cd linux && b4 prep --show-revision)
just info
just config
```

The branch-specific config and incremental output are reused. The shared source
view is synchronized to the newly selected branch by the next recipe.
