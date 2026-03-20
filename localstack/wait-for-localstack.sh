#!/usr/bin/env bash
###############################################################################
# TerraForge - Wait for LocalStack
# Polls the LocalStack health endpoint until all required services are ready.
###############################################################################

set -euo pipefail

LOCALSTACK_ENDPOINT="${LOCALSTACK_ENDPOINT:-http://localhost:4566}"
MAX_RETRIES="${MAX_RETRIES:-60}"
RETRY_INTERVAL="${RETRY_INTERVAL:-5}"

echo "Waiting for LocalStack at ${LOCALSTACK_ENDPOINT} ..."

REQUIRED_SERVICES=("s3" "dynamodb" "iam" "ec2")

retry_count=0
while [ ${retry_count} -lt ${MAX_RETRIES} ]; do
    # Check if the health endpoint responds
    HEALTH=$(curl -sf "${LOCALSTACK_ENDPOINT}/_localstack/health" 2>/dev/null || echo "")

    if [ -z "${HEALTH}" ]; then
        retry_count=$((retry_count + 1))
        echo "[${retry_count}/${MAX_RETRIES}] LocalStack not yet reachable. Retrying in ${RETRY_INTERVAL}s..."
        sleep "${RETRY_INTERVAL}"
        continue
    fi

    # Check that all required services are available or running
    ALL_READY=true
    for svc in "${REQUIRED_SERVICES[@]}"; do
        STATUS=$(echo "${HEALTH}" | python3 -c "
import sys, json
try:
    data = json.load(sys.stdin)
    services = data.get('services', {})
    print(services.get('${svc}', 'missing'))
except Exception:
    print('error')
" 2>/dev/null || echo "error")

        if [ "${STATUS}" != "available" ] && [ "${STATUS}" != "running" ]; then
            ALL_READY=false
            break
        fi
    done

    if [ "${ALL_READY}" = true ]; then
        echo ""
        echo "LocalStack is ready! All required services are available."
        echo "Health: ${HEALTH}"
        exit 0
    fi

    retry_count=$((retry_count + 1))
    echo "[${retry_count}/${MAX_RETRIES}] Waiting for services to become available... (${svc}: ${STATUS})"
    sleep "${RETRY_INTERVAL}"
done

echo ""
echo "ERROR: LocalStack did not become ready within $((MAX_RETRIES * RETRY_INTERVAL)) seconds."
echo "Last health response: ${HEALTH:-none}"
exit 1
