#!/bin/sh
set -eu

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$*"
}

require_env() {
  VAR_NAME=$1
  if [ -z "$(eval "printf '%s' \"\${$VAR_NAME:-}\"")" ]; then
    log "Ошибка: переменная $VAR_NAME не задана"
    exit 1
  fi
}

POD_NAME=${HOSTNAME:-$(hostname)}
HOST_IP=$(hostname -i | awk '{print $1}')
ROLE=${ROLE:-replica}
HOST_PREFIX=${HOST_PREFIX:-ubuntu-Zagariy}
INTERNAL_DOMAIN=${INTERNAL_DOMAIN:-mcs.local}
MASTER_NODE_ID=${MASTER_NODE_ID:-0}
MASTER_SERVICE_NAME=${MASTER_SERVICE_NAME:-redis-0}
SENTINEL_QUORUM=${SENTINEL_QUORUM:-2}
SENTINEL_DOWN_AFTER_MS=${SENTINEL_DOWN_AFTER_MS:-5000}
SENTINEL_FAILOVER_TIMEOUT_MS=${SENTINEL_FAILOVER_TIMEOUT_MS:-10000}
SENTINEL_PARALLEL_SYNCS=${SENTINEL_PARALLEL_SYNCS:-1}

require_env REDIS_PASSWORD

NODE_SUFFIX=${POD_NAME#*-}
case "$NODE_SUFFIX" in
  (""|"$POD_NAME") NODE_SUFFIX="0" ;;
esac

HOST_PREFIX_LOWER=$(printf '%s' "$HOST_PREFIX" | tr '[:upper:]' '[:lower:]')
HOST_SHORT="${HOST_PREFIX_LOWER}-${NODE_SUFFIX}"
HOST_FQDN="${HOST_SHORT}.${INTERNAL_DOMAIN}"

MASTER_SHORT=${MASTER_SHORT:-${HOST_PREFIX_LOWER}-${MASTER_NODE_ID}}
MASTER_FQDN=${MASTER_HOST:-${MASTER_SHORT}.${INTERNAL_DOMAIN}}

mkdir -p /etc/redis /data
chown -R redis:redis /etc/redis /data

if ! grep -q "$HOST_FQDN" /etc/hosts 2>/dev/null; then
  printf '%s %s %s\n' "$HOST_IP" "$HOST_FQDN" "$HOST_SHORT" >> /etc/hosts
fi

if [ "${ROLE}" = "master" ]; then
  MASTER_FQDN="$HOST_FQDN"
  MASTER_SHORT="$HOST_SHORT"
else
  log "Ожидаем доступность мастера ${MASTER_SERVICE_NAME}..."
  until MASTER_IP=$(getent hosts "$MASTER_SERVICE_NAME" | awk '{print $1}'); do
    sleep 2
  done
  if ! grep -q "$MASTER_FQDN" /etc/hosts 2>/dev/null; then
    printf '%s %s %s\n' "$MASTER_IP" "$MASTER_FQDN" "$MASTER_SHORT" >> /etc/hosts
  fi
fi

cat > /etc/redis/redis.conf <<EOF
bind 0.0.0.0
protected-mode no
port 6379
requirepass ${REDIS_PASSWORD}
dir /data
appendonly yes
appendfsync everysec
save 900 1
save 300 10
tcp-keepalive 60
logfile ""
daemonize no
replica-announce-ip ${HOST_IP}
replica-announce-port 6379
EOF

if [ "$ROLE" = "replica" ]; then
  cat >> /etc/redis/redis.conf <<EOF
masteruser default
masterauth ${REDIS_PASSWORD}
replicaof ${MASTER_FQDN} 6379
replica-priority 100
EOF
else
  cat >> /etc/redis/redis.conf <<EOF
masterauth ${REDIS_PASSWORD}
EOF
fi

cat > /etc/redis/sentinel.conf <<EOF
port 26379
dir /data
protected-mode no
daemonize no
logfile ""
sentinel monitor mymaster ${MASTER_FQDN} 6379 ${SENTINEL_QUORUM}
sentinel down-after-milliseconds mymaster ${SENTINEL_DOWN_AFTER_MS}
sentinel failover-timeout mymaster ${SENTINEL_FAILOVER_TIMEOUT_MS}
sentinel parallel-syncs mymaster ${SENTINEL_PARALLEL_SYNCS}
sentinel auth-pass mymaster ${REDIS_PASSWORD}
sentinel resolve-hostnames yes
sentinel announce-ip ${HOST_IP}
sentinel announce-port 26379
EOF

chown redis:redis /etc/redis/redis.conf /etc/redis/sentinel.conf
chmod 640 /etc/redis/redis.conf /etc/redis/sentinel.conf

cleanup() {
  log "Получен сигнал завершения"
  kill "$REDIS_PID" "$SENTINEL_PID" 2>/dev/null || true
  wait
  exit 0
}
trap cleanup TERM INT

log "Запуск Redis (роль=${ROLE}, FQDN=${HOST_FQDN})"
su-exec redis redis-server /etc/redis/redis.conf &
REDIS_PID=$!

log "Ожидание готовности Redis..."
for i in $(seq 1 30); do
  if redis-cli -a "$REDIS_PASSWORD" ping >/dev/null 2>&1; then
    log "Redis готов"
    break
  fi
  sleep 1
done

log "Запуск Redis Sentinel"
su-exec redis redis-sentinel /etc/redis/sentinel.conf &
SENTINEL_PID=$!

wait "$REDIS_PID" "$SENTINEL_PID"

