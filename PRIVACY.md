# Privacy policy

Effective date: 2026-11-28

This policy covers Partita, the macOS app, both the download from this repository (Developer ID) and the Mac App Store
edition.

## In short

Partita collects no personal data. It has no telemetry, analytics, crash reporting, advertising, accounts or update
checks. Everything it stores stays on your Mac, and it talks only to the Kafka clusters you add.

## What is stored on your Mac

- **Connection profiles** (name, bootstrap servers, environment, security type, SASL mechanism and username) are kept
  in a SQLite file:
  - download: `~/Library/Application Support/Partita/partita.sqlite`
  - Mac App Store edition: inside its sandbox container,
    `~/Library/Containers/com.thtsolution.partita/Data/Library/Application Support/Partita/partita.sqlite`

  If that file is ever damaged, Partita renames it to `partita.sqlite.corrupt-<date>` in the same folder and starts a
  new one; it never deletes the old file.
- **Passwords** are kept only in the macOS Keychain (service `Partita`), never in that file, in logs or in error
  messages.
- **Preferences:** the download keeps one flag in its macOS defaults to remember that a one-time move of data from
  older development builds is done. Apart from that, macOS itself may remember window size and position, as it does
  for every app.
- **Messages** you read or send are held in memory while you look at them. Partita does not write them to disk. Text
  you copy goes to the macOS clipboard only when you choose Copy.

## Network

The only network traffic is the Kafka protocol to the bootstrap servers and brokers you configure (plus the DNS
lookups needed to reach them). It happens only when you open a cluster or press a button. Message contents and
credentials go only to that cluster and never anywhere else.

The Kafka client library (librdkafka) can send standard client metrics, such as request counts and latencies, to that
same cluster if the cluster's operator has asked for them (Kafka's KIP-714). They contain no message contents and go
nowhere but your cluster.

The built-in demo cluster (File > Open Demo Cluster) uses sample data in memory and makes no network connection.

## Sharing

Partita shares nothing with anyone: there is no server of ours for data to go to. If you get the app from the Mac App
Store, Apple's handling of your purchase and download is covered by Apple's own privacy policy.

## Deleting your data

- Deleting a connection in Partita also deletes its saved password from the Keychain.
- To remove everything, delete your connections, quit Partita, delete the app, and then delete the folder above:
  `~/Library/Application Support/Partita` for the download, or `~/Library/Containers/com.thtsolution.partita` for the
  Mac App Store edition. Delete the connections first: removing the folder alone leaves their passwords in the
  Keychain. For the download, you can also remove leftover items named `Partita` in Keychain Access.

## Children

Partita collects no data from anyone, children included.

## Changes

Changes to this policy are made in this file. Its history on GitHub shows every change and when it was made.

## Contact

Questions about this policy: open an issue at https://github.com/quangtho908/partita/issues. To report a security
vulnerability, follow [SECURITY.md](SECURITY.md) and do not open a public issue.
