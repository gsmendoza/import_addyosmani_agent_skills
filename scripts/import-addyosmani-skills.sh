#!/usr/bin/env bash
# Imports Addy Osmani agent skills into ~/.cursor/rules (rules) and ~/.cursor/skills (thin
# skills that point at those rules). ao- namespaced. See docs/specs/2026-05-06-skills-point-to-rules.md.

set -euo pipefail

readonly PREFIX="${ADDYOSMANI_SKILL_PREFIX:-ao-}"
REPO="${ADDYOSMANI_AGENT_SKILLS_REPO:-$HOME/repos/addyosmani/agent-skills}"
SOURCE="$REPO/skills"
DEST="$HOME/.cursor/rules"
SKILLS_DEST="${ADDYOSMANI_CURSOR_SKILLS:-$HOME/.cursor/skills}"

usage() {
  echo "Usage: ${0##*/} [--dry-run]" >&2
  echo "Env: ADDYOSMANI_AGENT_SKILLS_REPO (default: ~/repos/addyosmani/agent-skills)" >&2
  echo "     ADDYOSMANI_SKILL_PREFIX (default: ao-)" >&2
  echo "     ADDYOSMANI_CURSOR_SKILLS (default: ~/.cursor/skills)" >&2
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
DEST="$(mkdir -p "$DEST" && cd "$DEST" && pwd)"
SKILLS_DEST="$(mkdir -p "$SKILLS_DEST" && cd "$SKILLS_DEST" && pwd)"

mapfile -t _skill_dirs < <(find "$SOURCE" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | sort)
count="${#_skill_dirs[@]}"
if [[ "$count" -eq 0 ]]; then
  echo "error: no skill directories under $SOURCE" >&2
  exit 1
fi

echo "Source:         $SOURCE"
echo "Repo:           $REPO"
echo "Rules target:   $DEST"
echo "Skills target:  $SKILLS_DEST"
echo "Upstream skills: $count"
echo "Prefix:         $PREFIX"

dry_flag=0
if $dry_run; then
  dry_flag=1
  echo "Dry run: no files removed or written."
fi

# shellcheck disable=SC2317
python3 - "$SOURCE" "$DEST" "$SKILLS_DEST" "$PREFIX" "$dry_flag" <<'PY'
import os
import re
import shutil
import sys
from typing import List, Tuple

SENTINEL = ".import-addyosmani-skills"


def split_frontmatter(text: str) -> Tuple[str, str]:
    """First YAML block --- ... --- is verbatim frontmatter; rest is body."""
    lines = text.splitlines(keepends=True)
    if not lines or lines[0].strip() != "---":
        return "", text
    end_idx = None
    for i in range(1, len(lines)):
        if lines[i].strip() == "---":
            end_idx = i
            break
    if end_idx is None:
        return "", text
    front = "".join(lines[: end_idx + 1])
    body = "".join(lines[end_idx + 1 :])
    return front, body


def build_pattern(old: str):
    return re.compile(r"(?<![a-z0-9-])" + re.escape(old) + r"(?![a-z0-9-])")


def description_value_from_frontmatter(front: str) -> str:
    """Value after 'description:' on its line (Addy skills use a single-line description)."""
    for line in front.splitlines():
        if line.startswith("description:"):
            return line[len("description:") :].lstrip()
    return ""


def yaml_double_quoted(s: str) -> str:
    escaped = s.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def list_sentinel_skill_dirs(skills_root: str) -> List[str]:
    out: List[str] = []
    if not os.path.isdir(skills_root):
        return out
    for name in os.listdir(skills_root):
        path = os.path.join(skills_root, name)
        if not os.path.isdir(path):
            continue
        if not os.path.isfile(os.path.join(path, SENTINEL)):
            continue
        out.append(path)
    out.sort()
    return out


def preclean_skill_dirs(skills_root: str, dry_run: bool) -> None:
    for path in list_sentinel_skill_dirs(skills_root):
        if dry_run:
            print(f"Would remove skill dir: {path}")
        else:
            shutil.rmtree(path)


def build_thin_skill_text(prefix: str, slug: str, source_front: str) -> str:
    skill_name = f"{prefix}{slug}"
    desc = description_value_from_frontmatter(source_front)
    if not desc:
        desc = f"Points at @{skill_name}-rule. Import from addyosmani agent-skills."
    front_out = (
        f"---\nname: {skill_name}\ndescription: {yaml_double_quoted(desc)}\n---\n"
    )
    body = f"\n# {skill_name}\n\nApply @{skill_name}-rule.\n"
    return front_out + body


def main() -> None:
    source = sys.argv[1]
    dest = sys.argv[2]
    skills_dest = sys.argv[3]
    prefix = sys.argv[4]
    dry_run = sys.argv[5] == "1"

    if not prefix:
        print("error: empty prefix", file=sys.stderr)
        sys.exit(1)

    entries = [
        name
        for name in os.listdir(source)
        if os.path.isdir(os.path.join(source, name)) and not name.startswith(".")
    ]
    entries.sort()

    slugs = []
    for name in entries:
        if name.startswith(prefix):
            print(
                f"error: skill folder already prefixed ({prefix!r}): {name}",
                file=sys.stderr,
            )
            sys.exit(1)
        skill_md = os.path.join(source, name, "SKILL.md")
        if not os.path.isfile(skill_md):
            print(f"error: missing SKILL.md: {skill_md}", file=sys.stderr)
            sys.exit(1)
        slugs.append(name)

    if not slugs:
        print("error: no skills under source", file=sys.stderr)
        sys.exit(1)

    pairs = [(s, prefix + s) for s in slugs]
    pairs.sort(key=lambda p: len(p[0]), reverse=True)
    patterns = [(build_pattern(old), new) for old, new in pairs]

    def rewrite_body(body: str) -> str:
        out = body
        for rx, sub in patterns:
            out = rx.sub(sub, out)
        return out

    # Preclean rules: remove only our importer's outputs
    glob_pat = os.path.join(dest, f"{prefix}*-rule.mdc")
    if dry_run:
        import glob as glob_mod

        old = sorted(glob_mod.glob(glob_pat))
        if old:
            print("Would remove rules:")
            for p in old:
                print(f"  {p}")
    else:
        import glob as glob_mod

        for p in glob_mod.glob(glob_pat):
            os.remove(p)

    # Preclean skills: only directories we previously created (sentinel file)
    if dry_run and not os.path.isdir(skills_dest):
        pass  # nothing to remove
    else:
        if not dry_run:
            os.makedirs(skills_dest, exist_ok=True)
        preclean_skill_dirs(skills_dest, dry_run)

    rule_outputs = []
    skill_outputs = []
    for slug in slugs:
        src_path = os.path.join(source, slug, "SKILL.md")
        raw = open(src_path, "rb").read()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as e:
            print(f"error: not valid UTF-8: {src_path}: {e}", file=sys.stderr)
            sys.exit(1)

        front, body = split_frontmatter(text)
        new_body = rewrite_body(body)

        for old, _new in pairs:
            rx = build_pattern(old)
            if rx.search(new_body):
                m = rx.search(new_body)
                print(
                    f"error: body still contains legacy slug {old!r} ({src_path} @ {m.start()})",
                    file=sys.stderr,
                )
                sys.exit(1)

        out_name = f"{prefix}{slug}-rule.mdc"
        out_path = os.path.join(dest, out_name)
        out_text = front + new_body if front else new_body
        rule_outputs.append((out_path, out_text))

        skill_dir = os.path.join(skills_dest, f"{prefix}{slug}")
        skill_path = os.path.join(skill_dir, "SKILL.md")
        skill_text = build_thin_skill_text(prefix, slug, front)
        skill_outputs.append((skill_dir, skill_path, skill_text))

    for out_path, out_text in rule_outputs:
        if dry_run:
            print(f"Would write rule: {out_path}")
        else:
            with open(out_path, "w", encoding="utf-8", newline="") as fh:
                fh.write(out_text)
            print(f"Wrote rule: {out_path}")

    for skill_dir, skill_path, skill_text in skill_outputs:
        if dry_run:
            print(f"Would write skill: {skill_path}")
        else:
            os.makedirs(skill_dir, exist_ok=True)
            with open(skill_path, "w", encoding="utf-8", newline="") as fh:
                fh.write(skill_text)
            with open(os.path.join(skill_dir, SENTINEL), "w", encoding="utf-8"):
                pass
            print(f"Wrote skill: {skill_path}")

    action = "Validated" if dry_run else "Installed"
    print(
        f"{action} {len(rule_outputs)} rule file(s) under {dest} "
        f"and {len(skill_outputs)} skill dir(s) under {skills_dest}."
    )


if __name__ == "__main__":
    main()
PY

if [[ "$dry_flag" -eq 0 ]]; then
  echo "Done ($count rules + $count thin skills, prefix $(printf '%q' "$PREFIX"))."
fi
