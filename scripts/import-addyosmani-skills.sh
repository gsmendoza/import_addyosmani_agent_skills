#!/usr/bin/env bash
# Imports Addy Osmani agent skills into ~/.cursor/skills/addyosmani with ao- namespacing.
# Spec: docs/specs/2026-05-06.md (repository root).

set -euo pipefail

readonly PREFIX="${ADDYOSMANI_SKILL_PREFIX:-ao-}"
REPO="${ADDYOSMANI_AGENT_SKILLS_REPO:-$HOME/repos/addyosmani/agent-skills}"
SOURCE="$REPO/skills"
DEST="$HOME/.cursor/skills/addyosmani"

usage() {
  echo "Usage: ${0##*/} [--dry-run]" >&2
  echo "Env: ADDYOSMANI_AGENT_SKILLS_REPO (default: ~/repos/addyosmani/agent-skills)" >&2
  echo "     ADDYOSMANI_SKILL_PREFIX (default: ao-)" >&2
}

dry_run=false
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi
if [[ "${1:-}" == "--dry-run" ]]; then
  dry_run=true
fi
if [[ -n "${1:-}" && "$1" != "--dry-run" ]]; then
  usage
  exit 1
fi

if [[ ! -d "$SOURCE" ]]; then
  echo "error: skills directory not found: $SOURCE" >&2
  exit 1
fi
SOURCE="$(cd "$SOURCE" && pwd)"
REPO="$(cd "$REPO" && pwd)"

mapfile -t _skill_dirs < <(find "$SOURCE" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | sort)
count="${#_skill_dirs[@]}"
if [[ "$count" -eq 0 ]]; then
  echo "error: no skill directories under $SOURCE" >&2
  exit 1
fi

echo "Source:    $SOURCE"
echo "Repo:      $REPO"
echo "Target:    $DEST"
echo "Skills:    $count"

if $dry_run; then
  echo "Dry run: no files copied or removed."
  exit 0
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/addyosmani-skills-import.XXXXXX")"
cleanup() {
  if [[ -n "${TMP:-}" && -d "$TMP" ]]; then
    rm -rf "$TMP"
  fi
}
trap cleanup EXIT

cp -a "$SOURCE/." "$TMP/"

# shellcheck disable=SC2317
python3 - "$TMP" "$PREFIX" <<'PY'
import os
import re
import sys
import uuid

def main():
    tmp = sys.argv[1]
    prefix = sys.argv[2]
    if not prefix:
        print("error: empty prefix", file=sys.stderr)
        sys.exit(1)

    children = [
        name
        for name in os.listdir(tmp)
        if os.path.isdir(os.path.join(tmp, name)) and not name.startswith(".")
    ]
    children.sort()
    if not children:
        print("error: staging directory is empty after copy", file=sys.stderr)
        sys.exit(1)

    for name in children:
        if name.startswith(prefix):
            print(f"error: skill folder already prefixed ({prefix!r}): {name}", file=sys.stderr)
            sys.exit(1)

    slugs = children
    marker = f".import-tmp-{uuid.uuid4().hex}"

    # Two-phase rename so intermediate names never collide with final ao-* names.
    for s in slugs:
        os.rename(os.path.join(tmp, s), os.path.join(tmp, s + marker))
    for s in slugs:
        os.rename(os.path.join(tmp, s + marker), os.path.join(tmp, prefix + s))

    pairs = [(s, prefix + s) for s in slugs]
    pairs.sort(key=lambda p: len(p[0]), reverse=True)

    def build_pattern(old):
        return re.compile(
            r"(?<![a-z0-9-])" + re.escape(old) + r"(?![a-z0-9-])"
        )

    patterns = [(build_pattern(old), new) for old, new in pairs]

    binary_suffixes = (
        ".png",
        ".jpg",
        ".jpeg",
        ".gif",
        ".webp",
        ".ico",
        ".woff",
        ".woff2",
        ".ttf",
        ".eot",
        ".pdf",
        ".zip",
    )

    def is_skipped_binary(filename):
        lower = filename.lower()
        return any(lower.endswith(s) for s in binary_suffixes)

    changed_files = 0
    for root, _dirs, files in os.walk(tmp):
        for fname in files:
            path = os.path.join(root, fname)
            if is_skipped_binary(fname):
                continue
            try:
                raw = open(path, "rb").read()
            except OSError as e:
                print(f"error: cannot read {path}: {e}", file=sys.stderr)
                sys.exit(1)
            if b"\x00" in raw[:8192]:
                continue
            try:
                text = raw.decode("utf-8")
            except UnicodeDecodeError:
                continue
            new_text = text
            for rx, sub in patterns:
                new_text = rx.sub(sub, new_text)
            if new_text != text:
                with open(path, "w", encoding="utf-8", newline="") as fh:
                    fh.write(new_text)
                changed_files += 1

    renamed_files = 0
    for s in slugs:
        skill_home = os.path.join(tmp, prefix + s)
        for root, _dirs, files in os.walk(skill_home):
            for fname in files:
                base, ext = os.path.splitext(fname)
                if base != s:
                    continue
                old_path = os.path.join(root, fname)
                new_path = os.path.join(root, prefix + s + ext)
                if old_path != new_path:
                    os.rename(old_path, new_path)
                    renamed_files += 1

    # Verification: no legacy slug tokens may remain.
    failures = []
    for old, _new in pairs:
        rx = build_pattern(old)
        for root, _dirs, files in os.walk(tmp):
            for fname in files:
                path = os.path.join(root, fname)
                if is_skipped_binary(fname):
                    continue
                try:
                    raw = open(path, "rb").read()
                except OSError:
                    continue
                if b"\x00" in raw[:8192]:
                    continue
                try:
                    text = raw.decode("utf-8")
                except UnicodeDecodeError:
                    continue
                if rx.search(text):
                    for match in rx.finditer(text):
                        failures.append(f"  {path}: legacy slug {old!r} at {match.start()}")

    if failures:
        print("error: prefix migration incomplete (legacy slugs still present):", file=sys.stderr)
        print("\n".join(failures[:50]), file=sys.stderr)
        if len(failures) > 50:
            print(f"  ... and {len(failures) - 50} more", file=sys.stderr)
        sys.exit(1)

    print(f"Rewrote text in {changed_files} file(s); renamed {renamed_files} file(s) to match prefix.")


if __name__ == "__main__":
    main()
PY

mkdir -p "$HOME/.cursor/skills"
rm -rf "$DEST"
mv "$TMP" "$DEST"
trap - EXIT
unset TMP

echo "Installed to $DEST ($count skills, prefix $(printf '%q' "$PREFIX"))."
