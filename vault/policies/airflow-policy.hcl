# Policy for Airflow to access secrets

# Read dynamic PostgreSQL credentials
path "database/creds/airflow-role" {
  capabilities = ["read"]
}

# Read ClickHouse credentials from KV
path "kv/data/clickhouse" {
  capabilities = ["read"]
}

# Read Airflow connections
path "kv/data/airflow/connections/*" {
  capabilities = ["read", "list"]
}

# Read Airflow variables
path "kv/data/airflow/variables/*" {
  capabilities = ["read", "list"]
}

# List secrets metadata
path "kv/metadata/airflow/*" {
  capabilities = ["list"]
}
