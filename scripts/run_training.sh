#!/bin/bash

# Runs the training job on the latest data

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

# Version is YYYYMM - monthly runs
DATE_DESC=$(date +"%b %Y")
VERSION=$(date +"%Y%m")

# Execute the job
$PYTHON -m air_quality_monitor.main prepare >> "${LOGFILE}" 2>&1 && 
    cp -p data/training_data.parquet data/training_data_"${VERSION}".parquet
$PYTHON -m air_quality_monitor.main training \
    --data-version "${VERSION}" \
    --data-filename data/training_data_"${VERSION}".parquet \
    --data-description "Monthly run for ${DATE_DESC}" \
    >> "${LOGFILE}" 2>&1

# Send notifications
if grep -qiE "ERROR | WARNING | Training complete" "${LOGFILE}"; then
    if grep -qi "ERROR" "${LOGFILE}"; then
        MSG=$(grep -iE "ERROR | WARNING" "${LOGFILE}")
        TITLE="ERROR in training"
        PRIORITY="high"
        TAG="rotating_light"
    elif grep -qi "WARNING" "${LOGFILE}"; then
        MSG=$(grep -iE "ERROR | WARNING" "${LOGFILE}")
        TITLE="WARNING in training"
        PRIORITY="default"
        TAG="warning"
    else
        MSG=$(grep -i 'Training complete:' "${LOGFILE}")
        TITLE="Training completed successfully"
        PRIORITY="low"
        TAG="white_check_mark"
    fi
else
    MSG="but no completion message found. Better check the result!"
    TITLE="Training completed"
    PRIORITY="default"
    TAG="warning"
fi

curl -sd "${MSG}" \
     -H "Title: ${TITLE}" \
     -H "Priority: ${PRIORITY}" \
     -H "Tags: ${TAG}" \
     https://ntfy.sh/air-quality-monitor-1975

