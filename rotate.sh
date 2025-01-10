#!/usr/bin/env bash
#
# log-rotate-manager/rotate.sh
# Rotates log files that exceed configured size limits.
# Compresses rotated files and cleans up old rotated copies.
#
# Usage: ./rotate.sh [-c config] [-n] [-v] [-h]
#

set -euo pipefail

# ─── Defaults ───────────────────────────────────────────────────────────────────
CONFIG_FILE="$(dirname "$0")/rotate.conf"
DRY_RUN=false
VERBOSE=false

# ─── Colors ─────────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

# ─── Functions ──────────────────────────────────────────────────────────────────

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Rotates log files based on size thresholds defined in a config file.
Compresses rotated files and removes old copies past retention limits.

Options:
  -c CONFIG   Path to rotation config file (default: rotate.conf)
  -n          Dry-run: show what would be done without making changes
  -v          Verbose: show detailed information
  -h          Show this help message

Config File Format (pipe-separated):
  LOG_PATH|MAX_SIZE_MB|MAX_AGE_DAYS|COMPRESS|MAX_BACKUPS

  /var/log/app/app.log|50|30|yes|5
  /var/log/app/error.log|25|14|yes|3

Examples:
  $(basename "$0")                      # Run with defaults
  $(basename "$0") -c /etc/rotate.conf  # Custom config
  $(basename "$0") -n -v               # Verbose dry-run
EOF
    exit 0
}

log_msg() {
    local level="$1"
    local msg="$2"
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local color=""

    case "$level" in
        INFO)  color="$GREEN" ;;
        WARN)  color="$YELLOW" ;;
        ERROR) color="$RED" ;;
        DEBUG) color="$CYAN" ;;
    esac

    echo -e "${color}[$timestamp] [$level]${RESET} $msg"
}

log_verbose() {
    if $VERBOSE; then
        log_msg "DEBUG" "$1"
    fi
}

# Format bytes to human-readable
format_size() {
    local size="$1"
    if [[ "$size" -ge 1073741824 ]]; then
        echo "$(echo "scale=2; $size / 1073741824" | bc) GB"
    elif [[ "$size" -ge 1048576 ]]; then
        echo "$(echo "scale=2; $size / 1048576" | bc) MB"
    elif [[ "$size" -ge 1024 ]]; then
        echo "$(echo "scale=2; $size / 1024" | bc) KB"
    else
        echo "${size} B"
    fi
}

# Get file size in bytes
get_file_size() {
    local file="$1"
    if [[ "$(uname -s)" == "Darwin" ]]; then
        stat -f%z "$file" 2>/dev/null || echo "0"
    else
        stat -c%s "$file" 2>/dev/null || echo "0"
    fi
}

# Get file modification time as epoch
get_file_mtime() {
    local file="$1"
    if [[ "$(uname -s)" == "Darwin" ]]; then
        stat -f%m "$file" 2>/dev/null || echo "0"
    else
        stat -c%Y "$file" 2>/dev/null || echo "0"
    fi
}

# Rotate a single log file
rotate_log() {
    local log_path="$1"
    local max_size_mb="$2"
    local max_age_days="$3"
    local compress="$4"
    local max_backups="$5"

    local log_dir log_name
    log_dir=$(dirname "$log_path")
    log_name=$(basename "$log_path")

    echo -e "${BOLD}--- Processing: ${log_path} ---${RESET}"
    log_verbose "Max size: ${max_size_mb} MB | Max age: ${max_age_days} days | Compress: ${compress} | Max backups: ${max_backups}"

    # Check if the log file exists
    if [[ ! -f "$log_path" ]]; then
        log_msg "WARN" "Log file not found: $log_path (skipping)"
        echo ""
        return
    fi

    # Get current file size
    local file_size_bytes
    file_size_bytes=$(get_file_size "$log_path")
    local max_size_bytes=$((max_size_mb * 1048576))

    log_verbose "Current size: $(format_size "$file_size_bytes") (threshold: ${max_size_mb} MB)"

    # Check if rotation is needed
    if [[ "$file_size_bytes" -lt "$max_size_bytes" ]]; then
        log_msg "INFO" "Size $(format_size "$file_size_bytes") < ${max_size_mb} MB, no rotation needed"
    else
        # Perform rotation
        local timestamp
        timestamp=$(date '+%Y%m%d_%H%M%S')
        local rotated_name="${log_name}.${timestamp}"
        local rotated_path="${log_dir}/${rotated_name}"

        if $DRY_RUN; then
            log_msg "INFO" "Would rotate: ${log_path} -> ${rotated_path}"
            if [[ "$compress" == "yes" ]]; then
                log_msg "INFO" "Would compress: ${rotated_path}.gz"
            fi
        else
            # Move/copy the log file
            cp "$log_path" "$rotated_path"
            # Truncate the original (preserves file descriptors for running processes)
            : > "$log_path"

            log_msg "INFO" "Rotated: ${log_name} -> ${rotated_name} ($(format_size "$file_size_bytes"))"

            # Compress if configured
            if [[ "$compress" == "yes" ]]; then
                if command -v gzip &>/dev/null; then
                    gzip "$rotated_path"
                    local gz_size
                    gz_size=$(get_file_size "${rotated_path}.gz")
                    log_msg "INFO" "Compressed: ${rotated_name}.gz ($(format_size "$gz_size"))"
                else
                    log_msg "WARN" "gzip not found, skipping compression"
                fi
            fi
        fi
    fi

    # Clean up old rotated files based on max_age_days
    echo -e "  ${CYAN}Checking for expired rotated files (>${max_age_days} days)...${RESET}"
    local now
    now=$(date '+%s')
    local expired_count=0

    # Find rotated files (pattern: logname.YYYYMMDD_HHMMSS or logname.YYYYMMDD_HHMMSS.gz)
    for rotated in "${log_dir}/${log_name}."[0-9]*; do
        [[ ! -f "$rotated" ]] && continue

        local mtime age_days
        mtime=$(get_file_mtime "$rotated")
        age_days=$(( (now - mtime) / 86400 ))

        if [[ "$age_days" -gt "$max_age_days" ]]; then
            if $DRY_RUN; then
                log_msg "INFO" "Would delete (${age_days}d old): $(basename "$rotated")"
            else
                rm -f "$rotated"
                log_msg "INFO" "Deleted expired (${age_days}d): $(basename "$rotated")"
            fi
            ((expired_count++)) || true
        else
            log_verbose "Keeping (${age_days}d old): $(basename "$rotated")"
        fi
    done

    if [[ "$expired_count" -eq 0 ]]; then
        log_verbose "No expired rotated files found"
    fi

    # Enforce max_backups limit
    echo -e "  ${CYAN}Enforcing max backups limit (${max_backups})...${RESET}"
    local backup_files=()
    for bf in "${log_dir}/${log_name}."[0-9]*; do
        [[ -f "$bf" ]] && backup_files+=("$bf")
    done

    # Sort by modification time (newest first) and remove excess
    if [[ ${#backup_files[@]} -gt "$max_backups" ]]; then
        # Sort files by mtime, newest first
        local sorted_files
        sorted_files=$(for f in "${backup_files[@]}"; do echo "$(get_file_mtime "$f") $f"; done | sort -rn)

        local count=0
        while IFS= read -r line; do
            ((count++)) || true
            if [[ "$count" -gt "$max_backups" ]]; then
                local excess_file
                excess_file=$(echo "$line" | cut -d' ' -f2-)
                if $DRY_RUN; then
                    log_msg "INFO" "Would delete (exceeds max backups): $(basename "$excess_file")"
                else
                    rm -f "$excess_file"
                    log_msg "INFO" "Deleted (exceeds max backups): $(basename "$excess_file")"
                fi
            fi
        done <<< "$sorted_files"
    else
        log_verbose "Backup count (${#backup_files[@]}) within limit ($max_backups)"
    fi

    echo ""
}

# ─── Parse arguments ────────────────────────────────────────────────────────────
while getopts ":c:nvh" opt; do
    case "$opt" in
        c) CONFIG_FILE="$OPTARG" ;;
        n) DRY_RUN=true ;;
        v) VERBOSE=true ;;
        h) usage ;;
        \?) echo "Error: Unknown option -$OPTARG" >&2; usage ;;
        :)  echo "Error: Option -$OPTARG requires an argument" >&2; usage ;;
    esac
done

# ─── Validate config ────────────────────────────────────────────────────────────
if [[ ! -f "$CONFIG_FILE" ]]; then
    echo "Error: Config file not found: $CONFIG_FILE" >&2
    exit 1
fi

# ─── Header ─────────────────────────────────────────────────────────────────────
echo -e "${BOLD}Log Rotate Manager${RESET}"
echo -e "Timestamp: $(date '+%Y-%m-%d %H:%M:%S')"
echo -e "Config:    $CONFIG_FILE"
if $DRY_RUN; then
    echo -e "${YELLOW}[DRY-RUN MODE] No changes will be made.${RESET}"
fi
echo ""

# ─── Process config entries ─────────────────────────────────────────────────────
rules_count=0
while IFS='|' read -r log_path max_size max_age compress max_backups; do
    # Skip comments and blank lines
    [[ "$log_path" =~ ^[[:space:]]*# ]] && continue
    [[ -z "$log_path" ]] && continue

    # Trim whitespace
    log_path=$(echo "$log_path" | xargs)
    max_size=$(echo "$max_size" | xargs)
    max_age=$(echo "$max_age" | xargs)
    compress=$(echo "$compress" | xargs)
    max_backups=$(echo "$max_backups" | xargs)

    # Validate fields
    if [[ -z "$max_size" || -z "$max_age" || -z "$compress" || -z "$max_backups" ]]; then
        log_msg "WARN" "Invalid config line, skipping: $log_path"
        continue
    fi

    rotate_log "$log_path" "$max_size" "$max_age" "$compress" "$max_backups"
    ((rules_count++)) || true

done < "$CONFIG_FILE"

# ─── Summary ────────────────────────────────────────────────────────────────────
echo -e "${BOLD}=== Summary ===${RESET}"
echo -e "  Rules processed: $rules_count"
echo ""
echo -e "${BOLD}Done.${RESET}"
