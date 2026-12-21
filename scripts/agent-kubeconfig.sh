#!/usr/bin/env bash
# Make the kubeconfig for AI agents (Claude Code) from read-only ServiceAccount tokens.
#
# Run this as your own user in a normal terminal. It uses your admin kubeconfig to get the tokens.
# The agents get only the output file, never your admin kubeconfig.
#
# Sources file (default ~/.config/agent-kube/sources), one line per cluster:
#   <context> <namespace> <serviceaccount> [duration]
# Example:
#   aarau-talos01 agent-readonly agent-readonly
#
# Token: if the Secret <serviceaccount>-token exists in <namespace>, the script uses its token (no expiry).
# If not, it requests a token with <duration> (default 8760h). The API server can make the duration shorter.
#
# Usage: scripts/agent-kubeconfig.sh [sources-file] [output-file]
set -euo pipefail

SOURCES="${1:-$HOME/.config/agent-kube/sources}"
OUT="${2:-$HOME/.config/agent-kube/config}"

if [ ! -r "$SOURCES" ]; then
  echo "Sources file $SOURCES not found." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
tmp="$work/config"
first=""

while read -r ctx ns sa dur; do
  case "$ctx" in ''|'#'*) continue ;; esac

  server="$(kubectl config view --raw --flatten --minify --context "$ctx" -o jsonpath='{.clusters[0].cluster.server}')"
  ca="$(kubectl config view --raw --flatten --minify --context "$ctx" -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')"

  if kubectl --context "$ctx" -n "$ns" get secret "$sa-token" >/dev/null 2>&1; then
    token="$(kubectl --context "$ctx" -n "$ns" get secret "$sa-token" -o jsonpath='{.data.token}' | base64 -d)"
  else
    token="$(kubectl --context "$ctx" -n "$ns" create token "$sa" --duration="${dur:-8760h}")"
  fi
  if [ -z "$token" ]; then
    echo "$ctx: no token for $ns/$sa." >&2
    exit 1
  fi

  if [ -n "$ca" ]; then
    printf '%s' "$ca" | base64 -d > "$work/ca.crt"
    kubectl config --kubeconfig="$tmp" set-cluster "$ctx" --server="$server" \
      --certificate-authority="$work/ca.crt" --embed-certs=true >/dev/null
  else
    kubectl config --kubeconfig="$tmp" set-cluster "$ctx" --server="$server" >/dev/null
  fi
  kubectl config --kubeconfig="$tmp" set-credentials "$ctx-$sa" --token="$token" >/dev/null
  kubectl config --kubeconfig="$tmp" set-context "$ctx" --cluster="$ctx" --user="$ctx-$sa" >/dev/null

  payload="$(printf '%s' "$token" | cut -d. -f2 | tr '_-' '/+')"
  while [ $(( ${#payload} % 4 )) -ne 0 ]; do payload="$payload="; done
  exp="$(printf '%s' "$payload" | base64 -d | jq -r '.exp // empty | todate')"
  echo "$ctx: $ns/$sa, token expires: ${exp:-never}"
  first="${first:-$ctx}"
done < "$SOURCES"

if [ -z "$first" ]; then
  echo "No entries in $SOURCES." >&2
  exit 1
fi
kubectl config --kubeconfig="$tmp" use-context "$first" >/dev/null

install -d -m 700 "$(dirname "$OUT")"
install -m 600 "$tmp" "$OUT"
echo "Wrote $OUT"
