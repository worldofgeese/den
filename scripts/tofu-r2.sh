#!/usr/bin/env bash
# Run OpenTofu against the Cloudflare R2 remote-state backend.
# Usage: scripts/tofu-r2.sh <stack-dir> <tofu-args...>
set -euo pipefail

if [[ $# -lt 2 ]]; then
    echo "usage: $0 <stack-dir> <tofu-args...>" >&2
    exit 2
fi

stack_dir=$1
shift

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

if ! command -v gopass >/dev/null 2>&1; then
    echo "tofu-r2: gopass not found" >&2
    exit 1
fi

access_key_id=$(gopass show -o tokens/cloudflare/r2-tfstate/access-key-id)
secret_access_key=$(gopass show -o tokens/cloudflare/r2-tfstate/secret-access-key)

if [[ -z "$access_key_id" || -z "$secret_access_key" ]]; then
    echo "tofu-r2: R2 credentials missing from gopass under tokens/cloudflare/r2-tfstate/" >&2
    exit 1
fi

export AWS_ACCESS_KEY_ID="$access_key_id"
export AWS_SECRET_ACCESS_KEY="$secret_access_key"
export AWS_REGION="${AWS_REGION:-auto}"
export AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-auto}"
export AWS_EC2_METADATA_DISABLED=true

cd "$repo_root/$stack_dir"
exec nix run nixpkgs#opentofu -- "$@"
