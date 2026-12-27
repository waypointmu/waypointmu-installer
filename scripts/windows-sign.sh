#!/usr/bin/env bash
# Authenticode-signs one file with Azure Artifact Signing, using Microsoft's `sign` tool and the `az` login.
#   scripts/windows-sign.sh FILE
set -euo pipefail
f=$1
sign code artifact-signing "$(basename "$f")" --base-directory "$(cygpath -w "$(cd "$(dirname "$f")" && pwd)")" \
  --artifact-signing-endpoint https://eus.codesigning.azure.net/ \
  --artifact-signing-account waypointmu-signing \
  --artifact-signing-certificate-profile windows-public-profile \
  --azure-credential-type azure-cli
