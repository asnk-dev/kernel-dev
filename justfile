set shell := ["bash", "-euo", "pipefail", "-c"]

export TMPDIR := "/tmp"

root := justfile_directory()
kernel_source := env_var_or_default("KERNEL_SRC", root + "/linux")
build_source := env_var_or_default("KERNEL_BUILD_SOURCE", root + "/.kernel-source")
build_dir := env_var_or_default("KBUILD_OUTPUT", root + "/build")
kernel_config := env_var_or_default("KERNEL_CONFIG", build_dir + "/.config")
jobs := env_var_or_default("JOBS", `nproc`)

# List available kernel workflows.
default:
    @just --list

# Enter the reproducible kernel development environment.
shell:
    nix develop "path:{{ root }}"

# Sync tracked/non-ignored source files into a clean build view.
source-view:
    @test -f "{{ kernel_source }}/Makefile" || { echo "Missing kernel source: {{ kernel_source }}" >&2; exit 1; }
    @mkdir -p "{{ build_source }}" "{{ build_dir }}"; \
      manifest="$(mktemp)"; trap 'rm -f "$manifest"' EXIT; \
      while IFS= read -r -d '' path; do \
        if [[ -e "{{ kernel_source }}/$path" || -L "{{ kernel_source }}/$path" ]]; then printf '%s\0' "$path"; fi; \
      done < <(git -C "{{ kernel_source }}" ls-files -z --cached --others --exclude-standard) > "$manifest"; \
      old="{{ build_dir }}/.kernel-source-files"; \
      if [[ -f "$old" ]]; then \
        comm -z -23 "$old" "$manifest" | while IFS= read -r -d '' path; do rm -f -- "{{ build_source }}/$path"; done; \
      fi; \
      rsync -a --from0 --files-from="$manifest" "{{ kernel_source }}/" "{{ build_source }}/"; \
      cp "$manifest" "$old"

# Initialize/update the out-of-tree configuration without touching linux/.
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
    if [[ ! -f "{{ build_dir }}/Module.symvers" && -f "{{ kernel_source }}/Module.symvers" ]]; then \
      install -m 0644 "{{ kernel_source }}/Module.symvers" "{{ build_dir }}/Module.symvers"; \
    fi
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Replace the out-of-tree config with linux/.config, then update it.
config-source: source-view
    @test -f "{{ kernel_source }}/.config" || { echo "{{ kernel_source }}/.config does not exist" >&2; exit 1; }
    mkdir -p "{{ build_dir }}" "$(dirname "{{ kernel_config }}")"
    install -m 0644 "{{ kernel_source }}/.config" "{{ kernel_config }}"
    make -C "{{ build_source }}" O="{{ build_dir }}" olddefconfig

# Configure the kernel interactively; only build/.config is changed.
menuconfig: config
    make -C "{{ build_source }}" O="{{ build_dir }}" menuconfig

# Prepare generated headers for module builds.
prepare: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" modules_prepare

# Incrementally build the kernel with GCC. Extra arguments are passed to make.
build *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" all {{ make_args }}

# Incrementally build the kernel with Clang/LLVM.
build-llvm *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" LLVM=1 all {{ make_args }}

# Build a specific Kbuild target (for example: drivers/hwmon/asus-ec-sensors.o).
target kernel_target *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" "{{ kernel_target }}" {{ make_args }}

# Build one target with W=1, then run sparse over it.
target-check kernel_target *make_args: config
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" W=1 "{{ kernel_target }}" {{ make_args }}
    @log="$(mktemp)"; trap 'rm -f "$log"' EXIT; \
      make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" C=2 CHECK=sparse "{{ kernel_target }}" {{ make_args }} 2>&1 | tee "$log"; \
      if grep -Eq '(^|[[:space:]])(warning|error):|specified, but .* is not available or not up to date' "$log"; then echo "sparse reported diagnostics" >&2; exit 1; fi

# Build modules under an in-tree directory or an external module directory.
module module_path *make_args: prepare
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" M="{{ module_path }}" modules {{ make_args }}

# Build modules with Clang/LLVM.
module-llvm module_path *make_args: prepare
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" LLVM=1 M="{{ module_path }}" modules {{ make_args }}

# Rebuild modules with W=1 warnings and run sparse over every C file.
module-check module_path *make_args: prepare
    make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" W=1 M="{{ module_path }}" modules {{ make_args }}
    @log="$(mktemp)"; trap 'rm -f "$log"' EXIT; \
      make -C "{{ build_source }}" O="{{ build_dir }}" -j"{{ jobs }}" C=2 CHECK=sparse M="{{ module_path }}" modules {{ make_args }} 2>&1 | tee "$log"; \
      if grep -Eq '(^|[[:space:]])(warning|error):|specified, but .* is not available or not up to date' "$log"; then echo "sparse reported diagnostics" >&2; exit 1; fi

# Check all staged and unstaged changes relative to HEAD with checkpatch.
checkpatch:
    @tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT; \
      git -C "{{ kernel_source }}" diff --binary --no-ext-diff HEAD > "$tmp"; \
      if [[ ! -s "$tmp" ]]; then echo "No kernel changes relative to HEAD."; exit 0; fi; \
      args=(--strict); \
      if [[ -n "${CHECKPATCH_CODESPELL:-}" && -f "${CHECKPATCH_CODESPELL}" ]]; then \
        args+=(--codespell --codespellfile "${CHECKPATCH_CODESPELL}"); \
      fi; \
      cd "{{ kernel_source }}"; scripts/checkpatch.pl "${args[@]}" - < "$tmp"

# Check one commit or revision range with checkpatch.
checkpatch-commit revision="HEAD":
    @args=(--strict); \
      if [[ -n "${CHECKPATCH_CODESPELL:-}" && -f "${CHECKPATCH_CODESPELL}" ]]; then \
        args+=(--codespell --codespellfile "${CHECKPATCH_CODESPELL}"); \
      fi; \
      cd "{{ kernel_source }}"; scripts/checkpatch.pl "${args[@]}" --git "{{ revision }}"

# Check a patch file with checkpatch.
checkpatch-file patch:
    @patch="$(realpath "{{ patch }}")"; args=(--strict); \
      if [[ -n "${CHECKPATCH_CODESPELL:-}" && -f "${CHECKPATCH_CODESPELL}" ]]; then \
        args+=(--codespell --codespellfile "${CHECKPATCH_CODESPELL}"); \
      fi; \
      cd "{{ kernel_source }}"; scripts/checkpatch.pl "${args[@]}" "$patch"

# Run whitespace/checkpatch validation, optionally followed by module checks.
validate module_path="":
    git -C "{{ kernel_source }}" diff --check HEAD
    just --justfile "{{ root }}/justfile" checkpatch
    if [[ -n "{{ module_path }}" ]]; then just --justfile "{{ root }}/justfile" module-check "{{ module_path }}"; fi

# Stage kernel, modules, headers, and config under stage/ (never installs to /boot).
stage: build
    rm -rf "{{ root }}/stage"
    mkdir -p "{{ root }}/stage/boot"
    make -C "{{ build_source }}" O="{{ build_dir }}" INSTALL_MOD_PATH="{{ root }}/stage" modules_install
    make -C "{{ build_source }}" O="{{ build_dir }}" INSTALL_HDR_PATH="{{ root }}/stage/usr" headers_install
    install -m 0644 "{{ build_dir }}/.config" "{{ root }}/stage/boot/kernel-config"
    install -m 0644 "{{ build_dir }}/System.map" "{{ root }}/stage/boot/System.map"
    if [[ -f "{{ build_dir }}/arch/x86/boot/bzImage" ]]; then install -m 0644 "{{ build_dir }}/arch/x86/boot/bzImage" "{{ root }}/stage/boot/bzImage"; fi
    if [[ -f "{{ build_dir }}/arch/arm64/boot/Image" ]]; then install -m 0644 "{{ build_dir }}/arch/arm64/boot/Image" "{{ root }}/stage/boot/Image"; fi

# Build the edited source as a Nix kernel derivation (result-kernel symlink).
nix-kernel: config
    KERNEL_SRC="{{ build_source }}" KERNEL_CONFIG="{{ kernel_config }}" nix build --impure "path:{{ root }}#kernel" --out-link "{{ root }}/result-kernel"

# Run nixos-rebuild with the local-kernel NixOS module (build, test, boot, or switch).
nixos action host_flake host: config
    @case "{{ action }}" in build|test|boot|switch) ;; *) echo "action must be build, test, boot, or switch" >&2; exit 2;; esac
    KERNEL_SRC="{{ build_source }}" KERNEL_CONFIG="{{ kernel_config }}" sudo --preserve-env=KERNEL_SRC,KERNEL_CONFIG nixos-rebuild "{{ action }}" --impure --flake "{{ host_flake }}#{{ host }}"

# Remove only out-of-tree build/staging outputs.
clean:
    rm -rf "{{ build_source }}" "{{ build_dir }}" "{{ root }}/stage" "{{ root }}/result-kernel"
