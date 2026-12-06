# Documentation: business logic, calculations and code

This folder is the project's reference for how numbers are defined and computed.
It is written for anyone who must reproduce a figure or change a definition:
the Owner, the analysts and the agents.

## Layout

| Path | What goes there |
|------|-----------------|
| `metrics/` | One file per metric: definition, formula, reasoning, edge cases |
| `business_rules/` | Rules that apply across metrics, such as what counts as closed or how boroughs are handled |
| `queries/` | The runnable `.sql` (or `.py`) that implements each metric |
| `analysis_notes.md` | Column names, data hazards and research cautions |
| `database_notes.md` | Tables, history, known defects and import notes |
| `decisions.md` | Dated log of choices and the reason for each |

## Rules

1. **Code lives in real files.** A metric note links to its file in `queries/` and
   shows at most a short snippet. A pasted copy of a query goes stale.
2. **No live figures** (the shared Writing_Standards.md rule 1.7). Give the query that returns
   a number. A figure may appear only with its date and source, in a change log.
3. **Reports cite the metric file** they used, so any figure traces back to a
   definition.
4. **Change a definition in one place**, then add a dated line to that file's
   change log and to `decisions.md`.
5. Markdown only (rule 1.8). A report the Owner reads is a `.docx` built from this
   material and delivered under `output/`.

## Metric note template

Frontmatter: `metric`, `owner`, `status` (draft, verified), `last_verified`,
`source_columns`, `query`. Then these sections in order: Definition, Formula,
Why computed this way, Inclusions and exclusions, Edge cases and known limits,
Implementation, Change log.

Each inclusion or exclusion states the evidence and the query that reproduces it.
