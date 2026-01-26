# Vault + Airflow on Kubernetes

Локальная среда для интеграции Apache Airflow с HashiCorp Vault для управления секретами к базам данных.

## Архитектура

```
┌─────────────────────────────────────────────────────────────┐
│                    Kind Kubernetes Cluster                   │
├─────────────────────────────────────────────────────────────┤
│  ┌─────────────┐   ┌─────────────┐   ┌─────────────────────┐│
│  │   Vault     │   │  PostgreSQL │   │    ClickHouse       ││
│  │  (secrets)  │───│  (dynamic   │   │    (KV secrets)     ││
│  │             │   │   creds)    │   │                     ││
│  └──────┬──────┘   └─────────────┘   └─────────────────────┘│
│         │                                                    │
│  ┌──────▼──────────────────────────────────────────────────┐│
│  │                    Apache Airflow                        ││
│  │  Vault Secrets Backend → автоматическое получение кредов ││
│  └──────────────────────────────────────────────────────────┘│
└─────────────────────────────────────────────────────────────┘
```

## Требования

- **Docker Desktop** (запущен)
- **macOS / Linux**

## Быстрый старт

```bash
# 1. Установить зависимости (macOS)
brew install kind kubectl helm

# 2. Развернуть всё
make all
```

Это займёт 5-10 минут (скачивание образов).

## Доступы

| Сервис | URL | Логин |
|--------|-----|-------|
| Airflow UI | http://localhost:18080 | admin / admin123 |
| Vault UI | http://localhost:18200 | token: root |
| PostgreSQL | localhost:15432 | postgres / postgres123 |
| ClickHouse | localhost:18123 | default / clickhouse123 |

## Команды

```bash
# Проверить статус подов
make status

# Тест получения кредов из Vault
make test-vault

# Логи Airflow
make logs-airflow

# Логи Vault
make logs-vault

# Удалить кластер
make clean

# Пересоздать всё
make clean && make all
```

## Как работает интеграция

### PostgreSQL (динамические креды)
Vault Database Secrets Engine генерирует временные креды с TTL 1 час:
```bash
# Vault автоматически создаёт пользователя в PostgreSQL
vault read database/creds/airflow-role
```

### ClickHouse (статические креды)
Креды хранятся в Vault KV v2:
```bash
vault kv get kv/clickhouse
```

### Airflow Secrets Backend
Airflow автоматически получает connections из Vault:
```python
from airflow.hooks.base import BaseHook
conn = BaseHook.get_connection('postgres_default')  # Из Vault
```

## Тестовые DAG-и

- `test_postgres_vault` - подключение к PostgreSQL через Vault
- `test_clickhouse_vault` - подключение к ClickHouse через Vault

Запуск: Airflow UI → включить DAG → Trigger DAG

## Структура проекта

```
vault-airflow-k8s/
├── kind/
│   └── cluster-config.yaml    # Kind кластер с портами
├── postgresql/
│   └── deployment.yaml        # PostgreSQL манифесты
├── clickhouse/
│   └── deployment.yaml        # ClickHouse манифесты
├── vault/
│   └── deployment.yaml        # Vault манифесты
├── airflow/
│   ├── deployment.yaml        # Airflow манифесты
│   └── dags/
│       ├── test_postgres_dag.py
│       └── test_clickhouse_dag.py
├── Makefile                   # Автоматизация
└── README.md
```

## Troubleshooting

### Порты заняты
Если порты 18080, 18200, 15432, 18123 заняты, отредактируйте `kind/cluster-config.yaml`.

### Образы не качаются
Проверьте VPN/proxy. Docker Hub должен быть доступен.

### Pod не запускается
```bash
kubectl describe pod <pod-name> -n <namespace>
kubectl logs <pod-name> -n <namespace>
```
