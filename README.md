# Log Rotate Manager

A Bash script that rotates log files based on configurable size thresholds, compresses rotated copies, and enforces retention limits.

## Features

- Rotates log files exceeding a configured size threshold
- Compresses rotated files with gzip
- Deletes rotated files older than a configurable age
- Enforces maximum number of backup copies per log
- Truncates the original file (preserves file descriptors for running processes)
- Dry-run and verbose modes
- Pipe-delimited config file for multiple log rules

## Requirements

- Bash 4.0+
- `gzip` (for compression)
- `bc` (for size formatting)

## Usage

```bash
chmod +x rotate.sh

# Run with default config (rotate.conf)
./rotate.sh

# Use a custom config
./rotate.sh -c /etc/my-rotate.conf

# Dry-run with verbose output
./rotate.sh -n -v

# Show help
./rotate.sh -h
```

### Flags

| Flag | Description |
|------|-------------|
| `-c CONFIG` | Path to rotation config file (default: `rotate.conf`) |
| `-n` | Dry-run: show what would be done |
| `-v` | Verbose: show detailed information |
| `-h` | Show help message |

## Configuration

Edit `rotate.conf` with pipe-separated fields:

```
# LOG_PATH|MAX_SIZE_MB|MAX_AGE_DAYS|COMPRESS|MAX_BACKUPS
/var/log/app/app.log|50|30|yes|5
/var/log/app/error.log|25|14|yes|3
/var/log/app/access.log|100|7|yes|10
```

| Field | Description |
|-------|-------------|
| `LOG_PATH` | Full path to the log file |
| `MAX_SIZE_MB` | Rotate when file exceeds this size (MB) |
| `MAX_AGE_DAYS` | Delete rotated files older than this (days) |
| `COMPRESS` | Compress rotated files: `yes` or `no` |
| `MAX_BACKUPS` | Maximum rotated copies to keep |

## Sample Output

```
Log Rotate Manager
Timestamp: 2026-04-18 10:00:00
Config:    rotate.conf

--- Processing: /var/log/app/app.log ---
[2026-04-18 10:00:00] [INFO] Rotated: app.log -> app.log.20260418_100000 (52.30 MB)
[2026-04-18 10:00:01] [INFO] Compressed: app.log.20260418_100000.gz (8.12 MB)
  Checking for expired rotated files (>30 days)...
  Enforcing max backups limit (5)...

=== Summary ===
  Rules processed: 3

Done.
```



<sub><sup>Originally developed and tested locally during learning. Later organized and pushed to GitHub for portfolio visibility.</sup></sub>
