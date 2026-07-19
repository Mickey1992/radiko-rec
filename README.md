# radiko-rec

## Live recording

```bash
./rec_radiko_live.sh <channel> <duration_minutes> <output_name>
```

Example:

```bash
./rec_radiko_live.sh QRR 5 QRR
```

The recording is saved as:

```text
output/live/QRR/QRR_YYYYMMDD_HHMMSS.aac
```

## Time Free recording

```bash
./rec_radiko_freetime.sh <channel> <start_at> <end_at> <output_name>
```

`start_at` and `end_at` must use the `YYYYMMDDHHMMSS` format. `end_at`
must be later than `start_at`.

Example:

```bash
./rec_radiko_freetime.sh QRR 20260714213000 20260714220000 Donnamonya
```

This records QRR from `2026-07-14 21:30:00` through `22:00:00` and saves:

```text
output/freetime/Donnamonya/Donnamonya_20260714.aac
```

If a recording fails, its authentication files and station metadata are
preserved under the `tmp/` path printed in the log. Remove that directory
after troubleshooting because it contains session credentials.

## Premium login

Copy the example configuration and set your Radiko Premium credentials:

```bash
cp radiko.conf.example radiko.conf
```

```bash
RADIKO_MAIL=your-email@example.com
RADIKO_PASS=your-password
```

`radiko.conf` is ignored by Git.
