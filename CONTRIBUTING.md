# Contributing

Issues and focused pull requests are welcome. Please keep observed behavior,
decompiled-code conclusions, and hypotheses clearly separated.

## Pull request & commit style

Pull requests are **squash-merged** into `main` using the PR title as the commit
message. Title every PR using [Conventional Commits](https://www.conventionalcommits.org/):

```text
<type>(<optional-scope>): <short imperative summary>
```

Allowed types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`,
`build`, `ci`, `chore`, `revert` (append `!` before `:` for breaking changes).
Examples: `feat(android): add Coroutines facade`, `fix: guard revoked Bluetooth permission`,
`build: upgrade to AGP 9.1`. Keep titles under 100 characters.

## Verification

On a development machine or GitHub-hosted CI, before opening a pull request, run:

```bash
./tool/check.sh
```

This runs Dart analysis/tests, an Android debug build, native JVM tests, and a
publication dry-run. Android builds/tests require a JDK; the script can use
Android Studio's bundled JDK at its standard macOS location. Publication
validation expects a clean Git state. Use synthetic protobuf fixtures, never
captured private device-info bodies, in decoder tests.

Device-facing changes should include the Android version, Air firmware version,
whether Google Health remained functional afterward, and sanitized logs. Never
commit account tokens, Bluetooth addresses, device identifiers, pairing keys,
APK-extracted libraries, or private app data.

For demo UX, operation ownership and agent-driven experimentation, see the
[demo guide](doc/demo.md). Keep stable keys/action IDs and structured result
schemas covered by tests. Haptic integration tests require an explicit flag;
never turn a protocol success into a synthetic physical-delivery observation.
