# Vault + Airflow on Kubernetes - Windows Setup Script
# Run in PowerShell as Administrator

param(
    [Parameter(Position=0)]
    [ValidateSet("all", "cluster", "namespaces", "databases", "vault", "setup-vault", "airflow", "dags", "status", "test-vault", "clean", "help")]
    [string]$Command = "help"
)

$ErrorActionPreference = "Stop"

function Write-Step {
    param([string]$Message)
    Write-Host "`n=== $Message ===" -ForegroundColor Cyan
}

function Test-Prerequisites {
    Write-Step "Checking prerequisites"

    $missing = @()

    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
        $missing += "Docker Desktop (https://www.docker.com/products/docker-desktop/)"
    }
    if (-not (Get-Command kind -ErrorAction SilentlyContinue)) {
        $missing += "kind (choco install kind)"
    }
    if (-not (Get-Command kubectl -ErrorAction SilentlyContinue)) {
        $missing += "kubectl (choco install kubectl)"
    }
    if (-not (Get-Command helm -ErrorAction SilentlyContinue)) {
        $missing += "helm (choco install kubernetes-helm)"
    }

    if ($missing.Count -gt 0) {
        Write-Host "`nMissing prerequisites:" -ForegroundColor Red
        $missing | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
        Write-Host "`nInstall with: choco install kind kubectl kubernetes-helm -y" -ForegroundColor Green
        exit 1
    }

    # Check Docker is running
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    docker info 2>$null | Out-Null
    $ErrorActionPreference = $prev
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Docker is not running. Please start Docker Desktop." -ForegroundColor Red
        exit 1
    }

    Write-Host "All prerequisites OK" -ForegroundColor Green
}

function New-Cluster {
    Write-Step "Creating Kind cluster"
    
    # Check if cluster already exists
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $existing = kind get clusters 2>$null | Select-String "vault-airflow"
    
    if ($existing) {
        Write-Host "Cluster 'vault-airflow' already exists" -ForegroundColor Yellow
        Write-Host "Deleting old cluster..." -ForegroundColor Yellow
        
        # Delete existing cluster
        kind delete cluster --name vault-airflow 2>$null | Out-Null
        Start-Sleep -Seconds 5
    }
    
    $ErrorActionPreference = $prev
    
    Write-Host "Creating new cluster..." -ForegroundColor Yellow
    kind create cluster --config kind/cluster-config.yaml
    kubectl cluster-info
}

function New-Namespaces {
    Write-Step "Creating namespaces"
    kubectl create namespace vault --dry-run=client -o yaml | kubectl apply -f -
    kubectl create namespace airflow --dry-run=client -o yaml | kubectl apply -f -
    kubectl create namespace databases --dry-run=client -o yaml | kubectl apply -f -
}

function Generate-VaultTLSCertificates {
    Write-Step "Generating Vault TLS Certificates"
    
    # Get absolute paths from current location
    $certDir = (Get-Location).Path + "\vault\certs"
    $certScript = (Get-Location).Path + "\vault\scripts\generate-tls-certs.ps1"
    
    if (-not (Test-Path $certScript)) {
        Write-Host "Error: Certificate generation script not found at $certScript" -ForegroundColor Red
        exit 1
    }
    
    # Run the certificate generation script with the cert directory
    & $certScript -CertDir $certDir
    
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Warning: Certificate generation failed. Continuing with existing certificates if available..." -ForegroundColor Yellow
    }
}

function Create-VaultTLSSecret {
    Write-Step "Creating Vault TLS Secret in Kubernetes"
    
    $certDir = (Get-Location).Path + "\vault\certs"
    $certPath = $certDir + "\vault.crt"
    $keyPath = $certDir + "\vault.key"
    $pfxPath = $certDir + "\vault-tls.pfx"
    
    # Check which format exists
    $hasCertAndKey = (Test-Path $certPath) -and (Test-Path $keyPath)
    $hasPfx = Test-Path $pfxPath
    
    if (-not ($hasCertAndKey -or $hasPfx)) {
        Write-Host "Error: Certificate files not found at $certDir/" -ForegroundColor Red
        Write-Host "Ensure certificates have been generated before deploying Vault" -ForegroundColor Red
        exit 1
    }
    
    # Delete existing secret if it exists
    kubectl delete secret vault-tls -n vault --ignore-not-found=true 2>$null
    
    if ($hasCertAndKey) {
        Write-Host "Using PEM format certificates..." -ForegroundColor Yellow
        # Create the TLS secret from the certificate and key
        kubectl create secret tls vault-tls `
            --cert=$certPath `
            --key=$keyPath `
            -n vault
    } else {
        Write-Host "Using PFX format certificate..." -ForegroundColor Yellow
        # For PFX, we need to create a generic secret and update the deployment
        $pfxBytes = [System.IO.File]::ReadAllBytes($pfxPath)
        $pfxBase64 = [System.Convert]::ToBase64String($pfxBytes)
        
        # Create secret with PFX data
        $secretYaml = @"
apiVersion: v1
kind: Secret
metadata:
  name: vault-tls
  namespace: vault
type: Opaque
data:
  tls.pfx: $pfxBase64
"@
        
        $secretYaml | kubectl apply -f -
    }
    
    Write-Host "Vault TLS secret created successfully" -ForegroundColor Green
}

function Install-Databases {
    Write-Step "Deploying PostgreSQL"
    kubectl apply -f postgresql/deployment.yaml

    Write-Host "Waiting for PostgreSQL pod to start..."
    Start-Sleep -Seconds 10
    
    Write-Host "Waiting for PostgreSQL to be ready..."
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    kubectl wait --for=condition=ready pod -l app=postgresql -n databases --timeout=180s 2>$null
    $ErrorActionPreference = $prev
    
    Start-Sleep -Seconds 5
}

function Install-Vault {
    Write-Step "Deploying Vault"
    kubectl apply -f vault/deployment.yaml
    
    Write-Host "Waiting for Vault pod to start..."
    Start-Sleep -Seconds 15
    
    Write-Host "Waiting for Vault to be ready..."
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    kubectl wait --for=condition=ready pod -l app=vault -n vault --timeout=180s 2>$null
    $ErrorActionPreference = $prev
    
    # Check if pod exists and show status for debugging if needed
    $vaultPod = kubectl get pods -n vault -l app=vault -o jsonpath='{.items[0].metadata.name}' 2>$null
    if ($vaultPod) {
        Write-Host "Vault pod: $vaultPod" -ForegroundColor Yellow
        Write-Host "Checking pod status..." -ForegroundColor Yellow
        kubectl describe pod $vaultPod -n vault | Select-String -Pattern "Conditions:" -Context 0,10
    }
    
    Start-Sleep -Seconds 5
}

function Initialize-Vault {
    Write-Step "Configuring Vault"

    $vaultPod = kubectl get pods -n vault -l app=vault -o jsonpath='{.items[0].metadata.name}' 2>$null
    
    if (-not $vaultPod) {
        Write-Host "Vault pod not found. Waiting longer..." -ForegroundColor Yellow
        Start-Sleep -Seconds 10
        $vaultPod = kubectl get pods -n vault -l app=vault -o jsonpath='{.items[0].metadata.name}'
    }

    # Enable secrets engines
    kubectl exec -n vault $vaultPod -- vault secrets enable -path=kv kv-v2 2>$null
    kubectl exec -n vault $vaultPod -- vault secrets enable database 2>$null

    # Configure PostgreSQL
    kubectl exec -n vault $vaultPod -- vault write database/config/postgresql `
        plugin_name=postgresql-database-plugin `
        connection_url="postgresql://{{username}}:{{password}}@postgresql.databases.svc.cluster.local:5432/airflow?sslmode=disable" `
        allowed_roles="airflow-role" `
        username="postgres" `
        password="postgres123"

    # Create PostgreSQL role
    kubectl exec -n vault $vaultPod -- vault write database/roles/airflow-role `
        db_name=postgresql `
        creation_statements="CREATE ROLE \`"{{name}}\`" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}'; GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO \`"{{name}}\`";" `
        default_ttl="1h" `
        max_ttl="24h"

    # Store PostgreSQL credentials
    kubectl exec -n vault $vaultPod -- vault kv put kv/postgres `
        host="postgresql.databases.svc.cluster.local" `
        port="5432" `
        user="postgres" `
        password="postgres123" `
        database="airflow"

    # Store Airflow connections
    kubectl exec -n vault $vaultPod -- vault kv put kv/airflow/connections/postgres_default `
        conn_type="postgres" `
        host="postgresql.databases.svc.cluster.local" `
        port="5432" `
        schema="airflow" `
        login="postgres" `
        password="postgres123"

    # Enable Kubernetes auth
    kubectl exec -n vault $vaultPod -- vault auth enable kubernetes 2>$null
    kubectl exec -n vault $vaultPod -- sh -c 'vault write auth/kubernetes/config kubernetes_host="https://$KUBERNETES_SERVICE_HOST:$KUBERNETES_SERVICE_PORT"'

    Write-Host "Vault configuration complete" -ForegroundColor Green
}

function Install-Airflow {
    Write-Step "Deploying Airflow"
    kubectl apply -f airflow/deployment.yaml

    Write-Host "Waiting for Airflow to be ready..."
    kubectl wait --for=condition=ready pod -l component=webserver -n airflow --timeout=600s 2>$null
    Start-Sleep -Seconds 10
}

function Copy-Dags {
    Write-Step "Copying DAGs to Airflow"

    # Wait for scheduler pod to be ready
    Write-Host "Waiting for scheduler pod..."
    kubectl wait --for=condition=ready pod -l component=scheduler -n airflow --timeout=120s 2>$null
    Start-Sleep -Seconds 5

    $schedulerPod = kubectl get pods -n airflow -l component=scheduler -o jsonpath='{.items[0].metadata.name}' 2>$null
    
    if (-not $schedulerPod) {
        Write-Host "Scheduler pod not found. Waiting longer..." -ForegroundColor Yellow
        Start-Sleep -Seconds 10
        $schedulerPod = kubectl get pods -n airflow -l component=scheduler -o jsonpath='{.items[0].metadata.name}'
    }

    Write-Host "Copying DAGs to pod: $schedulerPod" -ForegroundColor Yellow
    
    Get-ChildItem airflow/dags/*.py | ForEach-Object {
        $fileName = $_.Name
        $fileContent = Get-Content $_.FullName -Raw
        Write-Host "Copying $fileName"
        
        # Use kubectl exec with cat to write the file
        $encodedContent = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($fileContent))
        kubectl exec -n airflow $schedulerPod -- bash -c "echo '$encodedContent' | base64 -d > /opt/airflow/dags/$fileName"
    }
    
    Write-Host "DAGs copied successfully" -ForegroundColor Green
}

function Get-Status {
    Write-Step "Cluster Status"

    Write-Host "`n--- Databases namespace ---" -ForegroundColor Yellow
    kubectl get pods -n databases

    Write-Host "`n--- Vault namespace ---" -ForegroundColor Yellow
    kubectl get pods -n vault

    Write-Host "`n--- Airflow namespace ---" -ForegroundColor Yellow
    kubectl get pods -n airflow
}

function Test-Vault {
    Write-Step "Testing Vault Credentials"

    $vaultPod = kubectl get pods -n vault -l app=vault -o jsonpath='{.items[0].metadata.name}'

    Write-Host "`n--- Dynamic PostgreSQL credentials ---" -ForegroundColor Yellow
    kubectl exec -n vault $vaultPod -- vault read database/creds/airflow-role

    Write-Host "`n--- ClickHouse credentials from KV ---" -ForegroundColor Yellow
    kubectl exec -n vault $vaultPod -- vault kv get kv/clickhouse
}

function Remove-Cluster {
    Write-Step "Cleaning up"
    kind delete cluster --name vault-airflow
}

function Show-Help {
    Write-Host @"

Vault + Airflow on Kubernetes - Setup Script

Usage: .\setup.ps1 <command>

Commands:
  all         Deploy everything (default workflow)
  cluster     Create Kind cluster
  namespaces  Create Kubernetes namespaces
  databases   Deploy PostgreSQL and ClickHouse
  vault       Deploy Vault
  setup-vault Configure Vault secrets and policies
  airflow     Deploy Airflow
  dags        Copy test DAGs to Airflow
  status      Show pods status
  test-vault  Test Vault credentials
  clean       Delete the cluster
  help        Show this help

Examples:
  .\setup.ps1 all         # Deploy everything
  .\setup.ps1 status      # Check status
  .\setup.ps1 clean       # Remove cluster

Access URLs (after deployment):
  Airflow UI: http://localhost:18080 (admin / admin123)
  Vault UI:   http://localhost:18200 (token: root)

"@ -ForegroundColor White
}

function Install-All {
    Test-Prerequisites
    New-Cluster
    New-Namespaces
    Install-Databases
    Install-Vault
    Initialize-Vault
    Install-Airflow
    Copy-Dags

    Write-Host "`n" -NoNewline
    Write-Step "Deployment Complete!"
    Write-Host @"

Access URLs:
  Airflow UI: http://localhost:18080 (admin / admin123)
  Vault UI:   http://localhost:18200 (token: root)

Run '.\setup.ps1 status' to check pod status
Run '.\setup.ps1 test-vault' to test Vault credentials

"@ -ForegroundColor Green
}

# Main execution
switch ($Command) {
    "all"         { Install-All }
    "cluster"     { New-Cluster }
    "namespaces"  { New-Namespaces }
    "databases"   { Install-Databases }
    "vault"       { Install-Vault }
    "setup-vault" { Initialize-Vault }
    "airflow"     { Install-Airflow }
    "dags"        { Copy-Dags }
    "status"      { Get-Status }
    "test-vault"  { Test-Vault }
    "clean"       { Remove-Cluster }
    "help"        { Show-Help }
    default       { Show-Help }
}
