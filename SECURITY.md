# Security policy

## Supported versions

Only the latest release receives security fixes. The current release is 0.1.0.

| Version | Supported |
|---|---|
| 0.1.0 (latest) | Yes |
| Older | No |

## Reporting a vulnerability

Report vulnerabilities privately by email to **thtsolution.core@gmail.com**. Don't open a public issue, pull request or
discussion for a security problem.

Please include:

- the Kafka Manager version,
- your macOS version,
- steps to reproduce, or a proof of concept,
- the impact: what an attacker can do, and under which conditions.

Don't send real passwords, certificates or message contents. Use test values instead.

## What to expect

This is a small project, and responses are on a best-effort basis. We aim to acknowledge your report within 7 days
and keep you updated while we work on a fix. There is no bug bounty.

## Scope

In scope:

- the Kafka Manager app itself,
- how it handles credentials (stored in the macOS Keychain),
- TLS and SASL connection configuration,
- the local SQLite profile store (`~/Library/Application Support/KafkaManager/kafkamanager.sqlite`).

Out of scope:

- vulnerabilities in Kafka brokers themselves; report them to the broker's vendor or the Apache Kafka project.
- vulnerabilities in librdkafka or OpenSSL; report them to those projects. If the version bundled with Kafka Manager
  is affected, please tell us too, so we can ship an update. The bundled versions are listed in
  [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt).
