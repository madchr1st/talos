#!/usr/bin/env bash
# Make a kubeconfig with short-lived ServiceAccount tokens for the local agent user.
#
# Run this as your own user. It uses your admin kubeconfig to request the tokens.
# The agent user never gets your admin kubeconfig.
#
# Sources file (default ~/.config/agent-kube/sources), one line per cluster:
#   <context> <namespace> <serviceaccount> [duration]
# Example:
#   aarau-talos01 agent-readonly agent-readonly 720h
#
# Usage: scripts/agent-kubeconfig.sh [sources-file]
# Env:   AGENT_USER (default: agent)
set -euo pipefail

SOURCES="${1:-$HOME/.config/agent-kube/sources}"
AGENT_USER="${AGENT_USER:-agent}"
AGENT_HOME="$(getent passwd "$AGENT_USER" | cut -d: -f6)"

if [ -z "$AGENT_HOME" ]; then
  echo "User $AGENT_USER does not exist." >&2
  exit 1
fi
if [ ! -r "$SOURCES" ]; then
  echo "Sources file $SOURCES not found." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
out="$work/config"
first=""

while read -r ctx ns sa dur; do
  case "$ctx" in ''|'#'*) continue ;; esac
  dur="${dur:-720h}"

  server="$(kubectl config view --raw --flatten --minify --context "$ctx" -o jsonpath='{.clusters[0].cluster.server}')"
  ca="$(kubectl config view --raw --flatten --minify --context "$ctx" -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')"
  token="$(kubectl --context "$ctx" -n "$ns" create token "$sa" --duration="$dur")"

  if [ -n "$ca" ]; then
    printf '%s' "$ca" | base64 -d > "$work/ca.crt"
    kubectl config --kubeconfig="$out" set-cluster "$ctx" --server="$server" \
      --certificate-authority="$work/ca.crt" --embed-certs=true >/dev/null
  else
    kubectl config --kubeconfig="$out" set-cluster "$ctx" --server="$server" >/dev/null
  fi
  kubectl config --kubeconfig="$out" set-credentials "$ctx-$sa" --token="$token" >/dev/null
  kubectl config --kubeconfig="$out" set-context "$ctx" --cluster="$ctx" --user="$ctx-$sa" >/dev/null

  exp="$(printf '%s' "$token" | cut -d. -f2 | tr '_-' '/+' | base64 -d 2>/dev/null | jq -r '.exp | todate' || echo unknown)"
  echo "$ctx: $ns/$sa, token expires $exp"
  first="${first:-$ctx}"
done < "$SOURCES"

if [ -z "$first" ]; then
  echo "No entries in $SOURCES." >&2
  exit 1
fi
kubectl config --kubeconfig="$out" use-context "$first" >/dev/null

sudo install -d -o "$AGENT_USER" -g "$AGENT_USER" -m 700 "$AGENT_HOME/.kube"
sudo install -o "$AGENT_USER" -g "$AGENT_USER" -m 600 "$out" "$AGENT_HOME/.kube/config"
echo "Wrote $AGENT_HOME/.kube/config"
