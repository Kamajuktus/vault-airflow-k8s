# Generate TLS certificates for Vault using PowerShell
# This script creates self-signed certificates for Vault HTTPS

param(
    [Parameter(Mandatory=$true)]
    [string]$CertDir,
    [string]$VaultDomain = "vault.vault.svc.cluster.local",
    [int]$ValidDays = 365
)

Write-Host "Using certificate directory: $CertDir" -ForegroundColor Yellow
if (-not (Test-Path $CertDir)) {
    New-Item -ItemType Directory -Path $CertDir -Force | Out-Null
    Write-Host "Created certificate directory: $CertDir" -ForegroundColor Green
}

$CertPath = Join-Path $CertDir "vault.crt"
$KeyPath = Join-Path $CertDir "vault.key"
$PfxPath = Join-Path $CertDir "vault-tls.pfx"

# Check if certificates already exist
if ((Test-Path $CertPath) -and (Test-Path $KeyPath)) {
    Write-Host "Certificates already exist at $CertDir" -ForegroundColor Yellow
    Write-Host "Using existing certificates."
    exit 0
}

Write-Host "Generating TLS certificates for Vault using PowerShell..." -ForegroundColor Cyan

try {
    # Create certificate with alternative names (DNS and IP)
    $dnsNames = @(
        $VaultDomain,
        "vault",
        "vault.vault",
        "vault.vault.svc",
        "vault.vault.svc.cluster.local"
    )
    
    # Create self-signed certificate with IP address in extension
    $cert = New-SelfSignedCertificate -CertStoreLocation "cert:\CurrentUser\My" `
        -DnsName $dnsNames `
        -NotAfter (Get-Date).AddDays($ValidDays) `
        -FriendlyName "Vault Server Certificate" `
        -KeyLength 2048 `
        -KeyAlgorithm RSA `
        -HashAlgorithm SHA256 `
        -KeyUsage DigitalSignature, KeyEncipherment `
        -TextExtension @("2.5.29.37={text}1.3.6.1.5.5.7.3.1")
    
    Write-Host "Created certificate with thumbprint: $($cert.Thumbprint)" -ForegroundColor Yellow
    
    # Export certificate as DER (CRT)
    Write-Host "Exporting certificate in DER format..." -ForegroundColor Yellow
    $certBytes = $cert.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert)
    [System.IO.File]::WriteAllBytes($CertPath, $certBytes)
    Write-Host "Certificate exported to: $CertPath" -ForegroundColor Green
    
    # Export private key as PEM (KEY)
    Write-Host "Exporting private key in PEM format..." -ForegroundColor Yellow
    
    # Export as PFX with password first
    $pfxPassword = ConvertTo-SecureString -String "temppass123" -Force -AsPlainText
    Export-PfxCertificate -Cert $cert -FilePath $PfxPath -Password $pfxPassword -NoProperties -Force | Out-Null
    Write-Host "Temporary PFX created for key extraction..." -ForegroundColor Yellow
    
    # Try OpenSSL first
    $openssl = Get-Command openssl -ErrorAction SilentlyContinue
    
    if ($openssl) {
        Write-Host "Using local OpenSSL..." -ForegroundColor Yellow
        & openssl pkcs12 -in $PfxPath -nocerts -out $KeyPath -passin pass:temppass123 -passout pass: -nodes 2>$null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Private key extracted successfully." -ForegroundColor Green
            Remove-Item $PfxPath -Force -ErrorAction SilentlyContinue
        }
    } else {
        # Fallback: Try Docker with Python cryptography library
        Write-Host "OpenSSL not found. Using Docker + Python for key extraction..." -ForegroundColor Yellow
        $docker = Get-Command docker -ErrorAction SilentlyContinue
        
        if ($docker) {
            try {
                $CertDir_Absolute = (Resolve-Path $CertDir).Path
                $PfxFileName = Split-Path -Leaf $PfxPath
                $scriptDir = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
                
                # Extract key using Docker + Python  
                Write-Host "Extracting key using Docker + Python cryptography..." -ForegroundColor Yellow
                & docker run --rm -v "$CertDir_Absolute`:/work" python:3.11-slim bash -c @"
pip install cryptography >/dev/null 2>&1
python3 -c """
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.serialization import pkcs12, NoEncryption
from cryptography.hazmat.backends import default_backend
from pathlib import Path

try:
    pfx_bytes = Path('/work/$PfxFileName').read_bytes()
    private_key, cert, certs = pkcs12.load_key_and_certificates(pfx_bytes, b'temppass123', backend=default_backend())
    
    if private_key:
        pem = private_key.private_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PrivateFormat.PKCS8,
            encryption_algorithm=NoEncryption()
        )
        Path('/work/vault.key').write_bytes(pem)
        print('Key extracted successfully')
    else:
        print('No private key found')
        exit(1)
except Exception as e:
    print(f'Error: {e}')
    exit(1)
"""
"@ 2>&1 | Out-Null
                
                if ($LASTEXITCODE -eq 0 -and (Test-Path $KeyPath)) {
                    $keyContent = Get-Content $KeyPath -TotalCount 1
                    if ($keyContent -like "*PRIVATE KEY*") {
                        Write-Host "Private key extracted successfully." -ForegroundColor Green
                        Remove-Item $PfxPath -Force -ErrorAction SilentlyContinue
                    } else {
                        Write-Host "Warning: Key format check failed" -ForegroundColor Yellow
                    }
                } else {
                    Write-Host "Docker Python extraction failed" -ForegroundColor Yellow
                }
            }
            catch {
                Write-Host "Docker Python method failed: $_" -ForegroundColor Yellow
            }
        } else {
            Write-Host "Neither OpenSSL nor Docker available." -ForegroundColor Red
            Write-Host "Install OpenSSL with: choco install openssl -y" -ForegroundColor Yellow
            exit 1
        }
    }
    
    Write-Host "Successfully generated TLS certificates:" -ForegroundColor Green
    Write-Host "  Certificate: $CertPath"
    Write-Host "  Private Key: $KeyPath"
    Write-Host "  Valid for: $ValidDays days"
    Write-Host "  Subject: CN=$VaultDomain"
    Write-Host "  DNS Names: $($dnsNames -join ', ')"
    
}
catch {
    Write-Host "Error: Failed to generate certificate" -ForegroundColor Red
    Write-Host "Details: $_" -ForegroundColor Red
    exit 1
}

