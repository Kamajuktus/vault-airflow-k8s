.PHONY: all cluster namespaces databases vault setup-vault airflow dags clean status test-vault

# Default target - deploy everything
all: cluster namespaces databases vault setup-vault airflow dags
	@echo "=== All components deployed ==="
	@echo ""
	@echo "Access URLs:"
	@echo "  Airflow UI: http://localhost:18080 (admin/admin123)"
	@echo "  Vault UI:   http://localhost:18200 (token: root)"
	@echo ""
	@echo "Run 'make status' to check pod status"
	@echo "Run 'make test-vault' to test Vault credentials"

# Create Kind cluster
cluster:
	@echo "=== Creating Kind cluster ==="
	kind create cluster --config kind/cluster-config.yaml || true
	kubectl cluster-info

# Create namespaces
namespaces:
	@echo "=== Creating namespaces ==="
	kubectl create namespace vault --dry-run=client -o yaml | kubectl apply -f -
	kubectl create namespace airflow --dry-run=client -o yaml | kubectl apply -f -
	kubectl create namespace databases --dry-run=client -o yaml | kubectl apply -f -

# Deploy databases using kubectl manifests
databases:
	@echo "=== Deploying PostgreSQL ==="
	kubectl apply -f postgresql/deployment.yaml
	@echo "=== Deploying ClickHouse ==="
	kubectl apply -f clickhouse/deployment.yaml
	@echo "Waiting for databases to be ready..."
	kubectl wait --for=condition=ready pod -l app=postgresql -n databases --timeout=180s
	kubectl wait --for=condition=ready pod -l app=clickhouse -n databases --timeout=300s

# Deploy Vault
vault:
	@echo "=== Deploying Vault ==="
	kubectl apply -f vault/deployment.yaml
	kubectl wait --for=condition=ready pod -l app=vault -n vault --timeout=120s

# Configure Vault secrets and policies
setup-vault:
	@echo "=== Configuring Vault ==="
	@VAULT_POD=$$(kubectl get pods -n vault -l app=vault -o jsonpath='{.items[0].metadata.name}'); \
	kubectl exec -n vault $$VAULT_POD -- vault secrets enable -path=kv kv-v2 || true; \
	kubectl exec -n vault $$VAULT_POD -- vault secrets enable database || true; \
	kubectl exec -n vault $$VAULT_POD -- vault write database/config/postgresql \
		plugin_name=postgresql-database-plugin \
		connection_url="postgresql://{{username}}:{{password}}@postgresql.databases.svc.cluster.local:5432/airflow?sslmode=disable" \
		allowed_roles="airflow-role" \
		username="postgres" \
		password="postgres123"; \
	kubectl exec -n vault $$VAULT_POD -- vault write database/roles/airflow-role \
		db_name=postgresql \
		creation_statements="CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}'; GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO \"{{name}}\";" \
		default_ttl="1h" \
		max_ttl="24h"; \
	kubectl exec -n vault $$VAULT_POD -- vault kv put kv/clickhouse \
		host="clickhouse.databases.svc.cluster.local" port="8123" user="default" password="clickhouse123" database="analytics"; \
	kubectl exec -n vault $$VAULT_POD -- vault kv put kv/airflow/connections/postgres_default \
		conn_type="postgres" host="postgresql.databases.svc.cluster.local" port="5432" schema="airflow" login="postgres" password="postgres123"; \
	kubectl exec -n vault $$VAULT_POD -- vault kv put kv/airflow/connections/clickhouse_default \
		conn_type="http" host="clickhouse.databases.svc.cluster.local" port="8123" login="default" password="clickhouse123" schema="analytics"; \
	kubectl exec -n vault $$VAULT_POD -- vault auth enable kubernetes || true; \
	kubectl exec -n vault $$VAULT_POD -- sh -c 'vault write auth/kubernetes/config kubernetes_host="https://$$KUBERNETES_SERVICE_HOST:$$KUBERNETES_SERVICE_PORT"'; \
	echo "Vault configuration complete"

# Deploy Airflow
airflow:
	@echo "=== Deploying Airflow ==="
	kubectl apply -f airflow/deployment.yaml
	@echo "Waiting for Airflow to be ready..."
	kubectl wait --for=condition=ready pod -l component=webserver -n airflow --timeout=300s

# Copy DAGs to Airflow
dags:
	@echo "=== Copying DAGs to Airflow ==="
	@SCHEDULER_POD=$$(kubectl get pods -n airflow -l component=scheduler -o jsonpath='{.items[0].metadata.name}'); \
	kubectl cp airflow/dags/test_postgres_dag.py airflow/$$SCHEDULER_POD:/opt/airflow/dags/; \
	kubectl cp airflow/dags/test_clickhouse_dag.py airflow/$$SCHEDULER_POD:/opt/airflow/dags/; \
	echo "DAGs copied successfully"

# Check status
status:
	@echo "=== Cluster Status ==="
	@echo ""
	@echo "--- Databases namespace ---"
	@kubectl get pods -n databases
	@echo ""
	@echo "--- Vault namespace ---"
	@kubectl get pods -n vault
	@echo ""
	@echo "--- Airflow namespace ---"
	@kubectl get pods -n airflow

# Test Vault credentials
test-vault:
	@echo "=== Testing Vault Credentials ==="
	@VAULT_POD=$$(kubectl get pods -n vault -l app=vault -o jsonpath='{.items[0].metadata.name}'); \
	echo ""; \
	echo "--- Dynamic PostgreSQL credentials ---"; \
	kubectl exec -n vault $$VAULT_POD -- vault read database/creds/airflow-role; \
	echo ""; \
	echo "--- ClickHouse credentials from KV ---"; \
	kubectl exec -n vault $$VAULT_POD -- vault kv get kv/clickhouse

# View logs
logs-airflow:
	kubectl logs -n airflow -l component=webserver --tail=100 -f

logs-vault:
	kubectl logs -n vault -l app=vault --tail=100 -f

# Clean up
clean:
	@echo "=== Cleaning up ==="
	kind delete cluster --name vault-airflow

# Destroy everything
destroy: clean
	@echo "=== Destroyed ==="
