#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || ! -d "$1/.vercel/output/static" ]]; then
  echo "Expected a staged Vercel release directory." >&2
  exit 1
fi

version=8.30.1
case "$(uname -sm)" in
  "Linux x86_64")
    platform=linux_x64
    checksum=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb
    ;;
  "Darwin arm64")
    platform=darwin_arm64
    checksum=b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5
    ;;
  "Darwin x86_64")
    platform=darwin_x64
    checksum=dfe101a4db2255fc85120ac7f3d25e4342c3c20cf749f2c20a18081af1952709
    ;;
  *)
    echo "Unsupported Gitleaks runner platform." >&2
    exit 1
    ;;
esac

tools_dir=$(mktemp -d)
trap 'rm -rf -- "$tools_dir"' EXIT
asset="gitleaks_${version}_${platform}.tar.gz"
curl --fail --silent --show-error --location --retry 3 --max-time 60 \
  "https://github.com/gitleaks/gitleaks/releases/download/v$version/$asset" \
  --output "$tools_dir/$asset"
printf '%s  %s\n' "$checksum" "$tools_dir/$asset" | shasum -a 256 --check
tar -xzf "$tools_dir/$asset" -C "$tools_dir" gitleaks

# Keep the default rules. The catalog's list of public monitoring tools
# immediately follows the word "secrets" and trips the generic key rule.
cat > "$tools_dir/rules.toml" <<'TOML'
[extend]
useDefault = true

[[rules]]
id = "generic-api-key"

[[rules.allowlists]]
description = "Public monitoring stack listed in the homelab catalog entry"
condition = "AND"
regexTarget = "secret"
regexes = ['^Prometheus/Grafana/Loki$']
paths = ['(^|/)\.vercel/output/static/index\.html$']

# https://vercel.com/changelog/new-token-formats-and-secret-scanning
[[rules]]
id = "vercel-credential"
description = "Vercel prefixed token or API key"
regex = '''\b(vc[aikpr]_[A-Za-z0-9_-]{24,})\b'''
secretGroup = 1
keywords = ["vca_", "vci_", "vck_", "vcp_", "vcr_"]
TOML
scan_status=0
"$tools_dir/gitleaks" dir --config "$tools_dir/rules.toml" \
  --gitleaks-ignore-path "$tools_dir" --ignore-gitleaks-allow \
  --redact=100 --exit-code 23 "$1" >/dev/null 2>&1 || scan_status=$?
case "$scan_status" in
  0) echo "Gitleaks passed for the staged report." ;;
  23) echo "Gitleaks detected a potential secret in the staged report." >&2; exit 23 ;;
  *) echo "Gitleaks could not complete the staged report scan." >&2; exit 1 ;;
esac
