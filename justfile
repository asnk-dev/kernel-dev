set shell := ["bash", "-euo", "pipefail", "-c"]

export TMPDIR := "/tmp"

root := justfile_directory()
kernel_source := env("KERNEL_SRC", root + "/linux")
profile := env("KERNEL_BUILD_PROFILE", `source="${KERNEL_SRC:-linux}"; branch=$(git -C "$source" symbolic-ref --short -q HEAD || true); if [ -z "$branch" ]; then branch="detached-$(git -C "$source" rev-parse --short HEAD)"; fi; printf '%s' "$branch" | sed 's,/,__,g; s,[^A-Za-z0-9._-],-,g'`)
build_source := env("KERNEL_BUILD_SOURCE", root + "/.kernel-source")
source_manifest := root + "/.kernel-source-manifest"
build_root := env("KERNEL_BUILD_ROOT", root + "/build")
build_dir := env("KBUILD_OUTPUT", build_root + "/" + profile)
kernel_config := env("KERNEL_CONFIG", build_dir + "/.config")
stage_dir := env("KERNEL_STAGE", root + "/stage/" + profile)
patch_dir := env("KERNEL_PATCH_DIR", root + "/patches/" + profile)
result_link := root + "/result-kernel-" + profile
flake_input := env("KERNEL_FLAKE_INPUT", "kernel-dev")
jobs := env("JOBS", `nproc`)

# List available kernel workflows.
default:
    @just --list

# Show the current source branch and its isolated output paths.
info:
    @printf 'branch:       %s\nprofile:      %s\nsource:       %s\nsource view:  %s\nbuild:        %s\nconfig:       %s\nstage:        %s\npatches:      %s\n' \
      "$(git -C "{{ kernel_source }}" symbolic-ref --short -q HEAD || git -C "{{ kernel_source }}" rev-parse --short HEAD)" \
      "{{ profile }}" "{{ kernel_source }}" "{{ build_source }}" "{{ build_dir }}" \
      "{{ kernel_config }}" "{{ stage_dir }}" "{{ patch_dir }}"

# Enter the Devenv-provided kernel development environment.
shell:
    devenv shell

# Sync tracked/non-ignored files from the current branch into a clean source view.
source-view:
    @test -f "{{ kernel_source }}/Makefile" || { echo "Missing kernel source: {{ kernel_source }}" >&2; exit 1; }
    @mkdir -p "{{ build_root }}"; \
      manifest="$(mktemp)"; trap 'rm -f "$manifest"' EXIT; \
      while IFS= read -r -d '' path; do \
        if [[ -e "{{ kernel_source }}/$path" || -L "{{ kernel_source }}/$path" ]]; then printf '%s\0' "$path"; fi; \
      done < <(git -C "{{ kernel_source }}" ls-files -z --cached --others --exclude-standard) > "$manifest"; \
      if [[ ! -f "{{ source_manifest }}" ]]; then rm -rf "{{ build_source }}"; fi; \
      mkdir -p "{{ build_source }}"; \
      if [[ -f "{{ source_manifest }}" ]]; then \
        comm -z -23 "{{ source_manifest }}" "$manifest" | while IFS= read -r -d '' path; do rm -f -- "{{ build_source }}/$path"; done; \
      fi; \
      rsync -a --from0 --files-from="$manifest" "{{ kernel_source }}/" "{{ build_source }}/"; \
      cp "$manifest" "{{ source_manifest }}"

# Initialize/update this branch profile's out-of-tree configuration.
config: source-view
    mkdir -p "{{ build_dir }}" "$(dirname "{{ kernel_config }}")"
    if [[ ! -f "{{ kernel_config }}" ]]; then \
      if [[ -f "{{ kernel_source }}/.config" ]]; then \
        install -m 0644 "{{ kernel_source }}/.config" "{{ kernel_config }}"; \
      elif [[ -r /proc/config.gz ]]; then \
        gzip -cd /proc/config.gz > "{{ kernel_config }}"; \
      else \
        make -C "{{ build_source }}" O="{{ build_dir }}" defconfig; \
      fi; \
    fi
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Replace this profile's config with linux/.config.
config-source: source-view
    @test -f "{{ kernel_source }}/.config" || { echo "{{ kernel_source }}/.config does not exist" >&2; exit 1; }
    mkdir -p "{{ build_dir }}" "$(dirname "{{ kernel_config }}")"
    install -m 0644 "{{ kernel_source }}/.config" "{{ kernel_config }}"
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Copy an existing in-tree Module.symvers after confirming it matches this branch/config.
symvers-source:
    @test -f "{{ kernel_source }}/Module.symvers" || { echo "{{ kernel_source }}/Module.symvers does not exist" >&2; exit 1; }
    mkdir -p "{{ build_dir }}"
    install -m 0644 "{{ kernel_source }}/Module.symvers" "{{ build_dir }}/Module.symvers"

# Replace this profile's config with the running system kernel config.
config-running: source-view
    @mkdir -p "{{ build_dir }}" "$(dirname "{{ kernel_config }}")"; \
      if [[ -f "{{ kernel_config }}" ]]; then cp -a "{{ kernel_config }}" "{{ kernel_config }}.before-running"; fi; \
      release="$(uname -r)"; \
      if [[ -r /proc/config.gz ]]; then \
        gzip -cd /proc/config.gz > "{{ kernel_config }}"; \
      elif [[ -r "/boot/config-$release" ]]; then \
        install -m 0644 "/boot/config-$release" "{{ kernel_config }}"; \
      elif [[ -r "/lib/modules/$release/build/.config" ]]; then \
        install -m 0644 "/lib/modules/$release/build/.config" "{{ kernel_config }}"; \
      elif [[ -r "/run/current-system/kernel-modules/lib/modules/$release/build/.config" ]]; then \
        install -m 0644 "/run/current-system/kernel-modules/lib/modules/$release/build/.config" "{{ kernel_config }}"; \
      else \
        echo "Could not find the running kernel config for $release" >&2; exit 1; \
      fi
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Configure this branch profile interactively.
menuconfig: config
    make -C "{{ build_source }}" O="{{ build_dir }}" menuconfig

# Enable a Kconfig symbol in this branch profile.
config-enable symbol: config
    "{{ build_source }}/scripts/config" --file "{{ kernel_config }}" --enable "{{ symbol }}"
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Set a Kconfig symbol to module in this branch profile.
config-module symbol: config
    "{{ build_source }}/scripts/config" --file "{{ kernel_config }}" --module "{{ symbol }}"
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Disable a Kconfig symbol in this branch profile.
config-disable symbol: config
    "{{ build_source }}/scripts/config" --file "{{ kernel_config }}" --disable "{{ symbol }}"
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Print a Kconfig symbol's state (y, m, n, or undef).
config-state symbol: config
    @"{{ build_source }}/scripts/config" --file "{{ kernel_config }}" --state "{{ symbol }}"

# Prepare generated headers for in-tree or external module builds.
prepare: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" modules_prepare

# Incrementally build the complete kernel with GCC.
build *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" all {{ make_args }}

# Incrementally build the complete kernel with Clang/LLVM.
build-llvm *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" LLVM=1 all {{ make_args }}

# Build any Kbuild target, such as a specific object, image, or test target.
target kernel_target *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" "{{ kernel_target }}" {{ make_args }}

# Build one target with W=1 and fail on sparse diagnostics.
target-check kernel_target *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" W=1 "{{ kernel_target }}" {{ make_args }}
    @log="$(mktemp)"; trap 'rm -f "$log"' EXIT; \
      make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" C=2 CHECK=sparse "{{ kernel_target }}" {{ make_args }} 2>&1 | tee "$log"; \
      if grep -Eq '(^|[[:space:]])(warning|error):|specified, but .* is not available or not up to date' "$log"; then echo "sparse reported diagnostics" >&2; exit 1; fi

# Require symbol data from a complete build before linking modules.
_require-symvers:
    @test -s "{{ build_dir }}/Module.symvers" || { \
      echo "Missing {{ build_dir }}/Module.symvers." >&2; \
      echo "Run 'just build' for this branch profile before a module recipe." >&2; \
      echo "The modules_prepare target does not generate kernel symbol data." >&2; \
      exit 1; \
    }

# Build modules under any in-tree directory or an external module directory.
module module_path *make_args: prepare _require-symvers
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" M="{{ module_path }}" modules {{ make_args }}

# Build modules with Clang/LLVM.
module-llvm module_path *make_args: prepare _require-symvers
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" LLVM=1 M="{{ module_path }}" modules {{ make_args }}

# Build a module directory with W=1 and fail on sparse diagnostics.
module-check module_path *make_args: prepare _require-symvers
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" W=1 M="{{ module_path }}" modules {{ make_args }}
    @log="$(mktemp)"; trap 'rm -f "$log"' EXIT; \
      make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" C=2 CHECK=sparse M="{{ module_path }}" modules {{ make_args }} 2>&1 | tee "$log"; \
      if grep -Eq '(^|[[:space:]])(warning|error):|specified, but .* is not available or not up to date' "$log"; then echo "sparse reported diagnostics" >&2; exit 1; fi

# Check all staged and unstaged changes relative to HEAD.
checkpatch:
    @tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT; \
      git -C "{{ kernel_source }}" diff --binary --no-ext-diff HEAD > "$tmp"; \
      if [[ ! -s "$tmp" ]]; then echo "No kernel changes relative to HEAD."; exit 0; fi; \
      args=(--strict); \
      if [[ -n "${CHECKPATCH_CODESPELL:-}" && -f "${CHECKPATCH_CODESPELL}" ]]; then args+=(--codespell --codespellfile "${CHECKPATCH_CODESPELL}"); fi; \
      cd "{{ kernel_source }}"; scripts/checkpatch.pl "${args[@]}" - < "$tmp"

# Check one commit or revision range.
checkpatch-commit revision="HEAD":
    @args=(--strict); \
      if [[ -n "${CHECKPATCH_CODESPELL:-}" && -f "${CHECKPATCH_CODESPELL}" ]]; then args+=(--codespell --codespellfile "${CHECKPATCH_CODESPELL}"); fi; \
      cd "{{ kernel_source }}"; scripts/checkpatch.pl "${args[@]}" --git "{{ revision }}"

# Check an exported patch file.
checkpatch-file patch:
    @patch="$(realpath "{{ patch }}")"; args=(--strict); \
      if [[ -n "${CHECKPATCH_CODESPELL:-}" && -f "${CHECKPATCH_CODESPELL}" ]]; then args+=(--codespell --codespellfile "${CHECKPATCH_CODESPELL}"); fi; \
      cd "{{ kernel_source }}"; scripts/checkpatch.pl "${args[@]}" "$patch"

# Validate the working diff, then check zero or more affected module directories.
validate *module_paths:
    git -C "{{ kernel_source }}" diff --check HEAD
    just --justfile "{{ root }}/justfile" checkpatch
    @modules=({{ module_paths }}); for module_path in "${modules[@]}"; do just --justfile "{{ root }}/justfile" module-check "$module_path"; done

# Validate the working diff, then check zero or more individual Kbuild targets.
validate-targets *kernel_targets:
    git -C "{{ kernel_source }}" diff --check HEAD
    just --justfile "{{ root }}/justfile" checkpatch
    @targets=({{ kernel_targets }}); for kernel_target in "${targets[@]}"; do just --justfile "{{ root }}/justfile" target-check "$kernel_target"; done

# Export one commit as a patch under patches/<branch-profile>/.
patch commit="HEAD":
    mkdir -p "{{ patch_dir }}"
    git -C "{{ kernel_source }}" format-patch -1 "{{ commit }}" -o "{{ patch_dir }}"

# Export the commits in BASE..HEAD under patches/<branch-profile>/.
patch-series base="origin/master":
    mkdir -p "{{ patch_dir }}"
    git -C "{{ kernel_source }}" format-patch "{{ base }}..HEAD" -o "{{ patch_dir }}"

# Stage this profile's kernel, modules, headers, and config without installing.
stage: build
    rm -rf "{{ stage_dir }}"
    mkdir -p "{{ stage_dir }}/boot"
    make -C "{{ build_source }}" O="{{ build_dir }}" INSTALL_MOD_PATH="{{ stage_dir }}" modules_install
    make -C "{{ build_source }}" O="{{ build_dir }}" INSTALL_HDR_PATH="{{ stage_dir }}/usr" headers_install
    install -m 0644 "{{ kernel_config }}" "{{ stage_dir }}/boot/kernel-config"
    install -m 0644 "{{ build_dir }}/System.map" "{{ stage_dir }}/boot/System.map"
    if [[ -f "{{ build_dir }}/arch/x86/boot/bzImage" ]]; then install -m 0644 "{{ build_dir }}/arch/x86/boot/bzImage" "{{ stage_dir }}/boot/bzImage"; fi
    if [[ -f "{{ build_dir }}/arch/arm64/boot/Image" ]]; then install -m 0644 "{{ build_dir }}/arch/arm64/boot/Image" "{{ stage_dir }}/boot/Image"; fi

# Build this branch profile as a Nix kernel derivation.
nix-kernel: config
    KERNEL_SRC="{{ build_source }}" KERNEL_CONFIG="{{ kernel_config }}" nix build --impure "git+file://{{ root }}#kernel" --out-link "{{ result_link }}"

# Run nh against ../flake (override with KERNEL_HOST_FLAKE/KERNEL_HOST or arguments).
# The selected host must import the kernel-dev module and set kernelDev.enable = true.
nixos action="build" host_flake=(env("KERNEL_HOST_FLAKE", root + "/../flake")) host=(env("KERNEL_HOST", `hostname`)): config
    @case "{{ action }}" in build|test|boot|switch) ;; *) echo "action must be build, test, boot, or switch" >&2; exit 2;; esac
    KERNEL_SRC="{{ build_source }}" KERNEL_CONFIG="{{ kernel_config }}" nh os "{{ action }}" --impure --no-write-lock-file --override-input "{{ flake_input }}" "git+file://{{ root }}" --hostname "{{ host }}" "{{ host_flake }}"

# Remove only the current branch profile's build/staging/Nix outputs.
clean:
    rm -rf "{{ build_dir }}" "{{ stage_dir }}" "{{ result_link }}"

# Remove the shared clean source view; it will be recreated on the next build.
clean-source-view:
    rm -rf "{{ build_source }}" "{{ source_manifest }}"

# Remove every branch profile's generated build, staging, and source-view output.
clean-all:
    rm -rf "{{ build_root }}" "{{ root }}/stage" "{{ build_source }}" "{{ source_manifest }}" "{{ root }}/result-kernel" "{{ root }}"/result-kernel-*
