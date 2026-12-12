
_mq_go_cache="${XDG_CACHE_HOME:-$HOME/.cache}/mosquitomarchy"
export GOPATH="$_mq_go_cache/go"
export GOMODCACHE="$_mq_go_cache/go/pkg/mod"
export GOCACHE="$_mq_go_cache/go-build"

_mq_repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [[ -f "$_mq_repo/.mise.toml" ]]; then
  export MISE_TRUSTED_CONFIG_PATHS="${MISE_TRUSTED_CONFIG_PATHS:+$MISE_TRUSTED_CONFIG_PATHS:}$_mq_repo/.mise.toml"
fi
