# Goal

The import script creates a **thin Cursor skill** for each imported rule so you can apply the workflow via skills (including in environments where `@` maps more naturally to skills than to rules).

## Background

https://cursor.com/docs/rules describes manually applying a rule with `@`. In Cursor CLI, `@` may show the path dropdown instead of rules; thin skills provide a parallel handle.

## Requirements

* **Single run** [`scripts/import-addyosmani-skills.sh`](../../scripts/import-addyosmani-skills.sh) writes **both**:
  * Rules: `~/.cursor/rules/<prefix><slug>-rule.mdc` (unchanged semantics).
  * Skills: `~/.cursor/skills/<prefix><slug>/SKILL.md` (new).
* **Naming**: Skill id matches directory name: `ao-<upstream-folder>` (e.g. `ao-using-agent-skills`). Rules keep the `-rule` suffix; thin skills do not.
* **Skill body**: Point at the paired rule, e.g. `Apply @ao-using-agent-skills-rule.`
* **Frontmatter**: `name:` set to the thin skill id (`ao-<slug>`). `description:` copied from the upstream `SKILL.md` frontmatter when present; otherwise a short fallback. Do **not** set `disable-model-invocation`.
* **Preclean (skills)**: Only remove directories under `ADDYOSMANI_CURSOR_SKILLS` (default `~/.cursor/skills`) that contain the sentinel file **`.import-addyosmani-skills`**, so unrelated personal skills are not deleted. The importer writes that sentinel in each generated skill directory.
* **Dry run**: `--dry-run` lists rule and skill removals/writes without changing disk.

## Environment

| Variable | Default |
|----------|---------|
| `ADDYOSMANI_AGENT_SKILLS_REPO` | `~/repos/addyosmani/agent-skills` |
| `ADDYOSMANI_SKILL_PREFIX` | `ao-` |
| `ADDYOSMANI_CURSOR_SKILLS` | `~/.cursor/skills` |

## Done when

* Script runs successfully (or `--dry-run` shows expected paths) when the upstream `skills/` tree is present.
* Rule count equals thin skill count; each skill’s body references the matching `-rule` name.
* Re-running the importer refreshes both rules and thin skills without touching skill dirs that lack the sentinel file.
