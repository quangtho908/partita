# Contributing to Kafka Manager

Thanks for your interest in improving Kafka Manager. Bug reports, fixes and small improvements are welcome.

## Requirements

- macOS 14 or later.
- Xcode or a Swift 6 toolchain.
- Docker or another way to run a Kafka broker, only if you want to run the integration tests.

## Setup

```sh
git clone https://github.com/quangtho908/kafka-manager-mac.git && cd kafka-manager-mac
scripts/dev.sh deps    # build vendored static librdkafka + OpenSSL once (git-ignored vendor/)
scripts/dev.sh build   # compile
scripts/dev.sh test    # unit tests
scripts/dev.sh run     # launch the app
```

Without `vendor/` the app builds with demo data only, which is enough for most UI work. `scripts/dev.sh itest` runs
the integration tests and needs a broker; see [For developers](README.md#for-developers) in the README for the broker
address, the topics the tests create, and the demo environment variables.

## Coding expectations

The design documents are written in Vietnamese. The main points, in short:

- **Layers.** `KafkaManagerCore` holds UI-free models, the client protocol and storage, and never imports SwiftUI or
  AppKit. `KafkaManagerUI` holds the SwiftUI views and view models. See [AGENTS.md](AGENTS.md) and
  [docs/architecture.md](docs/architecture.md).
- **Concurrency.** Swift 6 strict concurrency: models are `Sendable`, all Kafka I/O goes through actors and never runs
  on the main actor, and view models are `@Observable` + `@MainActor`.
- **macOS 14 deployment target.** Don't use an API newer than macOS 14 without `#available` and a fallback that works
  on 14.
- **Secrets.** Passwords and other secrets go only in the Keychain, never in the profile database, UserDefaults, logs,
  error messages or test fixtures. Don't log message contents or keys.
- **Safety.** Destructive actions need a retyped confirmation, and Production clusters stay read-only in both the UI and
  Core.
- **Tests.** Use Swift Testing (`import Testing`, `@Test`, `#expect`), not XCTest. Tests must be deterministic: no real
  network, wall-clock time or `sleep`.
- **Build gates.** `scripts/dev.sh build` must produce no warnings (including concurrency warnings), and
  `scripts/dev.sh test` must pass.
- **Dependencies.** Please open an issue to discuss a new dependency before adding it.

For the full rules, see [docs/development.md](docs/development.md) and the review checklist in
[docs/review-standard.md](docs/review-standard.md).

## Issues

Open an issue on [GitHub](https://github.com/quangtho908/kafka-manager-mac/issues). For bugs, include the app version,
your macOS version, what you did, and the exact error text the app showed. Don't include passwords or message contents
you can't share.

Don't report security vulnerabilities in public issues. Follow [SECURITY.md](SECURITY.md) instead.

## Pull requests

- Keep each pull request small and focused on one change. For larger changes, open an issue first to agree on the
  approach.
- Add or update tests for any change in behavior.
- Make sure `scripts/dev.sh build` has no warnings and `scripts/dev.sh test` passes before you open the pull request.
- Follow the style of the surrounding code.
- Describe what changed and why, and how you tested it. Include screenshots for UI changes.

## License

Kafka Manager is licensed under the MIT License; see [LICENSE](LICENSE). By submitting a contribution, you agree that
it is licensed under the same MIT License (inbound = outbound).
