# Agent Rules

## Repository Layout

- The top-level repository contains the development environment and project
  documentation.
- `linux/` is a separate Git checkout and is the Linux kernel source root.
- Run Git commands in the repository being changed. Top-level Git status and
  diffs do not report changes made in `linux/`.

## Scope and Safety

- Preserve unrelated user changes and keep edits within the requested scope.
- Inspect the status and diff of the affected repository before editing and
  before reporting completion.
- Do not stage, commit, push, merge, create branches or worktrees, rewrite
  history, or change remotes unless the user explicitly asks.
- Do not run destructive cleanup commands such as `git clean`, `git reset
  --hard`, or `make mrproper` without explicit approval.
- Avoid changing kernel configuration, generated build output, machine
  hardware, disks, or boot configuration unless directly required by the task.

## Linux Kernel Development

When editing files under `linux/`:

- Treat `linux/` as the kernel source root.
- Follow `linux/Documentation/process/coding-style.rst`, the nearest existing
  code, and any subsystem-specific documentation.
- Respect `linux/.editorconfig` and `linux/.clang-format`. Kernel C uses tabs
  for indentation with an 8-column tab width and prefers lines no longer than
  80 columns.
- Keep patches focused. Do not reformat unrelated code or run a formatter over
  an entire existing file; format only the lines changed by the patch.
- Use kernel APIs and types rather than userspace equivalents, and match the
  error-handling and locking patterns of the surrounding subsystem.
- Build the affected target and run relevant tests when practical. Check
  patches with `linux/scripts/checkpatch.pl` and address warnings that apply to
  the new changes.
- Follow `linux/Documentation/process/submitting-patches.rst` for patches
  intended for submission. Add a `Signed-off-by:` trailer only when preparing
  a commit or patch for submission.

## Git Conventions

- Top-level repository commit messages follow Conventional Commits:
  `type(scope): subject`. Use a concise scope such as `agents`, `docs`, or
  `tooling`.
- Kernel commits use the subsystem-oriented subject and trailer conventions in
  `linux/Documentation/process/submitting-patches.rst`; do not impose
  Conventional Commits on `linux/`.
- When explicitly asked to create a commit, use `git commit -s` so the
  `Signed-off-by:` trailer is present.
- Use a lowercase imperative subject with no trailing period.
- Never add a `Co-authored-by:` trailer.
