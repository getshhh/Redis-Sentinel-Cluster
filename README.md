# Redis Sentinel Cluster (Docker)

- Реализовано: отказоустойчивый кластер Redis с Sentinel (1 мастер + 2 реплики, quorum 2, failover timeout 10 s) на трёх Docker-контейнерах.
- Образ собирается из `docker/Dockerfile`, запуск выполняет `docker-compose.yaml`; роли и FQDN (`ubuntu-lastname-*.mcs.local`) настраиваются скриптом `docker/entrypoint.sh`.
- Старт: `docker compose up -d --build`. Проверка репликации: `docker compose exec redis-1 redis-cli -a zagariypass info replication`. Failover: `docker compose stop redis-0` и наблюдать логи Sentinel.

