#!/bin/bash

# Used to execute the app from cron

APP_DIR="/home/doug/apps/air-quality-monitor"
PYTHON="$APP_DIR/.venv/bin/python"
# shellcheck disable=SC2086
BASENAME=$(basename $0)

# Get environment variables
set -a
# shellcheck disable=SC1091
source ${APP_DIR}/.env
set +a

LOG_DIR="/home/doug/cron/log"
LOGFILE="${LOG_DIR}/${BASENAME}_$$.log"
LOCKFILE="/tmp/${BASENAME}.lock"

cd $APP_DIR || exit 1

# Lock to prevent overlapping runs
exec 200> "$LOCKFILE"
flock -n 200 || exit 1

# Execute the job
$PYTHON -m air_quality_monitor.main collect >> "${LOGFILE}" 2>&1
$PYTHON -m air_quality_monitor.main predict >> "${LOGFILE}" 2>&1

# Send notifications
if grep -qiE "ERROR | WARNING | IQAir API" "${LOGFILE}"; then
    if grep -iq "ERROR" "${LOGFILE}"; then
        MSG=$(grep -iE "ERROR | WARNING | IQAir API" "${LOGFILE}")
        TITLE="ERROR in collection/prediction"
        PRIORITY="high"
        TAG="rotating_light"
    elif grep -iq "WARNING" "${LOGFILE}"; then
        MSG=$(grep -iE "WARNING | IQAir API" "${LOGFILE}")
        TITLE="WARNING in collection/prediction"
        PRIORITY="default"
        TAG="warning"
    else
        MSG=$(grep -iE "IQAir API" "${LOGFILE}")
        TITLE="Collection/prediction completed successfully"
        PRIORITY="low"
        TAG="white_check_mark"
    fi
else
    MSG="but no completion message found. Better check the result!"
    TITLE="Collection/prediction completed"
    PRIORITY="default"
    TAG="warning"
fi
    
curl -sd "${MSG}" \
     -H "Title: ${TITLE}" \
     -H "Priority: ${PRIORITY}" \
     -H "Tags: ${TAG}" \
     https://ntfy.sh/air-quality-monitor-1975
