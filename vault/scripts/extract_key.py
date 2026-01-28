#!/usr/bin/env python3
"""Extract private key from PFX certificate"""

import sys
from pathlib import Path

try:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.serialization import pkcs12, NoEncryption
    from cryptography.hazmat.backends import default_backend
except ImportError:
    print("ERROR: cryptography module not found. Install with: pip install cryptography", file=sys.stderr)
    sys.exit(1)

if len(sys.argv) < 3:
    print("Usage: python extract_key.py <pfx_file> <output_key> [password]", file=sys.stderr)
    sys.exit(1)

pfx_file = Path(sys.argv[1])
output_key = Path(sys.argv[2])
password = sys.argv[3].encode() if len(sys.argv) > 3 else b"temppass123"

try:
    # Read PFX file
    pfx_bytes = pfx_file.read_bytes()
    
    # Load key and certificate from PFX
    private_key, cert, certs = pkcs12.load_key_and_certificates(
        pfx_bytes, password, backend=default_backend()
    )
    
    if private_key is None:
        print("ERROR: No private key found in PFX file", file=sys.stderr)
        sys.exit(1)
    
    # Serialize private key to PEM format (PKCS#8)
    pem = private_key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=NoEncryption()
    )
    
    # Write PEM to file
    output_key.write_bytes(pem)
    print(f"SUCCESS: Private key extracted to {output_key}", file=sys.stderr)
    
except Exception as e:
    print(f"ERROR: {e}", file=sys.stderr)
    sys.exit(1)
