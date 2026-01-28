#!/usr/bin/env python3
"""Extract private key from PFX"""
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.serialization import pkcs12, NoEncryption
from cryptography.hazmat.backends import default_backend
from pathlib import Path

pfx_bytes = Path('/work/vault-tls.pfx').read_bytes()
private_key, cert, certs = pkcs12.load_key_and_certificates(
    pfx_bytes, b'temppass123', backend=default_backend()
)

if private_key:
    pem = private_key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=NoEncryption()
    )
    Path('/work/vault.key').write_bytes(pem)
    print('KEY EXTRACTED')
else:
    print('NO KEY FOUND')
