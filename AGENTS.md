# Repository Guidelines

- Keep configuration generic: describe capabilities and toolchains rather than specific external projects or organizations.
- Run `gmake fix` (or `make fix`) and `gmake check` (or `make check`) after editing Nix files or shell scripts.
- Pin GitHub Actions to full commit SHAs with trailing version comments.
- Keep `pkgs/*.nix` multi-arch for both `aarch64-linux` and `x86_64-linux` with verified SRI `sha256-...` hashes.
- Use `git commit -s` (Developer Certificate of Origin sign-off) for commits.
- Never commit secrets, Wi-Fi credentials, tokens, or generated `build/` / `result*` artifacts.
