#!/usr/bin/env bash
# Email addresses are personal data and stay out of Git: the server reads them
# from 1Password (deploy/k8s/onepassword.yaml). Reads rendered manifests, or
# any text, on stdin and fails if it holds anything shaped like an address.
# Reserved example domains (RFC 2606) are allowed so docs can show the shape.
set -euo pipefail

found=$(
    grep -noE '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' \
        | grep -viE '@([A-Za-z0-9-]+\.)*(example\.(com|org|net)|example|test|invalid)$' || true
)

if [ -n "$found" ]; then
    # Print only line numbers, so the log does not repeat the address.
    echo "::error::email address found in deploy/k8s; put it in 1Password and map it in from a Secret (lines: $(cut -d: -f1 <<<"$found" | paste -sd, -))"
    exit 1
fi
echo "no email addresses in the rendered manifests"
