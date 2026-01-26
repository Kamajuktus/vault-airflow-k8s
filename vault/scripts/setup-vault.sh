#!/bin/bash
set -e

echo "=== Configuring Vault ==="

# Wait for Vault to be ready
echo "Waiting for Vault to be ready..."
kubectl wait --for=condition=ready pod/vault-0 -n vault --timeout=120s

# Get Vault pod name
VAULT_POD="vault-0"

# Enable KV secrets engine
echo "Enabling KV v2 secrets engine..."
kubectl exec -n vault $VAULT_POD -- vault secrets enable -path=kv kv-v2 || true

# Enable Database secrets engine
echo "Enabling database secrets engine..."
kubectl exec -n vault $VAULT_POD -- vault secrets enable database || true

# Configure PostgreSQL connection for Vault
echo "Configuring PostgreSQL connection..."
kubectl exec -n vault $VAULT_POD -- vault write database/config/postgresql \
    plugin_name=postgresql-database-plugin \
    connection_url="postgresql://{{username}}:{{password}}@postgresql.databases:5432/airflow?sslmode=disable" \
    allowed_roles="airflow-role" \
    username="vault_admin" \
    password="vault_admin_password"

# Create PostgreSQL role for Airflow
echo "Creating PostgreSQL role for Airflow..."
kubectl exec -n vault $VAULT_POD -- vault write database/roles/airflow-role \
    db_name=postgresql \
    creation_statements="CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}'; GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO \"{{name}}\";" \
    default_ttl="1h" \
    max_ttl="24h"

# Store ClickHouse credentials in KV
echo "Storing ClickHouse credentials..."
kubectl exec -n vault $VAULT_POD -- vault kv put kv/clickhouse \
    host="clickhouse.databases" \
    port="8123" \
    user="default" \
    password="clickhouse123" \
    database="analytics"

# Store Airflow connection for PostgreSQL (using dynamic creds path)
echo "Storing PostgreSQL connection for Airflow..."
kubectl exec -n vault $VAULT_POD -- vault kv put kv/airflow/connections/postgres_default \
    conn_type="postgres" \
    host="postgresql.databases" \
    port="5432" \
    schema="airflow" \
    login="airflow" \
    password="airflow123"

# Store Airflow connection for ClickHouse
echo "Storing ClickHouse connection for Airflow..."
kubectl exec -n vault $VAULT_POD -- vault kv put kv/airflow/connections/clickhouse_default \
    conn_type="http" \
    host="clickhouse.databases" \
    port="8123" \
    login="default" \
    password="clickhouse123" \
    schema="analytics"

# Enable Kubernetes auth method
echo "Enabling Kubernetes auth method..."
kubectl exec -n vault $VAULT_POD -- vault auth enable kubernetes || true

# Configure Kubernetes auth
echo "Configuring Kubernetes auth..."
kubectl exec -n vault $VAULT_POD -- sh -c 'vault write auth/kubernetes/config \
    kubernetes_host="https://$KUBERNETES_SERVICE_HOST:$KUBERNETES_SERVICE_PORT"'

# Create policy
echo "Creating Airflow policy..."
kubectl exec -n vault $VAULT_POD -- vault policy write airflow-policy - << 'EOF'
path "database/creds/airflow-role" {
  capabilities = ["read"]
}

path "kv/data/clickhouse" {
  capabilities = ["read"]
}

path "kv/data/airflow/connections/*" {
  capabilities = ["read", "list"]
}

path "kv/data/airflow/variables/*" {
  capabilities = ["read", "list"]
}

path "kv/metadata/airflow/*" {
  capabilities = ["list"]
}
EOF

# Create Kubernetes role for Airflow
echo "Creating Kubernetes role for Airflow..."
kubectl exec -n vault $VAULT_POD -- vault write auth/kubernetes/role/airflow \
    bound_service_account_names="*" \
    bound_service_account_namespaces=airflow \
    policies=airflow-policy \
    ttl=24h

echo "=== Vault configuration complete ==="
echo ""
echo "Test dynamic PostgreSQL credentials:"
echo "  kubectl exec -n vault vault-0 -- vault read database/creds/airflow-role"
echo ""
echo "Test ClickHouse credentials:"
echo "  kubectl exec -n vault vault-0 -- vault kv get kv/clickhouse"
