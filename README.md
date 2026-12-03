# favorite_dua

A new Flutter project.

## Backup formats

- Local export/share creates a `.bin` backup. Local restore accepts `.bin` only.
- Supabase cloud backup uses a compressed ZIP stored at
  `<user-id>/favorite_dua/latest.zip` in the private `user-backups` bucket.
- Cloud restore downloads and validates the ZIP, stages its database and
  attachments, and applies the restore safely on the next app start.
- Client builds must use only the Supabase publishable/anon key. Never embed a
  Supabase `service_role` key in the app.
- For configured device testing, run
  `scripts/run_secure_debug.ps1 -DeviceId <android-device-id>`. The script reads
  the existing backed-up publishable configuration without copying secrets into
  this repository or printing them.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Cloud Plus production behavior

- Product IDs: `cloud_plus_monthly` and `cloud_plus_yearly`.
- Cloud backup/restore requires an active subscription, except for the
  explicitly configured VIP account.
- Manual cloud backup and restore remain available from Settings.
- Android schedules a network-connected backup around local midnight using
  WorkManager. Android may delay execution for battery optimization; app
  startup performs a same-calendar-day catch-up check.
- A fresh install never automatically uploads until the user has manually
  backed up or restored, preventing an empty database from replacing cloud data.
- Current Play release: `1.3.12+48`.
