#!/usr/bin/env bash
# Managed by Ansible — do not edit by hand (scripts/corvus_backup.sh).
# Nightly backup of the ENTIRE Corvus data dir (/var/lib/corvus on rasphermes):
# corvus.db, secrets/, certs/, nginx/, history/, geoip/ — everything.
# Local-only by design (user decision 2026-12-25): protects against volume
# deletion/corruption, NOT against SD-card death. Rotation keeps the newest
# $KEEP archives; older ones are deleted.
set -euo pipefail

SRC_DIR=/var/lib/corvus
DEST_DIR=/var/backups/corvus
KEEP=14

mkdir -p "$DEST_DIR"

ts="$(date +%Y%m%d-%H%M%S)"
archive="$DEST_DIR/corvus-data-$ts.tar.gz"

# -C /var/lib corvus -> archive contains a single top-level "corvus/" dir,
# so restoring is just: tar xzf archive -C / && move corvus/ into place.
tar -czf "$archive" -C /var/lib corvus

# Rotate: keep the newest $KEEP, delete the rest (sorted by mtime, newest first).
ls -1t "$DEST_DIR"/corvus-data-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)) | while IFS= read -r old; do
    rm -f -- "$old"
    echo "rotated out: $old"
done

size="$(du -h "$archive" | cut -f1)"
echo "$(date -Is) backup ok: $archive ($size)"