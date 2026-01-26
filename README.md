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

## Зачем это нужно?

| Аспект | Без Vault | С Vault |
|--------|-----------|---------|
| Креды в коде | Да, захардкожены | Нет, запрашиваются динамически |
| Ротация паролей | Вручную везде | Автоматически (TTL 1 час) |
| Утечка пароля | Компрометация навсегда | Через час невалиден |
| Аудит | Нет | Полный лог кто/когда/что |

---

## Установка по ОС

### macOS

```bash
# 1. Установить Docker Desktop
# Скачать: https://www.docker.com/products/docker-desktop/

# 2. Установить зависимости через Homebrew
brew install kind kubectl helm

# 3. Клонировать и запустить
git clone https://github.com/barbarisdushes/vault-airflow-k8s.git
cd vault-airflow-k8s
make all
```

---

### Linux (Ubuntu/Debian)

```bash
# 1. Установить Docker
sudo apt update
sudo apt install -y docker.io
sudo systemctl enable --now docker
sudo usermod -aG docker $USER
# Перелогиниться чтобы применить группу docker

# 2. Установить kubectl
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
chmod +x kubectl
sudo mv kubectl /usr/local/bin/

# 3. Установить Kind
curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.20.0/kind-linux-amd64
chmod +x ./kind
sudo mv ./kind /usr/local/bin/

# 4. Установить Helm
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# 5. Клонировать и запустить
git clone https://github.com/barbarisdushes/vault-airflow-k8s.git
cd vault-airflow-k8s
make all
```

---

### Windows

#### Вариант 1: WSL2 (рекомендуется)

```powershell
# 1. Включить WSL2 (PowerShell от админа)
wsl --install

# 2. Перезагрузить компьютер

# 3. Установить Docker Desktop
# Скачать: https://www.docker.com/products/docker-desktop/
# В настройках включить "Use WSL 2 based engine"

# 4. Открыть Ubuntu в WSL и выполнить:
```

```bash
# В WSL Ubuntu терминале:

# Установить kubectl
curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
chmod +x kubectl
sudo mv kubectl /usr/local/bin/

# Установить Kind
curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.20.0/kind-linux-amd64
chmod +x ./kind
sudo mv ./kind /usr/local/bin/

# Установить Helm
curl https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash

# Клонировать и запустить
git clone https://github.com/barbarisdushes/vault-airflow-k8s.git
cd vault-airflow-k8s
make all
```

#### Вариант 2: Native Windows (без WSL)

```powershell
# 1. Установить Docker Desktop
# Скачать: https://www.docker.com/products/docker-desktop/

# 2. Установить Chocolatey (PowerShell от админа)
Set-ExecutionPolicy Bypass -Scope Process -Force
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
iex ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))

# 3. Установить инструменты
choco install kind kubectl kubernetes-helm git make -y

# 4. Перезапустить PowerShell и выполнить:
git clone https://github.com/barbarisdushes/vault-airflow-k8s.git
cd vault-airflow-k8s
make all
```

> **Примечание для Windows:** Если `make` не работает, используйте Git Bash или выполняйте команды из Makefile вручную.

---

## Доступы после запуска

| Сервис | URL | Логин |
|--------|-----|-------|
| Airflow UI | http://localhost:18080 | admin / admin123 |
| Vault UI | http://localhost:18200 | token: root |
| PostgreSQL | localhost:15432 | postgres / postgres123 |
| ClickHouse | localhost:18123 | default / clickhouse123 |

---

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

---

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

---

## Тестовые DAG-и

- `test_postgres_vault` - подключение к PostgreSQL через Vault
- `test_clickhouse_vault` - подключение к ClickHouse через Vault

Запуск: Airflow UI → включить DAG → Trigger DAG

---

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

---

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

### Windows: make не найден
Используйте Git Bash вместо PowerShell, или установите make через `choco install make`.

### WSL: Docker не работает
Убедитесь что Docker Desktop запущен и в настройках включена интеграция с WSL.
