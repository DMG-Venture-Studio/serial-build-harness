# What intake writes, and what a packet must hold

The one statement of the records intake writes and of the packet another tool may hand it. A
skill outside this plugin that drafts for intake (Cowork's brief-pack, for one) reads this file
rather than copying it, so the two never drift. Every record is written for someone who has never
opened the repository: say what each thing is and what changes for it, expand every handle into
the concrete thing, cite records as See `slug`.

## A roadmap gate

A `### <slug>` section under its `## Stage: <name>` heading in `docs/roadmap.md`, with every one
of these labelled paragraphs, in this order (`check-canon.sh` refuses a gate missing any):

- **Builds:** what it produces, concretely enough that a newcomer could say whether it exists.
- **Demo:** the scripted scenario the owner runs on the running product and what they should see,
  ending with a `Break it:` step where they try to break it.
- **Depends on:** the gates that must ship first, by slug, or `none`. Name every such gate in the
  first sentence (what stands in parentheses is a note, not a dependency); a gate mentioned in a
  later sentence is prose. Where the project builds several gates at once, a script reads that
  first sentence to decide when the gate may start.
- **Decided:** the constraints it honours, each naming its decision record by slug, or `none`.
- **Decide by proof:** the options, what is measured, and the criterion; each outcome becomes a
  dated decision record naming the rejected option. Numeric thresholds are proposals until the
  gate is planned. Or `none`.
- **Open:** unresolved questions by their `docs/open.md` slug, with a recommendation where one
  exists, or `none`.
- **QA:** mechanical checks, which become the proof commands when the gate ships.
- **Tried to break:** the attacks the red lane must at least attempt: inputs, orders, neighbours,
  and limits meant to make it fail.
- **Acceptance:** what the owner does on the running product, and the sentence they can then say.

No estimates, no status, no dates. QA, Tried to break and Acceptance need the repository: a
drafter outside it leaves them for intake.

## A Later gate

A stage may end with a list opening `Later:`, one gate per line, in order, not yet written out:

```
Later:
- <slug>: <what it builds, in one sentence>
  Filed as: PROVE-58
```

The indented `Filed as:` line is optional and belongs to the bullet above it (see below). Intake
writes a Later gate out in full, as above, before it is planned (class e).

End each line with what it waits for, in a sentence of its own, since `status.sh --ready` and the
next step are read from it: "It waits on `<gate>` and the open question `<slug>`.", or "It waits on
nothing." Where only a part of it waits, say which part ("The emails wait on `<gate>`.") beside
what the rest waits on. A line that says neither is listed as not saying, never as ready.

## An open question

A `## <slug>` section in `docs/open.md`: the question, why it matters (what breaks or waits
without an answer), and a recommendation where there is one, written after the word
`Recommendation:` at the start of its own paragraph. A script reads that word: under the owner's
standing order, a plan blocked only on questions that each carry one is approved without them,
each taken as recommended and recorded as taken. A question no recommendation may settle says
`Owner only (<owner reason | spend | destructive | new noun | person | floor>): <why>` in its
section, the most specific kind that fits (it loosens a rule serving one of
`autonomy.owner_reasons`, named in the why; spends beyond the standing allowance; destroys
something or cannot be undone; adds a noun, adapter, surface or external; needs a person; or
touches any other floor), and always waits for the owner; under `"autonomy": {"floor_changes":
"agent"}` a `floor` marker no longer waits, and the question is taken on its recommendation as
any other, unless its text names an owner reason or a new noun, adapter, surface or external. `Owner only (spend), gate <slug>: <why>` holds only the plan of the gate it names, when
that gate is a gate of the roadmap that has yet to ship.

## A decision record

`docs/decisions/<YYYY-MM-DD>-<slug>.md`: a `Date:` line; **Decided**, each point consequence
first; **Rejected**, each alternative with why; **Reopens if**, what would bring it back. When the
owner decided it, quote their words verbatim with the date and say what they were answering.

With `"intake": {"records": "supersede"}` in the config, a record that replaces or amends earlier
ones names them, by slug, on one plain line under its `Date:` line:

```
Supersedes: owner-floor, test-scope
```

The records it names are left as they are: no "Amended by" or "Superseded by" line is added to
them. A record is current when no later record's `Supersedes:` line names it.

## Filed as: the item a record came from

A gate, a Later gate or an open question written from a GitHub issue or a Plane work item names
it on one plain line of its own at column 0 (in a Later list, indented under its bullet):

```
Filed as: #41, PROVE-12
```

`#<n>` is an issue in this repository; `<PROJECT>-<n>` is a work item in the project's Plane
project, by its identifier. The repository's mirrors take over only what that line names, so the
filed item becomes the record's own, its original text kept as a comment, and no duplicate
appears (greenfield 0.5.7: an open GitHub issue no item holds; a Plane work item with no external
id, not completed or cancelled, accepted out of the intake queue first). A `#<n>` or `PROVE-<n>`
anywhere else is a mention and is never taken over. Copy each identifier from the item itself,
never retype it: a wrong number takes over an unrelated item. Write one such line; not a bullet,
not bold. Decision records are not mirrored, so they carry no `Filed as:` line.

## A packet

A long document cut into parts that intake can file once and slot item by item. A folder named
`<slug>-<YYYY-MM-DD>/`, dropped into the project's inbox (`inbox` in `.claude/serial-build.json`)
and, optionally, filed into Plane first as pages and intake-queue items:

- `index.md`: what the packet is, its parts and items as tables, and its conventions.
- `parts/<NN>-<name>.md`: the source, whole, cut at its headings. Every paragraph of the source
  is in exactly one part; nothing is summarised.
- `packet.json`: `packet` (format number, 1), `slug`, `date`, `title`, `author`, `source`
  (`name`, `sha256`, `bytes`), `parts` (each `id`, `title`, `kind` one of overview, work, design,
  reference; `sha256` and `bytes` of the part file), `rebuilds_source` (true when the parts were
  checked to rebuild the source byte for byte), and `filed` once a filer put it somewhere. For
  Plane: `filed.plane` with `project` (its identifier), `project_id`, `index_page_id`,
  `filed_on`, and `pages`, one per part: `{"part", "page_id", "updated_at"}`, the page's
  `updated_at` as the filer last wrote it, so intake can tell a page edited in Plane afterwards.
- `items.jsonl` and `items/<id>.md`: one item per thing the packet asks for. Each has `id` (the
  slug it will take), `title`, `target` (the project folder it belongs to, relative to the
  repository root), `class` (one of `gate`, `gate-later`, `question`, `decision`, `scope-brief`),
  `parts` (the parts it cites), `depends_on` (item ids or existing gate slugs), `order` (for
  gates), `filed_as` (empty until a filer writes the identifier back), and, for an owner-decided
  item, `decided`: `by`, `date`, `words` (verbatim) and `answering` (the recommendation those
  words accept). The `.md` file holds the item's drafted text: for a gate, the sections a drafter
  outside the repository can honestly write (Builds, Demo, Depends on, Decided, Open).

The class is a proposal: intake may re-classify an item, split it, or refuse it, and says so.
