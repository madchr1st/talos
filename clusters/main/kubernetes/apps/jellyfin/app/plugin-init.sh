#!/bin/sh
# Runs as initContainer before Jellyfin starts.
#
# 1. Remove old plugin versions. A plugin update installs the new version next to the old one. Jellyfin 12 then
#    loads both, and the LDAP plugin fails to save its config (InvalidCastException between the two versions).
#    The failed save truncates LDAP-Auth.xml, and LDAP login stops.
# 2. Copy the LDAP plugin config from Git (Secret jellyfin-ldap-auth). Changes in the web UI do not persist.

cd /data/plugins || exit 0

for guid in $(jq -r '.guid' */meta.json 2>/dev/null | sort -u); do
  for meta in */meta.json; do
    if [ "$(jq -r '.guid' "$meta")" = "$guid" ]; then
      printf '%s\t%s\n' "$(jq -r '.version' "$meta")" "$(dirname "$meta")"
    fi
  done | sort -V | head -n -1 | cut -f2- | while IFS= read -r dir; do
    echo "plugin-init: remove old plugin version: $dir"
    rm -rf -- "/data/plugins/$dir"
  done
done

mkdir -p /data/plugins/configurations
cp /ldap-auth/LDAP-Auth.xml /data/plugins/configurations/LDAP-Auth.xml
echo "plugin-init: LDAP-Auth.xml copied from Git"
