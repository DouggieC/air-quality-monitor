#!/bin/bash

# Used to execute the app from cron

APP_DIR="/home/doug/apps/air-quality-monitor"
PYTHON="$APP_DIR/.venv/bin/python"
BASENAME=$(basename "$0")

# Get environment variables
set -a
# shellcheck disable=SC1091
source "${APP_DIR}/.env"
set +a

# Set after loading .env, so that it can't override them
LOG_DIR="/home/doug/cron/log"
LOGFILE="${LOG_DIR}/${BASENAME}_$$.log"
LOCKFILE="/tmp/${BASENAME}.lock"

# No "set -e": prediction should still run if collection fails
set -uo pipefail

STAGE="startup"
FAILURES=""

# Print whatever follows the given text in the log (last match only)
after() {
    sed -nE "s/^.* - $1//p" "$LOGFILE" | tail -n 1
}

# Tidy log lines for a notification: drop timestamp & level, limit length
tidy() {
    sed -E "s/^[0-9-]+ [0-9:,]+ - [A-Z]+ - //" | cut -c1-300
}

run_stage() {
    STAGE="$1"
    local rc=0
    "$PYTHON" -m air_quality_monitor.main "$STAGE" >> "$LOGFILE" 2>&1 || rc=$?
    if [ "$rc" -ne 0 ]; then
        # After a crash, the last line of the log is normally the exception
        FAILURES+="${STAGE} failed (exit code ${rc}): $(tail -n 1 "$LOGFILE" | tidy)"$'\n'
    fi
}

cleanup() {
    local collected calls saved csv db problems summary

    # STAGE is only still set if the script stopped early
    [ -n "$STAGE" ] && FAILURES+="Stopped early, during ${STAGE}"$'\n'

    # Extract the results
    collected=$(after 'Collector finished: ')
    calls=$(after 'IQAir API charged .*\. ')
    saved=$(after 'run_prediction - Saved ')
    # The same "Updated" message is logged for both CSV and DB, so use the heading before it
    csv=$(sed -nE '/Backfilling residuals \(CSV\)/,/Backfilling residuals \(DB\)/ s/.*backfill - Updated ([0-9]+) .*/\1/p' "$LOGFILE")
    db=$(sed -nE '/Backfilling residuals \(DB\)/,$ s/.*backfill - Updated ([0-9]+) .*/\1/p' "$LOGFILE")
    problems=$(grep -E ' - (WARNING|ERROR|CRITICAL) - ' "$LOGFILE" | head -n 8 | tidy)

    summary="Collected: ${collected:-no completion message}"$'\n'
    summary+="Predicted: ${saved:-no completion message}"$'\n'
    summary+="Residuals backfilled: ${csv:-0} CSV, ${db:-0} DB"$'\n'
    summary+="IQAir API: ${calls:-unknown}"$'\n'
    summary+="Took $((SECONDS / 60))m $((SECONDS % 60))s"

    if [ -n "$FAILURES" ]; then
        TITLE="Collection/prediction FAILED"
        PRIORITY="high"
        TAG="rotating_light"
    elif grep -qE ' - (ERROR|CRITICAL) - ' "$LOGFILE"; then
        TITLE="ERROR in collection/prediction"
        PRIORITY="high"
        TAG="rotating_light"
    elif [ -n "$problems" ]; then
        TITLE="WARNING in collection/prediction"
        PRIORITY="default"
        TAG="warning"
    elif [ -z "$collected" ] || ! grep -q 'Prediction run complete' "$LOGFILE"; then
        TITLE="Collection/prediction incomplete"
        PRIORITY="default"
        TAG="warning"
    else
        TITLE="Collection/prediction completed successfully"
        PRIORITY="low"
        TAG="white_check_mark"
    fi

    # Put any problems first
    MSG="${FAILURES}${problems:+${problems}$'\n'}${summary}"

    # Record the outcome, as a failed notification can't report itself
    local result
    if result=$(curl -sS --fail --max-time 30 --retry 3 -o /dev/null -d "${MSG}" \
         -H "Title: ${TITLE}" \
         -H "Priority: ${PRIORITY}" \
         -H "Tags: ${TAG}" \
         https://ntfy.sh/"${NTFY_TOPIC:?not set in .env}" 2>&1); then
        echo "Notification sent (priority: ${PRIORITY})" >> "$LOGFILE"
    else
        echo "Notification FAILED: ${result}" >> "$LOGFILE"
    fi
}

# Lock to prevent overlapping runs
exec 200> "$LOCKFILE"
flock -n 200 || exit 1

# Start with an empty log, in case the PID has been used before
: > "$LOGFILE"

# From here on, always send a notification
trap cleanup EXIT

cd "$APP_DIR" || exit 1

# Execute the job
run_stage collect
run_stage predict
STAGE=""

if [ -n "$FAILURES" ]; then
    # Something errored, so script exit code should be non-zero
    exit 1
fi